# frozen_string_literal: true

require 'test_helper'

module Routing
  class SimplifiedLinesTest < ActiveSupport::TestCase
    include LandingTripHelpers

    setup do
      @trip = trips(:one)
      add_route(@trip, from_seq: 100, to_seq: 200, lat_from: -23.0, lat_to: -24.0)
      @route = @trip.routes.joins(:waypoint_start).find_by!(waypoints: { sequence: 100 })
    end

    test 'drops points within the tolerance, keeps bends and both ends, as [lat, lon]' do
      # The second point is about 1 m off the straight line, the third about 1 km.
      write_geom('-46.6 -23.0 0 0, -46.60401 -23.2 0 1, -46.61 -23.5 0 2, -46.6 -24.0 0 3')

      assert_equal [[[-23.0, -46.6], [-23.5, -46.61], [-24.0, -46.6]]], lines
    end

    test 'leaves out routes without a geometry' do
      Route.where(id: @route.id).update_all(geom: nil)

      assert_empty lines
    end

    private

    def lines
      SimplifiedLines.call(Route.where(id: @route.id), tolerance: SimplifiedLines::DAY_TOLERANCE)
    end

    def write_geom(points)
      Route.where(id: @route.id).update_all("geom = ST_GeogFromText('SRID=4326;LINESTRING ZM(#{points})')")
    end
  end
end
