# frozen_string_literal: true

require 'test_helper'

# A phone indoors logs some stationary fixes, goes quiet, and then walks off again. The
# stop is longer than max_stop_duration (300 s) but neither the last stationary fix nor
# the silence alone is, so the walk used to carry on as one trip.
class TripDetectorStopTest < ActiveSupport::TestCase
  START = Time.utc(2026, 12, 8, 21, 0)
  METRES_PER_DEGREE = 111_320.0

  def fix(seconds, metres, speed)
    @n = (@n || 0) + 1
    data = { 'device' => 'keith', 'ios_activity' => 'walking', 'gps_speed' => speed,
             'gps_latitude' => -8.0 + (metres / METRES_PER_DEGREE), 'gps_longitude' => -34.9 }
    TelemetryLog.create!(mongo_id: "stop-#{@n}", timestamp: START + seconds, data: data)
  end

  # Fourteen fixes 5 m and 8 s apart, from `from_seconds` and `from_metres`.
  def walk(from_seconds, from_metres)
    Array.new(14) { |i| fix(from_seconds + (i * 8), from_metres + (i * 5), 0.6) }
  end

  # Walks, stands still logging a fix every 10 s for `still_seconds`, is silent for
  # `silent_seconds`, then walks on.
  def walk_stop_walk(still_seconds:, silent_seconds:)
    first = walk(0, 0)
    still_from = (13 * 8) + 12
    (still_from..(still_from + still_seconds)).step(10) { |t| fix(t, 65, 0.0) }
    resume = still_from + still_seconds + silent_seconds
    second = walk(resume, 70)
    [first, second]
  end

  def trips
    TripDetector.new.detect_trips(use_cache: false)
  end

  test 'a stop longer than the limit splits the walk, even though its logs stop short of the limit' do
    first, second = walk_stop_walk(still_seconds: 150, silent_seconds: 170) # 320 s stopped in all

    found = trips

    assert_equal 2, found.size
    assert_equal first.map(&:id), found.first[:points].map(&:id)
    assert_equal second.map(&:id), found.last[:points].map(&:id)
  end

  test 'a shorter stop does not split the walk' do
    walk_stop_walk(still_seconds: 100, silent_seconds: 100) # 200 s stopped in all

    assert_equal 1, trips.size
  end

  test 'a stop that logged right through still splits where it always did' do
    first, second = walk_stop_walk(still_seconds: 320, silent_seconds: 8)

    assert_equal([first.map(&:id), second.map(&:id)], trips.map { |trip| trip[:points].map(&:id) })
  end
end
