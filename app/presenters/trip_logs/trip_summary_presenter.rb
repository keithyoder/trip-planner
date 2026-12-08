# frozen_string_literal: true

module TripLogs
  # What the popup shows when you click a trip on the trip log map: when it started and
  # ended, how long and how far, the speeds, and how we were moving.
  class TripSummaryPresenter
    include LocalizedUnits

    # How the phone says we were moving, from most to least informative. "unknown" and
    # "stationary" say nothing about the trip, so they never name its mode.
    MOVING_ACTIVITIES = %w[automotive driving walking running cycling].freeze

    # @param zone [String, ActiveSupport::TimeZone] the zone to show times in, normally
    #   the one the day was looked up in
    def initialize(trip_log, zone: Time.zone, locale: I18n.locale)
      @trip_log = trip_log
      @zone = zone
      @locale = locale
    end

    def as_json(*)
      { title: mode || t(:title), rows: rows }
    end

    private

    attr_reader :trip_log, :zone, :locale

    def t(key)
      I18n.t("trip_logs.summary.#{key}", locale: locale)
    end

    def rows
      [[:start, clock(trip_log.start_time)], [:end, clock(trip_log.end_time)],
       [:duration, duration], [:distance, distance],
       [:avg_speed, speed(trip_log.avg_speed)], [:max_speed, speed(trip_log.max_speed)]]
        .filter_map { |key, value| { label: t(key), value: value } if value }
    end

    def clock(time)
      time.in_time_zone(zone).strftime('%H:%M:%S')
    end

    def duration
      seconds = trip_log.duration
      return "#{seconds / 3600}h #{(seconds % 3600) / 60}m" if seconds >= 3600

      "#{seconds / 60}m #{seconds % 60}s"
    end

    def distance
      localized(trip_log.distance, 2).to_s(units: true)
    end

    def speed(metres_per_second)
      localized(Units::Speed.new(metres_per_second.to_f), 1).to_s(units: true) if metres_per_second
    end

    # The activity the phone reported most while the trip ran. A trip with no phone
    # activity at all was recorded by the Pi, which sits in the car. The phone says
    # "automotive" in a taxi and in our own car alike, so a phone-reported vehicle trip
    # is only our car when the Pi was moving during it.
    def mode
      key = mode_key
      I18n.t("trip_logs.point.activities.#{key}", locale: locale) if key
    end

    def mode_key
      activity = phone_activity
      return ('driving' if logs_during.from_pi.exists?) unless activity
      return activity unless Dashboard::Situation::VEHICLE_MODES.include?(activity)

      car_moving? ? 'driving' : 'taxi'
    end

    def car_moving?
      logs_during.from_pi.field_greater_than('gps_speed', Dashboard::Situation::CAR_MOVING_MPS).exists?
    end

    def phone_activity
      logs_during.where("data->>'ios_activity' IN (?)", MOVING_ACTIVITIES)
                 .group("data->>'ios_activity'").count.max_by { |_, count| count }&.first
    end

    def logs_during
      TelemetryLog.between(trip_log.start_time, trip_log.end_time)
    end
  end
end
