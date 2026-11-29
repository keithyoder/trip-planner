# frozen_string_literal: true

require 'test_helper'

class TileServerFetcherTest < ActiveSupport::TestCase
  BBOX = { lon_min: -37.4, lon_max: -35.4, lat_min: -11.1, lat_max: -9.5 }.freeze
  Area = Struct.new(:left, :top, :width, :height)

  # Replaces the network with a canned reply and records the address asked for.
  class FakeFetcher < Renderer::Map::TileServerFetcher
    attr_reader :requests

    def initialize(reply, **options)
      super(**options)
      @reply = reply
      @requests = []
    end

    private

    def request(uri)
      @requests << uri
      @reply
    end
  end

  Reply = Struct.new(:code, :body) do
    def is_a?(klass)
      klass == Net::HTTPSuccess ? code == '200' : super
    end
  end

  def fetcher(reply = Reply.new('200', "\x89PNG image".b), base_url: 'http://localhost:8080/', **size)
    FakeFetcher.new(reply, base_url: base_url, width_pt: 720, height_pt: 540, **BBOX, **size)
  end

  def page_point(result, lon, lat)
    Renderer::Map::PageGeometry.to_page_point(result, Area.new(0, 540, 720, 540), lon, lat)
  end

  test 'asks for the ground and the names as two images sized for the page' do
    client = fetcher
    result = client.fetch

    base, labels = client.requests.map(&:to_s)
    assert_match %r{\Ahttp://localhost:8080/styles/atlas-base/static/-36\.4\d+,-10\.3\d+,\d+\.\d{6}/1080x810@3x\.png\z},
                 base
    assert_equal base.sub('atlas-base', 'atlas-labels'), labels
    refute_equal result.image_path, result.labels_path
  end

  test 'aligns the overlay with the requested center and zoom' do
    client = fetcher
    result = client.fetch
    lon, lat = client.requests.first.path[%r{static/([^/]+)/}, 1].split(',').map(&:to_f)

    x, y = page_point(result, lon, lat)
    assert_in_delta 360, x, 0.001
    assert_in_delta 270, y, 0.001
  end

  test 'shows the whole box, filling the page in at least one direction' do
    result = fetcher.fetch
    left, top = page_point(result, BBOX[:lon_min], BBOX[:lat_max])
    right, bottom = page_point(result, BBOX[:lon_max], BBOX[:lat_min])

    assert_operator left, :>=, -0.01
    assert_operator right, :<=, 720.01
    assert_operator bottom, :>=, -0.01
    assert_operator top, :<=, 540.01
    gaps = [right - left - 720, top - bottom - 540]
    assert(gaps.any? { |gap| gap.abs < 0.01 })
  end

  test 'carries the map credit' do
    assert_match 'OpenStreetMap', fetcher.fetch.attribution
  end

  test 'asks for the route to be highlighted' do
    assert_equal :highlighter, fetcher.fetch.route_style
  end

  test 'raises when the server refuses the request' do
    error = assert_raises(Renderer::Map::TileMosaicFetcher::FetchError) do
      fetcher(Reply.new('400', 'Invalid size')).fetch
    end

    assert_equal 'Map server returned HTTP 400: Invalid size', error.message
  end

  test 'raises when the server cannot be reached' do
    # Port 1 on this machine refuses connections; nothing leaves it.
    client = Renderer::Map::TileServerFetcher.new(base_url: 'http://127.0.0.1:1', width_pt: 720, height_pt: 540, **BBOX)

    error = assert_raises(Renderer::Map::TileMosaicFetcher::FetchError) { client.fetch }
    assert_match 'could not be reached', error.message
  end

  test 'refuses a map too large for the server' do
    assert_raises(Renderer::Map::TileMosaicFetcher::FetchError) { fetcher(width_pt: 1000).fetch }
  end
end
