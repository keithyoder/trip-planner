# frozen_string_literal: true

# app/presenters/directions_presenter.rb
#
# Each row represents a waypoint. The collapsible below it shows the steps
# for the leg DEPARTING from that waypoint (how you get to the next one).
# When the next leg is transit, "no turn-by-turn" is shown instead.
#
class DirectionsPresenter
  MIN_STEP_DISTANCE = 5

  Row = Data.define(
    :waypoint,        # Waypoint
    :index,           # Integer
    :first,           # Boolean — true for the first displayed row
    :arrival_time,    # String or nil — when you arrived here
    :transit,         # Boolean — this waypoint is a transit stop
    :arriving_profile, # String or nil — profile of the leg that arrived here
    :segment,         # Hash or nil — outgoing ORS segment
    :steps,           # Array<Step> — walking steps departing here
    :segment_class    # String — Bootstrap table class
  ) do
    def transit? = transit
    def first?   = first
  end

  Step = Data.define(
    :instruction,
    :distance,
    :speed,
    :time,
    :lat,
    :lon
  )

  def initialize(route)
    @route = route
  end

  def has_geometry?
    @route.geom.present?
  end

  def coordinates
    @coordinates ||= @route.geom.coordinates
  end

  def rows
    @rows ||= build_rows
  end

  private

  def build_rows
    all_waypoints = @route.waypoints.to_a
    segments      = @route.segments || []
    stops         = all_waypoints.each_index.reject { |i| all_waypoints[i].routing? }

    stops.each_with_index.map do |idx, n|
      waypoint = all_waypoints[idx]
      next_idx = stops[n + 1]

      # segments[i] runs from waypoint i to waypoint i + 1, routing waypoints
      # included, so one row's directions can span several of them.
      incoming_segment = idx.positive? ? segments[idx - 1] : nil
      outgoing         = next_idx ? segments[idx...next_idx].to_a : []

      Row.new(
        waypoint: waypoint,
        index: idx,
        first: n.zero?,
        arrival_time: build_arrival_time(incoming_segment, waypoint),
        transit: waypoint.transit?,
        # nil for the first row: no leg arrived there
        arriving_profile: n.zero? ? nil : waypoint.profile,
        segment: outgoing.first,
        steps: build_leg_steps(outgoing, idx),
        segment_class: segment_class_for(next_idx && all_waypoints[next_idx])
      )
    end
  end

  # Arrival (and the leave time when there is a stop) on the clock where the
  # waypoint is, with a note where the clock changes.
  def build_arrival_time(segment, waypoint)
    return nil unless segment

    entry = times.call[waypoint.id]
    return nil unless entry&.dig(:arrival)

    text = I18n.l(entry[:arrival], format: :time)
    text = "#{text} – #{I18n.l(entry[:departure], format: :time)}" if entry[:departure] && waypoint.delay.to_i.positive?
    return text unless entry[:clock_change]

    "#{text} · #{Renderer::Text::WaypointTimes.clock_change_label(entry[:clock_change], locale: I18n.locale)}"
  end

  def times
    @times ||= Renderer::Text::WaypointTimes.new(@route)
  end

  # The directions from one stop to the next. Where routing waypoints split the
  # way into several segments they read as one, so the "arrive" step the router
  # puts at the end of each part but the last is left out.
  def build_leg_steps(parts, first_index)
    parts.each_with_index.flat_map do |segment, n|
      steps = segment['steps']
      steps = steps[...-1] if n < parts.size - 1 && steps.last && steps.last['distance'].to_f.zero?
      build_steps(steps, first_index + n)
    end
  end

  def build_steps(steps, segment_index)
    steps
      .select { |step| step['distance'].to_f > MIN_STEP_DISTANCE || step['distance'].to_f.zero? }
      .map do |step|
        coord    = coordinates[step['way_points'].first]
        distance = step['distance'].to_f
        duration = step['duration'].to_f
        Step.new(
          instruction: step['instruction'],
          distance: distance.positive? ? Units::Distance.new(distance) : nil,
          speed: distance.positive? && duration.positive? ? Units::Speed.new(distance / duration) : nil,
          time: step_time(step, segment_index),
          lat: coord&.[](1),
          lon: coord&.[](0)
        )
      end
  end

  def step_time(step, segment_index)
    time = times.step_time(segment_index, step['way_points'].last)
    time&.strftime('%H:%M')
  end

  def segment_class_for(next_waypoint)
    return 'table-info'    if next_waypoint&.ferry_disembarkment?
    return 'table-warning' if next_waypoint&.profile&.start_with?('foot-')
    return 'table-primary' if next_waypoint&.transit?

    ''
  end
end
