# frozen_string_literal: true

require 'test_helper'

# The calendar tile of the route page and the trip log, and where picking a date leads.
class RouteDatePickerTest < ActionDispatch::IntegrationTest
  include LandingTripHelpers

  # Two driving days with a rest day between them: Jan 30 and Feb 1.
  setup do
    sign_in users(:keith)
    cookies[:locale] = 'en'
    @trip = trips(:one)
    @trip.update_columns(start_on: Date.new(2027, 1, 30))
    add_route(@trip, from_seq: 100, to_seq: 200, lat_from: -23.0, lat_to: -24.0)
    add_route(@trip, from_seq: 200, to_seq: 300, lat_from: -24.0, lat_to: -25.0)
    @first, @second = @trip.routes.joins(:waypoint_start).order('waypoints.sequence').to_a
    @first.update_columns(start_time: '8 hours')
    @second.update_columns(start_time: '2 days 8 hours')
    # The route page shows sun times, which need each waypoint's place and timezone.
    zone = Boundary.create!(name: 'tz', level: 2, osm_id: 9100, timezone: 'America/Sao_Paulo')
    @trip.waypoints.find_each do |waypoint|
      Waypoint.where(id: waypoint.id).update_all("lonlat = ST_GeogFromText('SRID=4326;POINT(-46.6 -23.5)')")
      waypoint.boundaries << zone
    end
  end

  test 'shows the date as a tile limited to the days of the trip, with the arrows' do
    get trip_route_path(@trip, @first)

    assert_response :success
    assert_select '.date-tile-month', 'Jan'
    assert_select '.date-tile-day', '30'
    assert_select '.date-tile-weekday', 'Sat'
    assert_select '.date-tile input[type=date][value=?][min=?][max=?]', '2027-01-30', '2027-01-30', '2027-02-01'
    assert_select '.page-header-nav a[href=?]', trip_route_path(@trip, @second)
    assert_select '.page-header-title p', 0
  end

  test 'the trip log shows its date as an unlimited tile, with the arrows' do
    travel_to(Time.zone.local(2027, 2, 10, 12)) { get trip_logs_path(date: '2027-02-01') }

    assert_response :success
    assert_select '.page-header h1', 'Trip log'
    assert_select '.date-tile-day', '1'
    assert_select '.date-tile[data-date-picker-url-value=?]', trip_logs_path
    assert_select '.date-tile input[type=date][value=?]:not([min]):not([max])', '2027-02-01'
    assert_select '.page-header-nav a[href=?]', trip_logs_path(date: '2027-01-31')
    assert_select '.page-header-nav a[href=?]', trip_logs_path(date: '2027-02-02')
    assert_select '.page-header-title p', 0
  end

  test 'the trip log spells out the year when it is not this one' do
    travel_to(Time.zone.local(2027, 2, 10, 12)) { get trip_logs_path(date: '2026-12-01') }

    assert_select '.page-header-title p', '2026'
  end

  test 'a date with a route goes to it' do
    get on_date_trip_routes_path(@trip, date: '2027-02-01')

    assert_redirected_to trip_route_path(@trip, @second)
    assert_nil flash[:notice]
  end

  test 'a rest day goes to the next route and says so' do
    get on_date_trip_routes_path(@trip, date: '2027-01-31')

    assert_redirected_to trip_route_path(@trip, @second)
    assert_match(/No route on Sunday, January 31, 2027/, flash[:notice])
  end

  test 'dates outside the trip go to its first or last route' do
    get on_date_trip_routes_path(@trip, date: '2027-01-01')
    assert_redirected_to trip_route_path(@trip, @first)

    get on_date_trip_routes_path(@trip, date: '2027-03-01')
    assert_redirected_to trip_route_path(@trip, @second)
  end

  test 'a trip without routes goes to the routes page' do
    @trip.routes.delete_all

    get on_date_trip_routes_path(@trip, date: '2027-01-30')

    assert_redirected_to trip_routes_path(@trip)
  end

  test 'refuses something that is not a date' do
    get on_date_trip_routes_path(@trip, date: 'tomorrow')

    assert_response :bad_request
  end
end
