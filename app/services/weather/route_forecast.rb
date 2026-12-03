# frozen_string_literal: true

# app/services/weather/route_forecast.rb
#
# Builds a time-sliced temperature forecast for a route by sampling each
# non-routing waypoint's HourlyTemperature diurnal curve at the waypoint's
# estimated arrival time.
#
# Arrival times come from Renderer::Text::WaypointTimes, the same ones the
# directions list and the day plan print, so the temperature is read at the
# hour on the clock where the waypoint is (a day that crosses a timezone
# border would otherwise sample the wrong hour after it).
#
# == Usage
#
#   forecast = Weather::RouteForecast.new(route)
#   forecast.entries  # => Array<Weather::RouteForecast::Entry>
#
# Each Entry responds to:
#   .waypoint      – Waypoint
#   .arrival_time  – Time, on the clock at the waypoint, or nil if timing data is unavailable
#   .temperature   – Float (°C) or nil if weather data is unavailable
#
# The first entry is the departure waypoint; its arrival_time is the route
# start time.
#
module Weather
  class RouteForecast
    Entry = Data.define(:waypoint, :arrival_time, :temperature)

    attr_reader :route

    # @param route [Route]
    def initialize(route)
      @route = route
    end

    # @return [Array<Entry>]
    def entries
      @entries ||= build_entries
    end

    private

    def build_entries
      times = Renderer::Text::WaypointTimes.new(@route).call
      return [] if times.empty?

      @route.waypoints.reject(&:routing?).map do |waypoint|
        # The departure waypoint has no arrival; its time is the route's start.
        entry   = times[waypoint.id]
        arrival = entry && (entry[:arrival] || entry[:departure])

        Entry.new(waypoint: waypoint, arrival_time: arrival, temperature: sample_temperature(waypoint, arrival))
      end
    end

    # Samples the waypoint's diurnal curve at the arrival hour, which is
    # already the hour at the waypoint.
    #
    # @param waypoint     [Waypoint]
    # @param arrival_time [Time, nil]
    # @return [Float, nil] temperature in °C
    def sample_temperature(waypoint, arrival_time)
      return nil unless arrival_time

      waypoint.hourly_temperature_curve&.at(arrival_time.hour)
    end
  end
end
