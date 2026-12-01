# frozen_string_literal: true

require 'test_helper'

# A day of the trip cannot be started or skipped before the trip is under way.
class RouteStatusTest < ActionDispatch::IntegrationTest
  include LandingTripHelpers

  setup do
    sign_in users(:keith)
    cookies[:locale] = 'en'
    @trip = trips(:one)
    add_route(@trip, from_seq: 100, to_seq: 200, lat_from: -23.0, lat_to: -24.0)
    @route = @trip.routes.joins(:waypoint_start).find_by!(waypoints: { sequence: 100 })
    # The routes page needs a departure time to date each day.
    @route.update_columns(start_time: '8 hours')
  end

  test 'no status buttons before the trip starts' do
    get trip_routes_path(@trip)

    assert_response :success
    assert_select 'form[action=?]', trip_route_path(@trip, @route), 0
  end

  test 'start and skip buttons once the trip is in progress' do
    @trip.update!(status: :in_progress)

    get trip_routes_path(@trip)

    assert_select 'form[action=?]', trip_route_path(@trip, @route), 2
  end

  test 'a route cannot leave planning before the trip starts' do
    %i[in_progress skipped completed].each do |status|
      assert_not @route.reload.update(status: status), status
      assert_includes @route.errors[:status], 'can only change while the trip is in progress'
    end

    patch trip_route_path(@trip, @route), params: { route: { status: 'in_progress' } }

    assert_predicate @route.reload, :planning?
  end

  test 'a route can be started once the trip is in progress' do
    @trip.update!(status: :in_progress)

    assert @route.reload.update(status: :in_progress)
  end
end
