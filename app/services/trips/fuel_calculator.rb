# frozen_string_literal: true

module Trips
  class FuelCalculator
    def initialize(trip)
      @trip = trip
    end

    # Recalculates all gas stops on the trip.
    def calculate
      calculate_stops(gas_stops, previous_km: 0.0)
    end

    # Recalculates only the newly inserted gas stop and the one after it.
    def calculate_from(sequence)
      affected = gas_stops.select { |s| s.sequence >= sequence }.first(2)
      previous_stop = gas_stops.select { |s| s.sequence < sequence }.last

      calculate_stops(affected, previous_km: previous_stop ? driving_km_at(previous_stop) : 0.0)
    end

    private

    def calculate_stops(stops, previous_km:)
      return [] unless @trip.fuel_consumption_l_per_100km.present?

      stops.each_with_object([]) do |gas_stop, updated|
        current_km = driving_km_at(gas_stop)
        gas_stop.waypoint.update!(toll: litres_for_segment(current_km - previous_km))
        updated << gas_stop.waypoint
        previous_km = current_km
      end
    end

    # Kilometres driven from the trip's start to a waypoint. The view's trip_distance
    # measures the whole drawn line, which also holds train, bus, walking and ferry
    # legs that burn no fuel.
    def driving_km_at(gas_stop)
      driving_km_by_waypoint.fetch(gas_stop.id) do
        raise "Waypoint #{gas_stop.id} (#{gas_stop.name}) is not on any calculated route of trip #{@trip.id}"
      end
    end

    # { waypoint id => cumulative driving km on arriving there }, over the trip's routes in order.
    def driving_km_by_waypoint
      @driving_km_by_waypoint ||= begin
        metres = 0.0
        routes = @trip.routes.without_geom.includes(:waypoint_start).sort_by { |route| route.waypoint_start.sequence }
        routes.each_with_object({}) do |route, kilometres|
          route.waypoints.to_a[1..].each_with_index do |arriving, index|
            # A route that isn't calculated yet has no segments: it counts as zero km for now.
            metres += route.segments.fetch(index)['distance'].to_f if route.segments.present? && drives_to?(arriving)
            kilometres[arriving.id] = metres / 1000.0
          end
        end
      end
    end

    # A waypoint's profile says how you arrive at it, so a leg burns fuel only when it
    # arrives by car and isn't a ferry crossing. Routing waypoints are pass-throughs and count.
    def drives_to?(waypoint)
      waypoint.profile.start_with?('driving-') && !waypoint.ferry_disembarkment?
    end

    def gas_stops
      @gas_stops ||= @trip.waypoint_distances
                          .where(waypoint_type: :gas_station)
                          .order(:sequence)
    end

    def litres_for_segment(km)
      ((km / 100.0) * @trip.fuel_consumption_l_per_100km.to_f).round(1)
    end
  end
end
