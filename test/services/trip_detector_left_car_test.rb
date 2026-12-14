# frozen_string_literal: true

require 'test_helper'

# Parking, turning off and walking away, with the Pi still reporting from the car.
class TripDetectorLeftCarTest < ActiveSupport::TestCase
  START = Time.utc(2026, 12, 14, 9, 55)
  METRES_PER_DEGREE = 111_320.0
  PARKED_AT = 120 * 10.0 / METRES_PER_DEGREE

  def log(seconds, north, speed, extra)
    data = { 'gps_latitude' => -8.0 + north, 'gps_longitude' => -34.9, 'gps_speed' => speed }.merge(extra)
    TelemetryLog.create!(mongo_id: SecureRandom.hex(12), timestamp: START + seconds, data: data)
  end

  # Two minutes of driving, then the engine goes off and the Pi reports on.
  def drive_and_park(until_second)
    (0..120).step(2) { |t| log(t, t * 10.0 / METRES_PER_DEGREE, 10, 'obd_rpm' => 2000) }
    (125..until_second).step(5) { |t| log(t, PARKED_AT, 0, 'obd_battery_voltage' => 11.5) }
  end

  def walk(from, to)
    (from..to).step(5).map do |t|
      log(t, PARKED_AT + ((t - from) * 1.4 / METRES_PER_DEGREE), 1.4, 'device' => 'keith', 'ios_activity' => 'walking')
    end
  end

  test 'walking away ends the drive at once' do
    drive_and_park(150)
    walk(150, 155)

    detector = TripDetector.new
    detector.detect_trips(use_cache: true)

    assert_equal [START + 120], detector.all_trips.pluck(:end_time)
  end

  test 'sitting in the parked car does not end it early' do
    drive_and_park(150)

    detector = TripDetector.new
    detector.detect_trips(use_cache: true)

    assert_empty detector.all_trips
  end

  test 'a walk is made of the phone alone, even starting seconds after parking' do
    drive_and_park(400)
    phone = walk(140, 400)

    drive, walking = TripDetector.new.detect_trips(use_cache: false)

    assert_equal START + 120, drive[:end_time]
    assert_equal phone.map(&:id), walking[:points].map(&:id)
    assert_in_delta 1.4 * 260, walking[:total_distance_meters], 10
  end

  test 'the live view shows the car apart while we are away, until it starts' do
    drive_and_park(400)
    walk(140, 400)
    parked = log(405, PARKED_AT, 0, 'obd_battery_voltage' => 11.5)
    data = Dashboard::DataPresenter.new(parked).as_json

    assert data[:car_only]
    assert_nil data[:gps]
    assert_in_delta(-8.0 + PARKED_AT, data[:car][:lat])

    started = Dashboard::DataPresenter.new(log(600, PARKED_AT, 0, 'obd_rpm' => 900)).as_json

    assert_equal [false, nil, :driving], started.values_at(:car_only, :car, :situation)
    assert started[:gps]
  end
end
