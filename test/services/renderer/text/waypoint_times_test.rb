# frozen_string_literal: true

require 'test_helper'

module Renderer
  module Text
    class WaypointTimesTest < ActiveSupport::TestCase
      include LandingTripHelpers

      FakeLine = Struct.new(:coordinates)
      FakeSequence = Struct.new(:start_time_sequence)
      FakeRoute = Struct.new(:route_sequence, :geom, :trip, :waypoints, :segments, :waypoint_start_id)

      setup do
        @trip = trips(:one)
        @trip.update_columns(start_on: Date.new(2027, 5, 19))
      end

      # Acre keeps UTC-5 and Rondonia UTC-4, so the same moment reads an hour later across the border.
      test 'times are on the clock of the waypoint they belong to' do
        route = acre_to_rondonia
        times = WaypointTimes.new(route).call
        rio_branco, border, porto_velho = route.waypoints

        assert_equal '08:00 -0500', times[rio_branco.id][:departure].strftime('%H:%M %z')
        assert_equal '10:00 -0500', times[border.id][:arrival].strftime('%H:%M %z')
        assert_nil times[border.id][:clock_change]
        # 8h after the start is 16:00 in Acre, 17:00 in Rondonia
        assert_equal '17:00 -0400', times[porto_velho.id][:arrival].strftime('%H:%M %z')
        assert_equal 60, times[porto_velho.id][:clock_change]
      end

      test 'a day inside one zone has no clock change' do
        route = acre_to_rondonia(zones: ['America/Rio_Branco'] * 3)
        assert(WaypointTimes.new(route).call.values.all? { |entry| entry[:clock_change].nil? })
      end

      private

      def acre_to_rondonia(zones: %w[America/Rio_Branco America/Rio_Branco America/Porto_Velho])
        ids = [1, 2, 3].map { |seq| insert_waypoint(@trip, 8000 + seq, at: [-67.8 + seq, -9.9]) }
        waypoints = Waypoint.where(id: ids).order(:sequence).to_a
        waypoints.zip(zones).each { |waypoint, zone| waypoint.define_singleton_method(:timezone) { zone } }
        line = FakeLine.new([[-67.8, -9.9, 0, 0], [-66.8, -9.9, 0, 7200], [-65.8, -9.9, 0, 28_800]])
        segments = [{ 'steps' => [{ 'way_points' => [0, 1] }] }, { 'steps' => [{ 'way_points' => [1, 2] }] }]
        FakeRoute.new(FakeSequence.new(8.hours), line, @trip, waypoints, segments, waypoints.first.id)
      end
    end
  end
end
