# frozen_string_literal: true

require 'test_helper'

module Renderer
  module Text
    class StopsListTest < ActiveSupport::TestCase
      FakeRoute = Struct.new(:waypoints)

      test 'lists the ends of the day and the places we spend time at' do
        waypoints = [
          waypoint(1, :overnight, nil),
          waypoint(2, :parking, 0),
          waypoint(3, :attraction, 3600),
          waypoint(4, :routing, 600),
          waypoint(5, :parking, nil),
          waypoint(6, :parking, 600),
          waypoint(7, :overnight, 0)
        ]

        assert_equal [1, 3, 6, 7], listed(waypoints)
      end

      test 'keeps a waypoint where the clock changes' do
        waypoints = [waypoint(1, :overnight, nil), waypoint(2, :border_crossing, 0), waypoint(3, :overnight, 0)]

        assert_equal [1, 2, 3], listed(waypoints, 2 => { clock_change: 60 })
      end

      private

      def waypoint(id, type, delay)
        Waypoint.new(id: id, waypoint_type: type, delay: delay)
      end

      def listed(waypoints, times = {})
        StopsList.new(route: FakeRoute.new(waypoints), locale: 'en', waypoint_times: times).stops.map(&:id)
      end
    end
  end
end
