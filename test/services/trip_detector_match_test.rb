# frozen_string_literal: true

require 'test_helper'

# Re-running the detector over a day saves its trips again. A trip's road match is kept
# while its raw line is unchanged, and dropped when the line is different.
class TripDetectorMatchTest < ActiveSupport::TestCase
  START = Time.utc(2026, 12, 8, 1, 53)

  def logs(offset_deg)
    Array.new(5) do |i|
      TelemetryLog.create!(mongo_id: "m-#{offset_deg}-#{i}", timestamp: START + (i * 10),
                           data: { 'gps_latitude' => -8.0 + (i * 0.0003) + offset_deg, 'gps_longitude' => -34.9 })
    end
  end

  def trip_hash(points)
    { trip_id: 1, start_time: START, end_time: START + 40, max_speed_ms: 5.0, avg_speed_ms: 4.0, points: points }
  end

  def matched_trip(detector, points)
    trip = detector.save_trip(trip_hash(points))
    trip.update!(matched_geom: TripLog.build_linestring([[-34.9, -8.0], [-34.9, -8.001]]), matched_at: Time.current)
    trip
  end

  test 'saving the same line again keeps the match' do
    detector = TripDetector.new
    points = logs(0)
    trip = matched_trip(detector, points)

    detector.save_trip(trip_hash(points))

    assert_not_nil trip.reload.matched_at
    assert_not_nil trip.matched_geom
  end

  test 'saving a different line drops the match' do
    detector = TripDetector.new
    trip = matched_trip(detector, logs(0))

    detector.save_trip(trip_hash(logs(0.001)))

    assert_nil trip.reload.matched_at
    assert_nil trip.matched_geom
  end

  test 'a trip saved for the first time has no match' do
    trip = TripDetector.new.save_trip(trip_hash(logs(0)))

    assert_nil trip.matched_at
  end

  test 'the times of the line\'s vertices are saved with it, in order' do
    points = logs(0)
    trip = TripDetector.new.save_trip(trip_hash(points))

    expected = points.map { |log| (log.timestamp.to_r * 1_000_000).to_i }
    assert_equal expected, trip.point_times
    assert_equal points.size, trip.coordinates.size
  end

  test 'a log with no position is not a vertex, so it has no time either' do
    points = logs(0)
    points[2].update!(data: { 'ios_activity' => 'walking' })

    trip = TripDetector.new.save_trip(trip_hash(points))

    assert_equal 4, trip.coordinates.size
    assert_equal 4, trip.point_times.size
  end
end
