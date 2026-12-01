# frozen_string_literal: true

require 'test_helper'

class RoutesControllerTest < ActionDispatch::IntegrationTest
  include LandingTripHelpers

  setup do
    sign_in users(:keith)
    @trip = trips(:one)
  end

  test 'should get new' do
    get new_trip_route_url(@trip)
    assert_response :success
  end

  test 'deleting a route returns to the routes of its trip' do
    add_route(@trip, from_seq: 100, to_seq: 200, lat_from: -23.0, lat_to: -24.0)
    route = @trip.routes.joins(:waypoint_start).find_by!(waypoints: { sequence: 100 })

    assert_difference('Route.count', -1) { delete trip_route_url(@trip, route) }

    assert_redirected_to trip_routes_url(@trip)
    assert_response :see_other
  end
end
