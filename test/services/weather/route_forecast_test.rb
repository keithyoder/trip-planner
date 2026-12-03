# frozen_string_literal: true

require 'test_helper'

module Weather
  class RouteForecastTest < ActiveSupport::TestCase
    include LandingTripHelpers

    FakeLine = Struct.new(:coordinates)
    FakeSequence = Struct.new(:start_time_sequence)
    FakeRoute = Struct.new(:route_sequence, :geom, :trip, :waypoints, :segments, :waypoint_start_id)
    # A curve that answers with the hour it was asked for, so the test sees which hour was sampled.
    HourCurve = Struct.new(:unused) do
      def at(hour) = hour.to_f
    end

    # Acre keeps UTC-5 and Rondonia UTC-4: leaving Rio Branco at 08:00, eight hours
    # later is 16:00 there and 17:00 in Porto Velho.
    test 'temperature is sampled at the hour on the clock where the waypoint is' do
      trip = trips(:one)
      trip.update_columns(start_on: Date.new(2027, 5, 19))
      ids = [1, 2].map { |seq| insert_waypoint(trip, 8000 + seq, at: [-67.8 + seq, -9.9]) }
      waypoints = Waypoint.where(id: ids).order(:sequence).to_a
      waypoints.zip(%w[America/Rio_Branco America/Porto_Velho]).each do |waypoint, zone|
        waypoint.define_singleton_method(:timezone) { zone }
        waypoint.define_singleton_method(:hourly_temperature_curve) { HourCurve.new }
      end
      line = FakeLine.new([[-67.8, -9.9, 0, 0], [-65.8, -9.9, 0, 28_800]])
      segments = [{ 'steps' => [{ 'way_points' => [0, 1] }] }]
      route = FakeRoute.new(FakeSequence.new(8.hours), line, trip, waypoints, segments, waypoints.first.id)

      departure, arrival = RouteForecast.new(route).entries

      assert_equal 8.0, departure.temperature
      assert_equal 17.0, arrival.temperature
      assert_equal 17, arrival.arrival_time.hour
    end
  end
end
