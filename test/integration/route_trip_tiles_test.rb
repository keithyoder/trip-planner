# frozen_string_literal: true

require 'test_helper'

# The route page and the trip page draw our own map tiles (the same server as the trip log
# page and the dashboard) when WEB_TILES_URL is set; each page hands the URL to the map
# script as a data attribute on the map element.
class RouteTripTilesTest < ActionDispatch::IntegrationTest
  include LandingTripHelpers

  TILES = 'https://trip.example.test/tiles/atlas-web/{z}/{x}/{y}.png'

  setup do
    sign_in users(:keith)
    cookies[:locale] = 'en'
    @trip = trips(:one)
    @trip.update_columns(start_on: Date.new(2027, 1, 30))
    add_route(@trip, from_seq: 100, to_seq: 200, lat_from: -23.0, lat_to: -24.0)
    @route = @trip.routes.joins(:waypoint_start).find_by!(waypoints: { sequence: 100 })
    @route.update_columns(start_time: '8 hours')
    Waypoint.where(trip: @trip).update_all("lonlat = ST_GeogFromText('SRID=4326;POINT(-46.6 -23.5)')")
  end

  def with_tiles_url(value)
    previous = ENV.fetch('WEB_TILES_URL', nil)
    ENV['WEB_TILES_URL'] = value
    yield
  ensure
    ENV['WEB_TILES_URL'] = previous
  end

  test 'the route map hands our tile server to the script' do
    with_tiles_url(TILES) do
      get trip_route_path(@trip, @route)

      assert_response :success
      assert_select '#routescontainer[data-tile-url=?]', TILES
    end
  end

  test 'the trip map hands our tile server to the script' do
    with_tiles_url(TILES) do
      get trip_path(@trip)

      assert_response :success
      assert_select '#container[data-tile-url=?]', TILES
    end
  end

  test 'without a tile server neither map has the attribute, so both use OpenStreetMap' do
    with_tiles_url(nil) do
      get trip_route_path(@trip, @route)
      assert_select '#routescontainer'
      assert_select '#routescontainer[data-tile-url]', count: 0

      get trip_path(@trip)
      assert_select '#container'
      assert_select '#container[data-tile-url]', count: 0
    end
  end
end
