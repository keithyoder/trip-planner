# frozen_string_literal: true

require 'test_helper'

# The live dashboard draws our own map tiles (the same server as the trip log page) when
# WEB_TILES_URL is set; the page hands the URL to the map script as a data attribute.
class DashboardTilesTest < ActionDispatch::IntegrationTest
  TILES = 'https://trip.example.test/tiles/styles/atlas-web/{z}/{x}/{y}.png'

  setup { sign_in users(:keith) }

  def with_tiles_url(value)
    previous = ENV.fetch('WEB_TILES_URL', nil)
    ENV['WEB_TILES_URL'] = value
    yield
  ensure
    ENV['WEB_TILES_URL'] = previous
  end

  test 'the map hands our tile server to the script' do
    with_tiles_url(TILES) do
      get dashboard_path

      assert_select '#map[data-tile-url=?]', TILES
    end
  end

  test 'without a tile server the map has no tile attribute, so it uses OpenStreetMap' do
    with_tiles_url(nil) do
      get dashboard_path

      assert_select '#map'
      assert_select '#map[data-tile-url]', count: 0
    end
  end

  test 'the page no longer loads tiles from Stadia' do
    with_tiles_url(TILES) do
      get dashboard_path

      assert_no_match(/stadiamaps/, response.body)
    end
  end
end
