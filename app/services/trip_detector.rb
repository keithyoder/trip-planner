# frozen_string_literal: true

# Turns the telemetry log stream into trips: runs of movement separated by stops
# longer than a few minutes. Keeps state between calls so the live service only
# reads new logs. Trips are saved as TripLog rows, and
# Stops::Recorder keeps the stops between trips in step with them.
class TripDetector # rubocop:disable Metrics/ClassLength
  MODE_THRESHOLDS = {
    'automotive' => { min_trip_distance: 200, min_trip_duration: 60 },
    'driving' => { min_trip_distance: 200, min_trip_duration: 60 },
    'cycling' => { min_trip_distance: 100, min_trip_duration: 30 },
    'running' => { min_trip_distance: 75,  min_trip_duration: 30 },
    'walking' => { min_trip_distance: 50,  min_trip_duration: 45 }
  }.freeze
  DEFAULT_THRESHOLDS = MODE_THRESHOLDS['automotive'].freeze

  # The "is it moving" limits are tuned for a car: 1 m/s, and at least 10 m between
  # fixes. Walking is slower than that (the phone reports 0.2 to 0.9 m/s), and the
  # phone only sends a fix every ~5 m, so both limits threw away real walking:
  # HealthKit counted 80 to 170 m of steps in stretches the detector skipped. Only
  # logs the phone labels "walking" get the lower limits, so Pi and driving logs
  # behave exactly as before.
  WALKING_MIN_SPEED = 0.3 # m/s
  WALKING_MIN_STEP = 3 # metres between fixes

  # Walking to a taxi and driving off is one run of movement with no stop between, but
  # two different journeys. A trip is split when the kind of movement (on foot, by bike,
  # by vehicle) changes. The phone's activity label flickers, so the new kind has to
  # hold for this many fixes in a row before it counts; fixes the phone labels
  # "unknown" or "stationary" never trigger a split.
  MODE_SWITCH_LOGS = 3

  attr_reader :current_trip

  EARTH_RADIUS_METERS = 6_371_000

  def initialize
    @cached_trips = []
    @last_processed_timestamp = nil
    @current_incomplete_trip = nil
    @currently_travelling = false
    @car_state = nil
  end

  # Calculate distance between two GPS coordinates in meters using Haversine formula
  def haversine_distance(lat1, lon1, lat2, lon2) # rubocop:disable Metrics/AbcSize
    return 0 if lat1.nil? || lon1.nil? || lat2.nil? || lon2.nil?

    phi1 = to_radians(lat1)
    phi2 = to_radians(lat2)
    delta_phi = to_radians(lat2 - lat1)
    delta_lambda = to_radians(lon2 - lon1)

    a = Math.sin(delta_phi / 2)**2 +
        Math.cos(phi1) * Math.cos(phi2) * Math.sin(delta_lambda / 2)**2
    c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a))

    EARTH_RADIUS_METERS * c
  end

  # Clear all cached trips and reset state
  def clear_cache
    @cached_trips = []
    @last_processed_timestamp = nil
    @current_incomplete_trip = nil
    @currently_travelling = false
    @car_state = nil
  end

  # Detect trips for today
  def todays_trips(use_cache: true)
    today = Time.find_zone(TelemetryLog.current_timezone).now
    detect_trips(
      start_date: today.beginning_of_day,
      end_date: today.end_of_day,
      use_cache: use_cache
    )
  end

  # Return all cached trips
  def all_trips
    @cached_trips.dup
  end

  # The state machine below is deliberately one pass over the logs: splitting it up
  # would scatter the trip state it threads through each iteration.
  # rubocop:disable Metrics/CyclomaticComplexity,Metrics/MethodLength,Metrics/PerceivedComplexity,Metrics/BlockLength

  # Detect trips from telemetry data
  def detect_trips(start_date: nil, end_date: nil, min_speed: 1.0, # rubocop:disable Metrics/AbcSize,Metrics/ParameterLists
                   max_stop_duration: 300, max_stationary_distance: 10, use_cache: true)
    # Build query
    logs_query = TelemetryLog.order(:timestamp)

    if use_cache && @last_processed_timestamp.present?
      # Only query logs after last processed timestamp
      logs_query = logs_query.where('timestamp > ?', @last_processed_timestamp)
    elsif start_date
      # Full query with date range
      logs_query = logs_query.where('timestamp >= ?', start_date)
    end
    logs_query = logs_query.where('timestamp <= ?', end_date) if end_date

    # Fetch logs
    logs = drop_phone_logs_shadowed_by_pi(logs_query.to_a)

    # Return cached trips if no new logs
    if logs.empty?
      return use_cache && @cached_trips.any? ? filter_trips_by_date(@cached_trips, start_date, end_date) : []
    end

    # Initialize from cache if available
    if use_cache && @current_incomplete_trip.present?
      @current_trip = @current_incomplete_trip
      last_log = current_trip[:points].last
      last_log_time = current_trip[:end_time]
      stopped_since = current_trip[:stopped_since]
    else
      @current_trip = nil
      last_log = nil
      last_log_time = nil
      stopped_since = nil
      @car_state = nil
    end

    new_trips = []
    next_trip_id = @cached_trips.length + 1

    logs.each do |log|
      # Before the position check: a parked car under a roof still says it is parked.
      @car_state = Telemetry::CarState.of(log.data) || @car_state unless log.from_phone?

      lat = log.data['gps_latitude']&.to_f
      lon = log.data['gps_longitude']&.to_f
      speed = log.data['gps_speed']&.to_f || 0
      timestamp = log.timestamp

      # Skip invalid GPS data
      next if lat.nil? || lon.nil?

      # Calculate distance from last point
      distance_moved = 0
      if last_log
        last_lat = last_log.data['gps_latitude']&.to_f
        last_lon = last_log.data['gps_longitude']&.to_f
        distance_moved = haversine_distance(last_lat, last_lon, lat, lon)
      end

      # Check for time gap between logs
      if current_trip && last_log_time
        time_gap = timestamp - last_log_time

        # End trip if gap exceeds threshold
        if time_gap > max_stop_duration
          finalized_trip = finalize_trip(current_trip, next_trip_id, thresholds_for(current_trip))
          if finalized_trip
            new_trips << finalized_trip
            @cached_trips << finalized_trip
            next_trip_id += 1
          end

          @current_trip = nil
          stopped_since = nil
        end
      end

      # Engine off and the phone on the move under our own power: the drive is over,
      # without waiting to see how long the car stays put.
      if left_the_car?(current_trip, log)
        next_trip_id += 1 if record_finalized_trip(new_trips, next_trip_id)
        @current_trip = nil
        stopped_since = nil
      end

      # The parked car's fixes are not part of a walk away from it.
      next if parked_car_during_walk?(current_trip, log)

      # Determine if vehicle is moving
      min_log_speed, min_step = movement_limits(log, min_speed, max_stationary_distance)
      is_moving = speed >= min_log_speed

      # Additional validation: check if actually moved significantly
      if is_moving && last_log
        time_delta = last_log_time ? (timestamp - last_log_time) : 1
        is_moving = false if distance_moved < min_step && time_delta > 5
      end

      if is_moving
        # A phone that loses its fix indoors logs a few stationary fixes and then nothing,
        # so neither limit above ever sees a stop longer than max_stop_duration: the last
        # stationary fix is early and the silence is shorter than the limit. The stop is
        # only known to be long when movement resumes, so it is measured here too.
        if current_trip && stopped_since && timestamp - stopped_since > max_stop_duration
          next_trip_id += 1 if record_finalized_trip(new_trips, next_trip_id)
          @current_trip = nil
        end
        stopped_since = nil

        if current_trip.nil?
          # Start new trip
          @current_trip = new_trip(log, speed)
        else
          held = continue_or_hold(current_trip, log, speed, distance_moved)
          if held
            next_trip_id += 1 if record_finalized_trip(new_trips, next_trip_id)
            @current_trip = trip_from_pending(held)
          end
        end
      elsif current_trip
        # Vehicle stopped or stationary
        stopped_since ||= timestamp

        stop_duration = timestamp - stopped_since
        if stop_duration > max_stop_duration
          finalized_trip = finalize_trip(current_trip, next_trip_id, thresholds_for(current_trip))
          if finalized_trip
            new_trips << finalized_trip
            @cached_trips << finalized_trip
            next_trip_id += 1
          end

          @current_trip = nil
          stopped_since = nil
        end
      end

      last_log = log
      last_log_time = timestamp
    end

    # Update state
    @last_processed_timestamp = logs.last.timestamp if logs.any?

    # Store incomplete trip for next run
    if current_trip
      current_trip[:stopped_since] = stopped_since
      @current_incomplete_trip = current_trip
      thresholds = thresholds_for(current_trip)
      trip_duration = current_trip[:end_time] - current_trip[:start_time]
      # Logs with no usable position (a parking garage) can follow the last
      # moving one for hours; they must not leave us "travelling".
      @currently_travelling = current_trip[:total_distance] > thresholds[:min_trip_distance] \
        && trip_duration > thresholds[:min_trip_duration] \
        && logs.last.timestamp - current_trip[:end_time] <= max_stop_duration
    else
      @current_incomplete_trip = nil
      @currently_travelling = false
    end

    # Return appropriate trips based on date range
    if use_cache
      filter_trips_by_date(@cached_trips, start_date, end_date)
    else
      if current_trip
        finalized_trip = finalize_trip(current_trip, next_trip_id, thresholds_for(current_trip))
        new_trips << finalized_trip if finalized_trip
      end
      new_trips
    end
  end

  # rubocop:enable Metrics/CyclomaticComplexity,Metrics/MethodLength,Metrics/PerceivedComplexity,Metrics/BlockLength

  def current_trip_points
    return [] unless current_trip

    current_trip[:points].map do |log|
      lon = log.data['gps_longitude']&.to_f
      lat = log.data['gps_latitude']&.to_f
      [lat, lon] if lon && lat
    end.compact
  end

  # Generate summary statistics for trips
  def trip_summary(trips = nil) # rubocop:disable Metrics/AbcSize,Metrics/MethodLength
    trips ||= @cached_trips

    if trips.empty?
      return {
        total_trips: 0,
        total_distance_km: 0,
        total_duration_hours: 0,
        avg_trip_distance_km: 0,
        avg_trip_duration_minutes: 0,
        max_speed_kmh: 0
      }
    end

    total_distance = trips.sum { |t| t[:total_distance_meters] }
    total_duration = trips.sum { |t| t[:duration_seconds] }
    max_speed = trips.map { |t| t[:max_speed_ms] }.max

    {
      total_trips: trips.length,
      total_distance_km: total_distance / 1000.0,
      total_duration_hours: total_duration / 3600.0,
      avg_trip_distance_km: (total_distance / trips.length) / 1000.0,
      avg_trip_duration_minutes: (total_duration / trips.length) / 60.0,
      max_speed_kmh: max_speed * 3.6
    }
  end

  # Metres of the unfinished trip that our car has driven: none on foot, in a taxi
  # or on a ferry.
  def driven_distance
    ours = current_trip && current_trip[:movement_class] == :vehicle &&
           current_trip[:points].any? { |log| !log.from_phone? && Telemetry::CarState.of(log.data) == :moving }

    ours ? current_trip[:total_distance] : 0
  end

  # Check if currently on a trip
  def currently_travelling?
    @currently_travelling
  end

  def save_trip(trip_hash)
    attributes = trip_log_attributes(trip_hash)
    # A re-run keeps a trip's road match only while its raw line is the same one the
    # match was made from; a changed line makes the stored match wrong.
    attributes.merge!(matched_geom: nil, matched_at: nil) if line_changed?(attributes)
    TripLog.upsert(attributes, unique_by: :start_time) # start_time is the unique key

    # Classified once it is saved; chosen_mode is left alone, so a re-run keeps it.
    TripLog.find_by(start_time: trip_hash[:start_time]).tap do |trip_log|
      trip_log.update_columns(detected_mode: TripLogs::TripMode.for(trip_log))
    end
  end

  def save_trips(trips)
    saved = trips.map { |trip| save_trip(trip) }
    Stops::Recorder.new.record(saved)
    saved
  end

  def detect_and_save_trips(**options)
    trips = detect_trips(**options)
    save_trips(trips)
  end

  def self.instance
    @instance ||= new
  end

  private

  # If phone tracking was left on while the Pi reports the car moving, both describe
  # the same journey and the phone's slightly different positions would zigzag the
  # trip. Only the Pi's logs count then. A parked car with the Pi still on does not
  # hide the phone: that is us walking away from it, and those logs are the trip.
  def drop_phone_logs_shadowed_by_pi(logs)
    return logs unless logs.any?(&:from_phone?)

    window = Dashboard::Situation::SAME_TIME_WINDOW
    states = car_states(logs.first.timestamp - window, logs.last.timestamp + window)
    moving_times = states.filter_map { |time, state| time if state == :moving }

    logs.reject { |log| shadowed?(log, states, moving_times) }
  end

  def shadowed?(log, states, moving_times)
    log.from_phone? && any_within?(moving_times, log.timestamp, Dashboard::Situation::SAME_TIME_WINDOW) &&
      !walked_off?(log, states)
  end

  # Looked up in the database, not just the batch being detected: the Pi's logs for
  # these minutes may already have been processed in an earlier run.
  # @return [Array<Array(Time, Symbol)>] oldest first, only logs that can tell
  def car_states(from, to)
    fields = %w[gps_speed obd_rpm obd_battery_voltage]
    values = fields.map { |field| Arel.sql("data->>'#{field}'") }

    TelemetryLog.from_pi.where(timestamp: from..to).order(:timestamp).pluck(:timestamp, *values)
                .filter_map do |time, *row|
                  state = Telemetry::CarState.of(fields.zip(row).to_h)
                  [time, state] if state
                end
  end

  # On foot just after the engine went off, when the car was moving seconds ago.
  def walked_off?(log, states)
    return false unless movement_class(log) == :foot

    later = states.bsearch_index { |time, _| time > log.timestamp } || states.size

    later.positive? && states[later - 1].last == :parked
  end

  def left_the_car?(trip, log)
    return false unless trip && trip[:movement_class] == :vehicle && @car_state == :parked

    %i[foot cycling].include?(movement_class(log)) && trip[:points].any? { |point| !point.from_phone? }
  end

  def parked_car_during_walk?(trip, log)
    !log.from_phone? && @car_state == :parked && %i[foot cycling].include?(trip&.dig(:movement_class))
  end

  # @param sorted_times [Array<Time>] ascending
  def any_within?(sorted_times, time, window)
    index = sorted_times.bsearch_index { |t| t >= time - window }
    !index.nil? && sorted_times[index] <= time + window
  end

  # @return [Array(Numeric, Numeric)] the speed (m/s) and the distance between fixes
  #   (m) a log needs to count as moving. Walking only ever lowers the limits, so a
  #   caller asking for even lower ones still gets them.
  def movement_limits(log, min_speed, max_stationary_distance)
    return [min_speed, max_stationary_distance] unless log.data['ios_activity'] == 'walking'

    [[min_speed, WALKING_MIN_SPEED].min, [max_stationary_distance, WALKING_MIN_STEP].min]
  end

  # Whether a saved trip with this start time has a different line from the one about
  # to replace it. Compared exactly, vertex by vertex, in the database. A new trip has
  # nothing to keep or lose.
  def line_changed?(attributes)
    existing = TripLog.find_by(start_time: attributes[:start_time])
    return false unless existing

    !TripLog.where(id: existing.id)
            .exists?(['ST_OrderingEquals(geom::geometry, ST_GeomFromEWKT(?))', attributes[:geom]])
  end

  def trip_log_attributes(trip_hash)
    now = Time.current
    positioned = with_position(trip_hash[:points])
    {
      start_time: trip_hash[:start_time], end_time: trip_hash[:end_time],
      max_speed: trip_hash[:max_speed_ms], avg_speed: trip_hash[:avg_speed_ms],
      geom: linestring_for(positioned), trip_id: Trip.current&.id,
      data: { trip_id: trip_hash[:trip_id], point_times: positioned.map { |log| microseconds(log.timestamp) } },
      created_at: now, updated_at: now
    }
  end

  # The logs that become vertices of the line. The line and the list of times are both
  # built from this, so vertex i of the line is the log at point_times[i].
  def with_position(points)
    points.select { |log| log.data['gps_longitude'] && log.data['gps_latitude'] }
  end

  # Whole microseconds since the epoch, exact where a float number of seconds is not.
  def microseconds(time)
    (time.to_r * 1_000_000).to_i
  end

  def linestring_for(positioned)
    TripLog.build_linestring(positioned.map { |log| [log.data['gps_longitude'].to_f, log.data['gps_latitude'].to_f] })
  end

  def to_radians(degrees)
    degrees * Math::PI / 180.0
  end

  def thresholds_for(current_trip)
    mode = dominant_mode(current_trip[:points])
    MODE_THRESHOLDS[mode] || DEFAULT_THRESHOLDS
  end

  # What kind of movement a log shows: :foot, :cycling or :vehicle, or nil when it has
  # no opinion (a phone fix labelled unknown or stationary). The Pi only sits in a car.
  def movement_class(log)
    case log.data['ios_activity']
    when 'walking', 'running' then :foot
    when 'cycling' then :cycling
    when 'automotive', 'driving' then :vehicle
    else pi_movement_class(log) unless log.from_phone?
    end
  end

  def pi_movement_class(log)
    Telemetry::CarState.carried?(log.data) ? :carried : :vehicle
  end

  def new_trip(log, speed)
    lat, lon = coordinates_of(log)
    {
      start_time: log.timestamp, start_lat: lat, start_lon: lon,
      end_time: log.timestamp, end_lat: lat, end_lon: lon,
      max_speed: speed, total_distance: 0, points: [log],
      movement_class: movement_class(log), pending: []
    }
  end

  def coordinates_of(log)
    [log.data['gps_latitude'].to_f, log.data['gps_longitude'].to_f]
  end

  def append_point(trip, log, speed, distance_moved)
    trip[:total_distance] += distance_moved if distance_moved.positive?
    trip[:max_speed] = [trip[:max_speed], speed].max
    trip[:points] << log
    trip[:end_time] = log.timestamp
    trip[:end_lat], trip[:end_lon] = coordinates_of(log)
  end

  def flush_pending(trip)
    (trip[:pending] || []).each { |held| append_point(trip, held[:log], held[:speed], held[:distance]) }
    trip[:pending] = []
  end

  # Adds a moving fix to the trip, unless it is a different kind of movement. Those
  # are held aside, and returned once there are enough in a row to call it a new
  # journey (nil until then, and always nil for a fix that belongs to the trip).
  def continue_or_hold(trip, log, speed, distance_moved)
    next_class = movement_class(log)
    trip[:movement_class] ||= next_class
    trip[:movement_class] = :vehicle if rolled_before_starting?(trip, log, next_class)

    if next_class.nil? || next_class == trip[:movement_class]
      flush_pending(trip)
      append_point(trip, log, speed, distance_moved)
      nil
    else
      hold_for_mode_switch(trip, { log: log, speed: speed, distance: distance_moved }, next_class)
    end
  end

  # A trip that began with the engine off, too briefly to be a ferry, was a drive.
  def rolled_before_starting?(trip, log, next_class)
    trip[:movement_class] == :carried && next_class == :vehicle &&
      log.timestamp - trip[:start_time] < Telemetry::CarState::FERRY_AFTER
  end

  # Whether the held fixes are enough to call it a new journey. Being carried also
  # has to last, or a moment without revs would cut a drive in two.
  def settled?(held, next_class)
    return false if held.size < MODE_SWITCH_LOGS
    return true unless next_class == :carried

    held.last[:log].timestamp - held.first[:log].timestamp >= Telemetry::CarState::FERRY_AFTER
  end

  # Returns the held fixes once there are MODE_SWITCH_LOGS of the new kind in a row.
  def hold_for_mode_switch(trip, fix, next_class)
    pending = (trip[:pending] ||= [])
    flush_pending(trip) if pending.any? && movement_class(pending.last[:log]) != next_class
    trip[:pending] << fix
    return nil unless settled?(trip[:pending], next_class)

    held = trip[:pending]
    trip[:pending] = []
    held
  end

  # Ends the current trip into the caller's list, as the stop paths do. False when
  # it was too short to count as a trip.
  def record_finalized_trip(new_trips, trip_id)
    finalized = finalize_trip(current_trip, trip_id, thresholds_for(current_trip))
    return false unless finalized

    new_trips << finalized
    @cached_trips << finalized
    true
  end

  # The new trip starts at the first held fix. The distance from the old trip's last
  # point to it is in neither trip: the gap is drawn as a connector instead.
  def trip_from_pending(held)
    trip = new_trip(held.first[:log], held.first[:speed])
    held.drop(1).each { |entry| append_point(trip, entry[:log], entry[:speed], entry[:distance]) }
    trip
  end

  # Most recent known activity wins — falls back to automotive when the
  # trip has no iOS-sourced points yet (Pi-only, or before classification).
  def dominant_mode(points)
    points.reverse_each do |log|
      activity = log.data['ios_activity']
      return activity if activity.present?
    end
    'automotive'
  end

  # rubocop:disable Metrics/AbcSize,Metrics/MethodLength
  def finalize_trip(current_trip, trip_id, thresholds = thresholds_for(current_trip))
    # A different kind of movement that never lasted long enough to split the trip
    # still happened, so it belongs to this trip.
    flush_pending(current_trip)
    trip_duration = current_trip[:end_time] - current_trip[:start_time]
    return nil if current_trip[:total_distance] < thresholds[:min_trip_distance] ||
                  trip_duration < thresholds[:min_trip_duration]

    {
      trip_id: trip_id,
      start_time: current_trip[:start_time],
      end_time: current_trip[:end_time],
      duration_seconds: trip_duration,
      start_location: {
        lat: current_trip[:start_lat],
        lon: current_trip[:start_lon]
      },
      end_location: {
        lat: current_trip[:end_lat],
        lon: current_trip[:end_lon]
      },
      total_distance_meters: current_trip[:total_distance],
      max_speed_ms: current_trip[:max_speed],
      avg_speed_ms: trip_duration.positive? ? current_trip[:total_distance] / trip_duration : 0,
      point_count: current_trip[:points].length,
      points: current_trip[:points]
    }
  end

  # rubocop:enable Metrics/AbcSize,Metrics/MethodLength

  def filter_trips_by_date(trips, start_date, end_date)
    trips.select do |trip|
      trip_start = trip[:start_time]
      (start_date.nil? || trip_start >= start_date) && (end_date.nil? || trip_start <= end_date)
    end
  end
end
