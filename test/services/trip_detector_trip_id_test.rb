# frozen_string_literal: true

require 'test_helper'

# Saved trip logs belong to the trip that is in progress, if any.
class TripDetectorTripIdTest < ActiveSupport::TestCase
  START = Time.utc(2026, 12, 8, 14, 0)

  def trip_hash
    points = [0, 60].map do |seconds|
      TelemetryLog.new(timestamp: START + seconds,
                       data: { 'gps_latitude' => -8.0 + (seconds * 0.0001), 'gps_longitude' => -34.9 })
    end
    { points: points, start_time: START, end_time: START + 60, max_speed_ms: 12.0, avg_speed_ms: 10.0, trip_id: 1 }
  end

  test 'a saved trip log gets the trip that is in progress' do
    trip = trips(:one)
    trip.update!(status: :in_progress)

    assert_equal trip.id, TripDetector.new.save_trip(trip_hash).trip_id
  end

  test 'a saved trip log has no trip when none is in progress' do
    assert_nil TripDetector.new.save_trip(trip_hash).trip_id
  end
end
