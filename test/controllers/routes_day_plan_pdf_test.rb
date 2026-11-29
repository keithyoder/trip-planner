# frozen_string_literal: true

require 'test_helper'

class RoutesDayPlanPdfTest < ActionDispatch::IntegrationTest
  include LandingTripHelpers

  TILE = Rails.root.join('app/assets/images/landing/avatar-128.png').to_s

  setup do
    sign_in users(:keith)
    @trip = trips(:one)
    @trip.update_columns(start_on: Date.new(2027, 2, 1))
    add_route(@trip, from_seq: 1, to_seq: 2, lat_from: -23.0, lat_to: -23.5)
    @route = Route.find_by!(trip: @trip)
    @route.update_columns(start_time: 8.hours, segments: [segment])
    [@route.waypoint_start, @route.waypoint_end].each_with_index { |wp, i| place(wp, lat: -23.0 - (i * 0.5)) }

    # No test may reach a tile, weather or coverage server.
    @connections = []
    connections = @connections
    @connect = Net::HTTP.instance_method(:connect)
    Net::HTTP.send(:define_method, :connect) do
      connections << address
      raise SocketError, 'network disabled in tests'
    end
    fetcher = Renderer::Map::TileMosaicFetcher
    @fetch = fetcher.instance_method(:fetch)
    # Tiles cached by earlier real renders must not satisfy the tests.
    @tile_cache_path = fetcher.instance_method(:tile_cache_path)
    fetcher.send(:define_method, :tile_cache_path) { |*| Rails.root.join('tmp/no_such_tile_cache/tile.png') }
    # CI has no .env, and no real key is ever needed here.
    @api_key = ENV.fetch('STADIA_MAPS_API_KEY', nil)
    ENV['STADIA_MAPS_API_KEY'] = 'test-key'
    # A local .env may point at the map server; these tests cover Stadia tiles.
    @map_server = ENV.delete('MAP_SERVER_URL')
  end

  teardown do
    Net::HTTP.send(:define_method, :connect, @connect)
    Renderer::Map::TileMosaicFetcher.send(:define_method, :fetch, @fetch)
    Renderer::Map::TileMosaicFetcher.send(:define_method, :tile_cache_path, @tile_cache_path)
    Renderer::Map::TileMosaicFetcher.send(:private, :tile_cache_path)
    ENV['STADIA_MAPS_API_KEY'] = @api_key
    ENV['MAP_SERVER_URL'] = @map_server
  end

  test 'downloads the day as a PDF without calling any external service' do
    fake_basemap

    get day_plan_pdf_trip_route_url(@trip, @route)

    assert_response :success
    assert_equal 'application/pdf', response.media_type
    assert response.body.start_with?('%PDF')
    assert_match 'day-plan-2027-02-01-en.pdf', response.headers['Content-Disposition']
    assert_empty @connections
  end

  test 'the route page opens the PDF in a new tab' do
    get trip_route_url(@trip, @route)

    assert_select "a[href='#{day_plan_pdf_trip_route_path(@trip, @route)}'][target='_blank'][data-turbo='false']",
                  text: /Day plan PDF/
  end

  test 'says why instead of producing a PDF without its basemap' do
    get day_plan_pdf_trip_route_url(@trip, @route)

    assert_redirected_to trip_route_url(@trip, @route)
    assert_match %r{Could not create the day plan PDF: Tile \d+/\d+/\d+ fetch failed}, flash[:alert]
    assert_no_match(/api_key|test-key/, flash[:alert])
  end

  test 'names the setting when the tile key is missing' do
    ENV.delete('STADIA_MAPS_API_KEY')

    get day_plan_pdf_trip_route_url(@trip, @route)

    assert_match 'STADIA_MAPS_API_KEY is not set', flash[:alert]
    assert_empty @connections
  end

  test 'a stop has a temperature only when an estimate is already cached' do
    waypoint = @route.waypoint_end

    assert_nil waypoint.cached_temperature(15)

    WeatherEstimate.create!(lat: -23.5, lon: -46.6, planned_date: waypoint.planned_date, source: 'climate_normal',
                            temp_min_c: 18, temp_max_c: 28,
                            created_at: 1.year.ago, updated_at: 1.year.ago)

    assert_includes 18..28, waypoint.cached_temperature(15)
    assert_empty @connections
  end

  private

  # Coordinates, and a boundary to give the waypoint its timezone.
  def place(waypoint, lat:)
    waypoint.update_columns(lonlat: "POINT(-46.6 #{lat})")
    boundary = Boundary.create!(name: "tz #{waypoint.id}", level: 2, osm_id: 9100 + waypoint.id,
                                timezone: 'America/Sao_Paulo')
    ActiveRecord::Base.connection.execute(
      "INSERT INTO boundaries_waypoints (boundary_id, waypoint_id) VALUES (#{boundary.id}, #{waypoint.id})"
    )
  end

  def segment
    { 'distance' => 55_000, 'duration' => 3600,
      'steps' => [{ 'distance' => 55_000, 'duration' => 3600, 'name' => 'BR-116', 'way_points' => [0, 1] }] }
  end

  # A stand-in for the stitched tiles, projected the same way as the real ones.
  def fake_basemap
    Renderer::Map::TileMosaicFetcher.send(:define_method, :fetch) do
      mercator = Renderer::Map::WebMercator.new(10)
      west, north = mercator.lonlat_to_pixel(@lon_min, @lat_max)
      east, south = mercator.lonlat_to_pixel(@lon_max, @lat_min)
      Renderer::Map::TileMosaicFetcher::Result.new(
        image_path: TILE, labels_path: nil, pixel_width: east - west, pixel_height: south - north,
        mercator: mercator, crop_origin: [west, north], attribution: Renderer::Map::TileMosaicFetcher::ATTRIBUTION,
        route_style: :faint
      )
    end
  end
end
