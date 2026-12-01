# frozen_string_literal: true

require 'test_helper'

# The route page's map, panel and elevation profile are wired to one controller,
# which opens the map full screen on phones.
class RoutePageMapTest < ActionDispatch::IntegrationTest
  include LandingTripHelpers

  setup do
    sign_in users(:keith)
    cookies[:locale] = 'en'
    @trip = trips(:one)
    @trip.update_columns(start_on: Date.new(2027, 1, 30))
    add_route(@trip, from_seq: 100, to_seq: 200, lat_from: -23.0, lat_to: -24.0)
    @route = @trip.routes.joins(:waypoint_start).find_by!(waypoints: { sequence: 100 })
    @route.update_columns(start_time: '8 hours')
    zone = Boundary.create!(name: 'tz', level: 2, osm_id: 9100, timezone: 'America/Sao_Paulo')
    @trip.waypoints.find_each do |waypoint|
      Waypoint.where(id: waypoint.id).update_all("lonlat = ST_GeogFromText('SRID=4326;POINT(-46.6 -23.5)')")
      waypoint.boundaries << zone
    end
  end

  test 'one controller spans the map, the directions and the elevation profile' do
    get trip_route_path(@trip, @route)

    assert_response :success
    assert_select '.route-content[data-controller=routes][data-action*=?]', 'directions:show->routes#showStep' do
      assert_select '#routescontainer[data-routes-target=container]'
      assert_select 'button.route-map-open[data-action=?][aria-label=?]', 'routes#openMap', 'Open the map'
      assert_select 'button.route-map-close[data-action=?]', 'routes#closeMap'
      assert_select '.route-panel [data-controller=directions]'
      assert_select '.route-elevation #elevation-chart-wrapper'
    end
  end

  test 'a route without a line has no map controls' do
    Route.where(id: @route.id).update_all(geom: nil)

    get trip_route_path(@trip, @route)

    assert_response :success
    assert_select '[data-controller=routes]', 0
    assert_select '.route-map-open', 0
  end
end
