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

  test 'should show exchange rates for the countries on the trip' do
    waypoint_id = insert_waypoint(@trip, 100)
    brazil = Boundary.create!(name: 'Brasil', level: 2, osm_id: 9001)
    chile = Boundary.create!(name: 'Chile', level: 2, osm_id: 9002)
    Waypoint.find(waypoint_id).boundaries << [brazil, chile]

    with_fixed_exchange_rates { get currencies_trip_url(@trip) }

    assert_response :success
    assert_select 'tbody tr', 2
    assert_select 'tbody tr', /CLP/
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

  private

  # The real bank reads a cached rates file, or calls the API when there is none.
  def with_fixed_exchange_rates
    original = Money.default_bank
    bank = Money::Bank::VariableExchange.new
    bank.add_rate('BRL', 'CLP', 170)
    bank.add_rate('CLP', 'BRL', 0.0059)
    def bank.rates_timestamp = nil
    Money.default_bank = bank
    yield
  ensure
    Money.default_bank = original
  end
end
