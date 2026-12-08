# frozen_string_literal: true

require 'test_helper'

# Walking to a taxi and driving off has no stop in between, so it used to be one trip.
# It should become two: one on foot, one by vehicle.
class TripDetectorModeSwitchTest < ActiveSupport::TestCase
  START = Time.utc(2026, 12, 8, 1, 3)
  METRES_PER_DEGREE = 111_320.0
  WALK = { step_m: 5, speed: 0.6, activity: 'walking' }.freeze
  RIDE = { step_m: 60, speed: 7.5, activity: 'automotive' }.freeze

  # Fixes every 8 seconds heading north, continuing from wherever the last call ended.
  def drive(count, step_m:, speed:, activity:, device: 'keith')
    @n ||= 0
    @metres ||= 0.0
    count.times do
      @metres += step_m
      data = { 'device' => device, 'gps_latitude' => -8.0 + (@metres / METRES_PER_DEGREE),
               'gps_longitude' => -34.9, 'gps_speed' => speed }
      data['ios_activity'] = activity if activity
      TelemetryLog.create!(mongo_id: "ms-#{@n}-#{rand(1_000_000)}", timestamp: START + (@n * 8), data: data)
      @n += 1
    end
  end

  def trips
    TripDetector.new.detect_trips(use_cache: false)
  end

  def activities(trip)
    trip[:points].map { |log| log.data['ios_activity'] }.uniq
  end

  test 'walking straight into a taxi is two trips' do
    drive(14, **WALK)
    drive(10, **RIDE)

    walk, ride = trips

    assert_equal ['walking'], activities(walk)
    assert_equal ['automotive'], activities(ride)
    assert_operator ride[:start_time], :>, walk[:end_time]
  end

  test 'a brief automotive blip while walking does not split the trip' do
    drive(8, **WALK)
    drive(2, **RIDE)
    drive(8, **WALK)

    assert_equal 1, trips.size
    assert_equal 18, trips.sole[:points].size
  end

  test 'fixes the phone labels unknown or stationary never split a trip' do
    drive(8, **RIDE)
    drive(5, **RIDE, activity: 'unknown')
    drive(8, **RIDE)

    assert_equal 21, trips.sole[:points].size
  end

  test 'a car trip recorded by the Pi stays one trip' do
    drive(20, **RIDE, activity: nil, device: 'pi')

    assert_equal 1, trips.size
  end

  test 'fixes held back during a blip still count towards the trip' do
    drive(8, **WALK)
    drive(2, **RIDE)
    drive(8, **WALK)

    assert_in_delta (16 * 5) + (2 * 60), trips.sole[:total_distance_meters], 10
  end

  test 'a new trip starts at the first fix of the new kind of movement' do
    drive(14, **WALK)
    first_ride = TelemetryLog.order(:timestamp).last.timestamp + 8
    drive(10, **RIDE)

    assert_equal first_ride, trips.last[:start_time]
  end
end
