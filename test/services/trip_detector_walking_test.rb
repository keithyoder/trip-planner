# frozen_string_literal: true

require 'test_helper'

# The phone reports a fix about every 5 m while walking, at 0.2 to 0.9 m/s. The
# car-tuned limits (1 m/s, 10 m between fixes) used to discard all of it.
class TripDetectorWalkingTest < ActiveSupport::TestCase
  START = Time.utc(2026, 12, 8, 1, 3)
  METRES_PER_DEGREE = 111_320.0

  # `count` fixes `step_m` metres apart heading north, one every 8 seconds.
  def walk(count:, step_m:, speed:, device: 'keith', activity: 'walking')
    (0...count).map do |i|
      data = { 'device' => device, 'gps_latitude' => -8.0 + (i * step_m / METRES_PER_DEGREE),
               'gps_longitude' => -34.9, 'gps_speed' => speed }
      data['ios_activity'] = activity if activity
      TelemetryLog.create!(mongo_id: "#{device}-#{i}-#{rand(1_000_000)}", timestamp: START + (i * 8), data: data)
    end
  end

  def trips
    TripDetector.new.detect_trips(use_cache: false)
  end

  test 'slow walking with 5 m fixes is a trip' do
    logs = walk(count: 14, step_m: 5, speed: 0.6)

    assert_equal logs.map(&:id), trips.sole[:points].map(&:id)
  end

  test 'a near-zero speed is not walking, even with 5 m fixes' do
    walk(count: 14, step_m: 5, speed: 0.1)

    assert_empty trips
  end

  test 'fixes under 3 m apart are GPS drift, not walking' do
    walk(count: 14, step_m: 1, speed: 0.6)

    assert_empty trips
  end

  test 'the same slow points are still ignored for a car' do
    walk(count: 14, step_m: 5, speed: 0.6, activity: 'automotive')

    assert_empty trips
  end

  test 'the same slow points are still ignored for the Pi' do
    walk(count: 14, step_m: 5, speed: 0.6, device: 'pi', activity: nil)

    assert_empty trips
  end

  test 'a caller asking for an even lower minimum speed still gets it' do
    walk(count: 14, step_m: 5, speed: 0.2)

    assert_empty trips
    assert_equal 1, TripDetector.new.detect_trips(use_cache: false, min_speed: 0.1).size
  end
end
