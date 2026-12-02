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
        gas_stop.update!(toll: litres_for_segment(current_km - previous_km))
        updated << gas_stop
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
    # Waypoints are loaded once and sliced per route: Route#waypoints would query for each of
    # the trip's routes (dozens of them).
    def driving_km_by_waypoint
      @driving_km_by_waypoint ||= begin
        waypoints = @trip.waypoints.order(:sequence).to_a
        sequence_of = waypoints.to_h { |waypoint| [waypoint.id, waypoint.sequence] }
        routes = @trip.routes.without_geom.sort_by { |route| sequence_of.fetch(route.waypoint_start_id) }
        metres = 0.0
        routes.each_with_object({}) do |route, kilometres|
          range = (sequence_of.fetch(route.waypoint_start_id) + 1)..sequence_of.fetch(route.waypoint_end_id)
          arriving = waypoints.select { |waypoint| range.cover?(waypoint.sequence) }
          legs = usable_legs(route, arriving)
          arriving.each_with_index do |waypoint, index|
            metres += legs[index]['distance'].to_f if legs && drives_to?(waypoint)
            kilometres[waypoint.id] = metres / 1000.0
          end
        end
      end
    end

    # The route's segments when they line up one-to-one with its waypoints. A route with none
    # is not calculated yet; one with a different count was edited since it was calculated
    # (a waypoint added), so its legs can't be matched to waypoints. Both count as zero km
    # for now, and the stale one is logged.
    def usable_legs(route, arriving)
      return if route.segments.blank?
      return route.segments if route.segments.size == arriving.size

      Rails.logger.warn("[FuelCalculator] route #{route.id} has #{route.segments.size} segments for " \
                        "#{arriving.size} legs; counting it as 0 km until it is recalculated")
      nil
    end

    # A waypoint's profile says how you arrive at it, so a leg burns fuel only when it
    # arrives by car and isn't a ferry crossing. Routing waypoints are pass-throughs and count.
    def drives_to?(waypoint)
      waypoint.profile.start_with?('driving-') && !waypoint.ferry_disembarkment?
    end

    def gas_stops
      # Waypoints themselves, not the waypoint_distances view: its distances are no longer used here
      # and it measures every route's geometry on each query.
      @gas_stops ||= @trip.waypoints.where(waypoint_type: :gas_station).order(:sequence).to_a
    end

    def litres_for_segment(km)
      ((km / 100.0) * @trip.fuel_consumption_l_per_100km.to_f).round(1)
    end
  end
end
