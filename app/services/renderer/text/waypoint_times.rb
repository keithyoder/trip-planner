# app/services/renderer/text/waypoint_times.rb
# frozen_string_literal: true

module Renderer
  module Text
    # Computes arrival/departure times per waypoint for a single route.
    # Mirrors Trips::GpxExporter's waypoint_arrivals/route_timezone logic,
    # scoped to just this one route rather than a whole multi-day export.
    #
    # Every time is on the clock at the place it belongs to, so a day that
    # crosses a timezone border (Acre to Rondonia, say) reads like the watches
    # will. Shared by the day plan PDFs and the route page's directions.
    #
    # Pure data derivation, not drawing -- built once by the caller and
    # its #call result handed to whatever draws it, rather than each content
    # piece recomputing it.
    #
    # == Usage
    #
    #   times = Renderer::Text::WaypointTimes.new(route)
    #   times.call[waypoint.id] # => { arrival: Time, departure: Time, clock_change: Integer or nil }
    #   times.step_time(segment_index, coordinate_index) # => Time
    #
    class WaypointTimes
      # "Clock +1 h": where the time zone changes, so the times from here on
      # are on a different clock than the ones above.
      def self.clock_change_label(minutes, locale:)
        amount = (minutes % 60).zero? ? "#{format('%+d', minutes / 60)} h" : "#{format('%+d', minutes)} min"
        I18n.t('day_plan.clock_change', amount: amount, locale: locale)
      end

      def initialize(route)
        @route = route
      end

      # @return [Hash] { waypoint_id => { arrival:, departure:, clock_change: } }.
      #   clock_change is the signed minutes the clock moved since the
      #   previous waypoint, nil when it did not; it marks where the reader
      #   has to adjust.
      #   The first waypoint has no arrival (this route departs from there);
      #   the last has no departure (the day ends there). Departure
      #   accounts for any stop delay at that waypoint (mirrors
      #   Trips::GpxExporter's stop_delays_by_index -- same segment/
      #   waypoint pairing).
      def call
        @call ||= build_times
      end

      # The time at a coordinate of the route's line, on the clock where it is.
      # A leg that changes timezone has its crossing found on the line, because
      # the border is rarely at a waypoint.
      #
      # @param segment_index [Integer] the leg the coordinate belongs to
      # @param coordinate_index [Integer] index into the route's line
      # @return [Time, nil] nil when the route has no start time or the coordinate no timing
      def step_time(segment_index, coordinate_index)
        elapsed = coordinates&.dig(coordinate_index, 3)
        return unless route_start && elapsed

        zone = step_zone(segment_index, coordinate_index)
        in_zone(route_start + elapsed.to_f, zone)
      end

      private

      def coordinates
        return @coordinates if defined?(@coordinates)

        @coordinates = begin
          @route.geom&.coordinates
        rescue RGeo::Error::InvalidGeometry
          nil
        end
      end

      # Boundaries carry heavy multipolygons: load them without geometry.
      def waypoints
        @waypoints ||= begin
          list = @route.waypoints.to_a
          ActiveRecord::Associations::Preloader.new(
            records: list, associations: :boundaries, scope: Boundary.without_geom
          ).call
          list
        end
      end

      # start_time_sequence is a wall-clock offset from midnight on the trip's
      # first day, so the start is read as local time at the first waypoint.
      def route_start
        return @route_start if defined?(@route_start)

        sequence = @route.route_sequence
        @route_start = if sequence&.start_time_sequence && coordinates.present? && waypoints.any?
                         wall = @route.trip.start_on.to_time(:utc) + sequence.start_time_sequence
                         start_zone&.local(wall.year, wall.month, wall.day, wall.hour, wall.min, wall.sec) || wall
                       end
      end

      # The first waypoint's own zone, looked up at the start of the line when
      # it has not been assigned to its boundaries.
      def start_zone
        @start_zone ||= begin
          name = waypoints.first.timezone || Boundary.timezone_at(*coordinates.first.first(2))
          name && Time.find_zone!(name)
        end
      end

      def zone_of(waypoint)
        name = waypoint&.timezone
        name ? Time.find_zone!(name) : start_zone
      end

      def build_times
        return {} unless route_start

        times = { waypoints.first.id => { arrival: nil, departure: route_start, clock_change: nil } }
        previous = waypoints.first
        (@route.segments || []).each_with_index do |segment, index|
          waypoint = waypoints[index + 1]
          last = segment['steps']&.last&.dig('way_points', -1)
          next unless waypoint && last && coordinates[last]

          times[waypoint.id] = entry_for(waypoint, coordinates[last][3].to_f, times, previous)
          previous = waypoint
        end
        times[waypoints.last.id] = times[waypoints.last.id]&.merge(departure: nil)
        times.compact
      end

      def entry_for(waypoint, elapsed, times, previous)
        zone = zone_of(waypoint)
        arrival = in_zone(route_start + elapsed, zone)
        delay = waypoint.delay.to_i
        departure = delay.positive? ? in_zone(route_start + elapsed + delay, zone) : arrival
        { arrival: arrival, departure: departure, clock_change: clock_change(times, previous, arrival) }
      end

      def in_zone(time, zone)
        zone ? time.in_time_zone(zone) : time
      end

      # Minutes the clock moved between the previous stop and this one.
      def clock_change(times, previous, arrival)
        before = (times[previous.id] || {}).values_at(:departure, :arrival).compact.first
        return unless before

        minutes = (arrival.utc_offset - before.utc_offset) / 60
        minutes unless minutes.zero?
      end

      # The zone a coordinate is in: the arrival waypoint's, unless the leg
      # starts in another zone and the coordinate is before the border.
      def step_zone(segment_index, coordinate_index)
        from = zone_of(waypoints[segment_index])
        to = zone_of(waypoints[segment_index + 1])
        return to if from.nil? || to.nil? || from.name == to.name

        coordinate_index >= crossing_index(segment_index, to.name) ? to : from
      end

      # First coordinate of the leg that is inside the destination's zone,
      # found by bisection (a leg crosses the border once) rather than a
      # boundary lookup for every step.
      def crossing_index(segment_index, zone_name)
        @crossings ||= {}
        @crossings[segment_index] ||= begin
          steps = @route.segments[segment_index]['steps']
          low = steps.first['way_points'].first
          high = steps.last['way_points'].last
          while low < high
            middle = (low + high) / 2
            if Boundary.timezone_at(*coordinates[middle].first(2)) == zone_name
              high = middle
            else
              low = middle + 1
            end
          end
          low
        end
      end
    end
  end
end
