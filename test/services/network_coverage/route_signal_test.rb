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

  # The statuses of a run of road, with how many ~111 m pieces each one covers.
  def runs(stretches)
    stretches.map { |stretch| [stretch.status, stretch.coordinates.size - 1] }
  end

  test 'splits the road where the signal changes, without breaks in the line' do
    stretches = NetworkCoverage::RouteSignal.stretches_from(
      samples(*([:signal] * 20), *([:no_signal] * 20), *([:signal] * 20))
    )

    assert_equal %i[signal no_signal signal], statuses(stretches)
    stretches.each_cons(2) { |a, b| assert_equal a.coordinates.last, b.coordinates.first }
    assert_equal 59, runs(stretches).sum(&:last)
  end

  test 'draws a lone hole under 150 m as signal' do
    stretches = NetworkCoverage::RouteSignal.stretches_from(
      samples(*([:signal] * 10), :no_signal, *([:signal] * 10))
    )

    assert_equal [:signal], statuses(stretches)
    assert_equal 21, stretches.first.coordinates.size
  end

  test 'draws a hole over 150 m as no signal' do
    # points ~89 m apart, so two of them missing leave a ~178 m hole
    statuses = ([:signal] * 12) + ([:no_signal] * 2) + ([:signal] * 12)
    road = statuses.each_with_index.map { |status, i| [-46.6, -23.0 - (i * 0.0008), status] }

    stretches = NetworkCoverage::RouteSignal.stretches_from(road)

    assert_equal %i[signal no_signal signal], statuses(stretches)
  end

  test 'draws patchy coverage as no signal, covered bits included' do
    patchy = %i[signal signal no_signal] * 8
    stretches = NetworkCoverage::RouteSignal.stretches_from(
      samples(*([:signal] * 20), *patchy, *([:signal] * 20))
    )

    assert_equal %i[signal no_signal signal], statuses(stretches)
    assert_operator runs(stretches)[1].last, :>=, 18
  end

  test 'starts a long loss of signal about 350 m early' do
    stretches = NetworkCoverage::RouteSignal.stretches_from(
      samples(*([:signal] * 20), *([:no_signal] * 20))
    )

    # 20 covered pieces less the three (~333 m) that are mostly beside the gap
    assert_equal [[:signal, 17], [:no_signal, 22]], runs(stretches)
  end

  test 'leaves road with no data out of the share beside it' do
    stretches = NetworkCoverage::RouteSignal.stretches_from(
      samples(*([:signal] * 10), *([:no_data] * 10))
    )

    assert_equal [[:signal, 10], [:no_data, 9]], runs(stretches)
  end

  test 'has no stretches for fewer than two points' do
    assert_empty NetworkCoverage::RouteSignal.stretches_from(samples(:signal))
    assert_empty NetworkCoverage::RouteSignal.stretches_from([])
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
    # coverage ends at -23.1; under 85% of the surrounding km is covered ~350 m before
    assert_in_delta(-23.097, stretches[1].coordinates.first[1], 0.002)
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
