# frozen_string_literal: true

require 'test_helper'

class TripsControllerTest < ActionDispatch::IntegrationTest
  include LandingTripHelpers

  setup do
    sign_in users(:keith)
    @trip = trips(:one)
  end

  test 'should get index' do
    get trips_url
    assert_response :success
  end

  test 'should get new' do
    get new_trip_url
    assert_response :success
  end

  test 'should create trip' do
    assert_difference('Trip.count') do
      post trips_url, params: { trip: { name: @trip.name, start_on: @trip.start_on } }
    end

    assert_redirected_to trip_url(Trip.last)
  end

  test 'should show trip' do
    get trip_url(@trip)
    assert_response :success
    # No routes yet, so no line for the map to draw.
    assert_select '#container:not([data-route])'
  end

  test 'should show a line for each route on the trip map' do
    add_route(@trip, from_seq: 100, to_seq: 200, lat_from: -23.0, lat_to: -24.0)

    get trip_url(@trip)

    assert_select '#container[data-route=?]', '[[[-23,-46.6],[-24,-46.6]]]'
  end

  test 'should get edit' do
    get edit_trip_url(@trip)
    assert_response :success
  end

  test 'should update trip' do
    patch trip_url(@trip), params: { trip: { name: @trip.name, start_on: @trip.start_on } }
    assert_redirected_to trip_url(@trip)
  end

  test 'should destroy trip' do
    assert_difference('Trip.count', -1) do
      delete trip_url(@trip)
    end

    assert_redirected_to trips_url
  end
end
