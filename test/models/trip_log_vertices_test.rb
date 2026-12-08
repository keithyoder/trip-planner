# frozen_string_literal: true

require 'test_helper'

class TripLogVerticesTest < ActiveSupport::TestCase
  START = Time.utc(2026, 12, 8, 1, 53)
  RAW = [[-34.9, -8.0], [-34.9, -8.001], [-34.9, -8.002]].freeze
  MATCHED = [[-34.90005, -8.0], [-34.90005, -8.001], [-34.90005, -8.002]].freeze

  def floats(coordinates)
    coordinates.map { |pair| pair.map(&:to_f) }
  end

  setup do
    times = [1_800_000_000_000_001, 1_800_000_010_000_002, 1_800_000_020_500_000]
    @trip = TripLog.create!(start_time: START, end_time: START + 60, geom: TripLog.build_linestring(RAW),
                            data: { 'point_times' => times })
  end

  test 'time_at reads a vertex time with its microseconds' do
    assert_equal Time.utc(2027, 1, 15, 8, 0, 0, 1), @trip.time_at(0)
    assert_equal Time.utc(2027, 1, 15, 8, 0, 20, 500_000), @trip.time_at(2)
  end

  test 'time_at is nil beyond the line, and for a trip with no times' do
    assert_nil @trip.time_at(3)
    @trip.update!(data: {})

    assert_nil @trip.time_at(0)
  end

  test 'the map draws the raw line until the trip is matched, then the matched one' do
    assert_equal RAW, floats(@trip.display_coordinates)

    @trip.update!(matched_geom: TripLog.build_linestring(MATCHED), matched_at: Time.current)

    assert_equal MATCHED, floats(@trip.display_coordinates)
  end

  test 'the matched line has the same number of vertices as the raw one' do
    @trip.update!(matched_geom: TripLog.build_linestring(MATCHED), matched_at: Time.current)

    assert_equal @trip.coordinates.size, @trip.matched_coordinates.size
  end
end
