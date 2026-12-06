# frozen_string_literal: true

require 'test_helper'

module Routing
  class BoatServiceTest < ActiveSupport::TestCase
    test 'draws one water segment between each pair of waypoints' do
      waypoints = [[-68.30, -54.80], [-68.20, -54.85], [-68.08, -54.87]].map.with_index do |(lon, lat), i|
        Waypoint.new(name: "Point #{i}", lonlat: Waypoint::GEO_FACTORY.point(lon, lat))
      end

      leg = BoatService.new(waypoints).fetch_leg

      assert_equal(3, leg.coordinates.size)
      assert_equal([[0, 1], [1, 2]], leg.segments.map { |segment| segment[:steps].first[:way_points] })
      assert_equal([[0, 1], [1, 2]], leg.surfaces_values.map { |from, to, _| [from, to] })
      first = leg.segments.first
      assert_in_delta(first[:distance] / (BoatService::SPEED_KMH / 3.6), first[:duration], 0.1)
    end
  end
end
