# frozen_string_literal: true

require 'test_helper'

class DownloadAreaTest < ActiveSupport::TestCase
  Line = Struct.new(:coordinates)
  Route = Struct.new(:geom, :waypoints)

  # About 110 km east along the equator, starting at this longitude.
  def route(lon)
    Route.new(Line.new([[lon, 0.0], [lon + 0.5, 0.01], [lon + 1.0, 0.0]]), [])
  end

  def area(*routes)
    result = Renderer::Map::DownloadArea.new(routes).call
    [JSON.parse(result.geojson), result.square_km]
  end

  test 'covers the page of each route, with a margin' do
    shape, = area(route(0.0))
    lons, lats = shape.fetch('coordinates').first.transpose

    assert_equal 'Polygon', shape.fetch('type')
    # A tenth of the route as page margin, then the download margin.
    assert_in_delta(-0.35, lons.min, 0.001)
    assert_in_delta 1.35, lons.max, 0.001
    # The page is 4:3, so it reaches well north and south of an east-west road.
    assert_operator lats.max, :>, 0.5
  end

  test 'merges routes that meet and keeps distant ones apart' do
    _, single = area(route(0.0))
    joined, joined_size = area(route(0.0), route(1.0))
    apart, apart_size = area(route(0.0), route(20.0))

    assert_equal 'Polygon', joined.fetch('type')
    assert_operator joined_size, :<, single * 2
    assert_equal 'MultiPolygon', apart.fetch('type')
    assert_in_delta single * 2, apart_size, single * 0.01
  end

  test 'keeps a downloaded area while changed routes stay inside it' do
    downloaded = Renderer::Map::DownloadArea.new([route(0.0)]).call.geojson
    nearby = route(0.2)
    far = route(0.5)

    assert_empty Renderer::Map::DownloadArea.new([route(0.0), nearby]).outside(downloaded)
    assert_equal [far], Renderer::Map::DownloadArea.new([nearby, far]).outside(downloaded)
  end

  test 'sets aside routes whose line cannot be read' do
    good = route(0.0)
    broken = Object.new
    def broken.geom
      raise RGeo::Error::InvalidGeometry, 'LineString Cannot Have 1 Point'
    end

    assert_equal [[good], [broken]], Renderer::Map::DownloadArea.partition_readable([good, broken])
  end

  test 'refuses to describe an empty area' do
    assert_raises(RuntimeError) { area(Route.new(nil, [])) }
  end
end
