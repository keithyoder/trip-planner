# frozen_string_literal: true

require 'test_helper'

class RouteSignalTest < ActiveSupport::TestCase
  include LandingTripHelpers

  # A degree of latitude is about 111 km, so these points are ~111 m apart.
  def samples(*statuses)
    statuses.each_with_index.map { |status, i| [-46.6, -23.0 - (i * 0.001), status] }
  end

  def statuses(stretches)
    stretches.map(&:status)
  end

  test 'splits the road where the signal changes, without breaks in the line' do
    stretches = NetworkCoverage::RouteSignal.stretches_from(
      samples(*([:signal] * 3), *([:no_signal] * 12), *([:signal] * 3))
    )

    assert_equal %i[signal no_signal signal], statuses(stretches)
    stretches.each_cons(2) { |a, b| assert_equal a.coordinates.last, b.coordinates.first }
  end

  test 'draws a loss of signal under a kilometre as signal' do
    stretches = NetworkCoverage::RouteSignal.stretches_from(
      samples(:signal, :signal, :no_signal, :no_signal, :signal, :signal)
    )

    assert_equal [:signal], statuses(stretches)
    assert_equal 6, stretches.first.coordinates.size
  end

  test 'fills a short gap at the end of the road' do
    stretches = NetworkCoverage::RouteSignal.stretches_from(samples(:signal, :signal, :no_signal, :no_signal))

    assert_equal [:signal], statuses(stretches)
  end

  test 'keeps a short gap that touches road with no data' do
    stretches = NetworkCoverage::RouteSignal.stretches_from(
      samples(:signal, :signal, :no_signal, :no_data, :no_data)
    )

    assert_equal %i[signal no_signal no_data], statuses(stretches)
  end

  test 'marks a whole route with no fetched coverage as having no data' do
    trip = trips(:one)
    add_route(trip, from_seq: 101, to_seq: 102, lat_from: -23.0, lat_to: -23.1)

    stretches = NetworkCoverage::RouteSignal.new(Route.where(trip: trip).order(:id).last).stretches

    assert_equal [:no_data], statuses(stretches)
    assert_operator stretches.first.coordinates.size, :>, 50
  end

  test 'finds signal along the road from the fetched coverage of its country' do
    trip = trips(:one)
    add_route(trip, from_seq: 101, to_seq: 102, lat_from: -23.0, lat_to: -23.3)
    insert_country('Brasil', south: -23.2, north: -22.9)
    insert_coverage(trip, 'cobertura_movel_4G_BR', south: -23.1, north: -22.9)

    stretches = NetworkCoverage::RouteSignal.new(Route.where(trip: trip).order(:id).last).stretches

    assert_equal %i[signal no_signal no_data], statuses(stretches)
    assert_in_delta(-23.1, stretches[1].coordinates.first[1], 0.002)
    assert_in_delta(-23.2, stretches[2].coordinates.first[1], 0.002)
  end

  private

  def square(south:, north:)
    "SRID=4326;MULTIPOLYGON(((-47 #{south}, -46 #{south}, -46 #{north}, -47 #{north}, -47 #{south})))"
  end

  def insert_country(name, south:, north:)
    Boundary.insert_all([{ name: name, level: 2, geom: square(south: south, north: north), osm_id: 999_001,
                           created_at: Time.current, updated_at: Time.current }])
  end

  def insert_coverage(trip, layer, south:, north:)
    NetworkCoverage::Feature.upsert_from_geojson!(
      trip: trip, provider: 'claro', layer: layer, source_feature_id: '1',
      geojson_geometry: {
        type: 'Polygon',
        coordinates: [[[-47, south], [-46, south], [-46, north], [-47, north], [-47, south]]]
      }
    )
  end
end
