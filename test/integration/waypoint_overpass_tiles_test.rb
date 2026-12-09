# frozen_string_literal: true

require 'test_helper'

# The waypoint pages and the Overpass map draw our own map tiles (the same server as the
# other maps) when WEB_TILES_URL is set; each page hands the URL to the map script as a
# data attribute on the map element.
class WaypointOverpassTilesTest < ActionDispatch::IntegrationTest
  include LandingTripHelpers
  include ClassMethodStubbing

  TILES = 'https://trip.example.test/tiles/atlas-web/{z}/{x}/{y}.png'

  # Stands in for Overpass, which would otherwise call the real API.
  class NoPois
    def close_to_route = []
    def pois_for_map = []
  end

  setup do
    sign_in users(:keith)
    cookies[:locale] = 'en'
    @trip = trips(:one)
    @waypoint = waypoints(:one)
  end

  def with_tiles_url(value)
    previous = ENV.fetch('WEB_TILES_URL', nil)
    ENV['WEB_TILES_URL'] = value
    yield
  ensure
    ENV['WEB_TILES_URL'] = previous
  end

  def overpass_path_for_a_route
    add_route(@trip, from_seq: 100, to_seq: 200, lat_from: -23.0, lat_to: -24.0)
    Waypoint.where(trip: @trip, lonlat: nil).update_all("lonlat = ST_GeogFromText('SRID=4326;POINT(-46.6 -23.5)')")
    route = @trip.routes.joins(:waypoint_start).find_by!(waypoints: { sequence: 100 })
    trip_route_overpass_path(@trip, route, Overpass::CATEGORIES.keys.first)
  end

  test 'the waypoint page map hands our tile server to the script' do
    with_tiles_url(TILES) do
      get trip_waypoint_path(@trip, @waypoint)

      assert_response :success
      assert_select '#mycontainer[data-tile-url=?]', TILES
    end
  end

  test 'the waypoint list map hands our tile server to the script' do
    with_tiles_url(TILES) do
      get trip_waypoints_path(@trip)

      assert_response :success
      assert_select '#waypointsmap[data-tile-url=?]', TILES
    end
  end

  test 'the Overpass map hands our tile server to the script' do
    path = overpass_path_for_a_route

    with_class_method(Overpass, :new, ->(*) { NoPois.new }) do
      with_tiles_url(TILES) do
        get path

        assert_response :success
        assert_select '#map[data-tile-url=?]', TILES
      end
    end
  end

  test 'without a tile server none of the maps has the attribute, so all use OpenStreetMap' do
    path = overpass_path_for_a_route

    with_class_method(Overpass, :new, ->(*) { NoPois.new }) do
      with_tiles_url(nil) do
        get trip_waypoint_path(@trip, @waypoint)
        assert_select '#mycontainer'
        assert_select '#mycontainer[data-tile-url]', count: 0

        get trip_waypoints_path(@trip)
        assert_select '#waypointsmap'
        assert_select '#waypointsmap[data-tile-url]', count: 0

        get path
        assert_select '#map'
        assert_select '#map[data-tile-url]', count: 0
      end
    end
  end
end
