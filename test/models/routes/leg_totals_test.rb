# frozen_string_literal: true

require 'test_helper'

module Routes
  class LegTotalsTest < ActiveSupport::TestCase
    include LegHelpers

    FOOT = ->(waypoint) { waypoint.profile.start_with?('foot-') }

    test 'counts a walking leg that ends at a routing waypoint' do
      waypoints = leg_waypoints([:parking, 'driving-car'], [:routing, 'foot-hiking'],
                                [:attraction, 'foot-hiking'], [:overnight, 'driving-car'])

      assert_equal 3000, distance(waypoints, &FOOT)
      assert_equal 300, leg_route(waypoints, leg_segments(1000, 2000, 4000))
        .leg_duration_for(preloaded_waypoints: waypoints, &FOOT)
    end

    test 'counts a walk back that reaches its last routing waypoint just before the car' do
      waypoints = leg_waypoints([:parking, 'driving-car'], [:attraction, 'foot-hiking'],
                                [:routing, 'foot-hiking'], [:overnight, 'driving-car'])

      assert_equal 3000, distance(waypoints, &FOOT)
    end

    test 'counts the whole crossing when a routing waypoint splits a ferry' do
      waypoints = leg_waypoints([:ferry_boarding, 'driving-car'], [:routing, 'driving-car'],
                                [:ferry_disembarkment, 'driving-car'], [:overnight, 'driving-car'])

      assert_equal 3000, distance(waypoints, &:ferry_disembarkment?)
    end

    test 'does not take a drive up to the boarding point for part of the ferry' do
      waypoints = leg_waypoints([:overnight, 'driving-car'], [:routing, 'driving-car'],
                                [:ferry_boarding, 'driving-car'], [:ferry_disembarkment, 'driving-car'])

      assert_equal 4000, distance(waypoints, &:ferry_disembarkment?)
    end

    private

    def distance(waypoints, &condition)
      leg_route(waypoints, leg_segments(1000, 2000, 4000))
        .leg_distance_for(preloaded_waypoints: waypoints, &condition)
    end
  end
end
