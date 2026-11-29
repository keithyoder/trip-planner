# app/services/renderer/text/waypoint_times.rb
# frozen_string_literal: true

module Renderer
  module Text
    # Computes arrival/departure times per waypoint for a single route.
    # Mirrors Trips::GpxExporter's waypoint_arrivals/route_timezone logic,
    # scoped to just this one route rather than a whole multi-day export.
    #
    # Pure data derivation, not drawing -- built once by Renderer::Text::Pdf
    # and its #call result handed to StopsList, rather than each content
    # piece recomputing it.
    #
    # == Usage
    #
    #   times = Renderer::Text::WaypointTimes.new(route).call
    #   times[waypoint.id] # => { arrival: Time, departure: Time }
    #
    class WaypointTimes
      def initialize(route)
        @route = route
      end

      # @return [Hash] { waypoint_id => { arrival:, departure: } }. The
      #   first waypoint has no arrival (this route departs from there);
      #   the last has no departure (the day ends there). Departure
      #   accounts for any stop delay at that waypoint (mirrors
      #   Trips::GpxExporter's stop_delays_by_index -- same segment/
      #   waypoint pairing).
      def call
        route_sequence = @route.route_sequence
        return {} unless route_sequence

        coordinates = safe_coordinates
        return {} if coordinates.blank?

        trip_start = @route.trip.start_on.to_time(:utc)
        route_start = trip_start + route_sequence.start_time_sequence
        zone = route_timezone

        waypoints = @route.waypoints.to_a
        times = {}
        times[waypoints.first.id] = { arrival: nil, departure: localize_time(route_start, zone) } if waypoints.first

        (@route.segments || []).each_with_index do |segment, i|
          wp = waypoints[i + 1]
          next unless wp

          last_idx = segment['steps']&.last&.dig('way_points', -1)
          next unless last_idx && coordinates[last_idx]

          m = coordinates[last_idx][3].to_f
          arrival = localize_time(route_start + m, zone)
          delay = wp.delay.to_i
          departure = delay.positive? ? localize_time(route_start + m + delay, zone) : arrival

          times[wp.id] = { arrival: arrival, departure: departure }
        end

        times[waypoints.last.id] = times[waypoints.last.id]&.merge(departure: nil) if waypoints.last

        times
      end

      private

      def safe_coordinates
        @route.geom&.coordinates
      rescue RGeo::Error::InvalidGeometry
        nil
      end

      def route_timezone
        coord = safe_coordinates&.first
        return nil unless coord

        zone_name = Boundary.containing_point(coord[1], coord[0])
                            .where.not(timezone: nil)
                            .order(level: :desc)
                            .pluck(:timezone)
                            .first
        zone_name && Time.find_zone(zone_name)
      end

      def localize_time(naive_time, zone)
        return naive_time unless zone

        zone.local(naive_time.year, naive_time.month, naive_time.day,
                   naive_time.hour, naive_time.min, naive_time.sec)
      end
    end
  end
end
