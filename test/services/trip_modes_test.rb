# frozen_string_literal: true

require 'test_helper'

# Driving, being ferried and travelling some other way, and what counts as driven.
class TripModesTest < ActiveSupport::TestCase
  START = Time.utc(2026, 12, 14, 9, 0)
  METRES_PER_DEGREE = 111_320.0
  RUNNING = { 'obd_rpm' => 2000, 'obd_battery_voltage' => 12.6 }.freeze
  OFF = { 'obd_battery_voltage' => 11.5 }.freeze

  # Northwards at 10 m/s from `from` to `to`, a log every 5 seconds.
  def move(from, to, obd)
    (from...to).step(5).map do |t|
      data = { 'gps_latitude' => -8.0 + (t * 10.0 / METRES_PER_DEGREE), 'gps_longitude' => -34.9,
               'gps_speed' => 10 }.merge(obd)
      TelemetryLog.create!(mongo_id: SecureRandom.hex(12), timestamp: START + t, data: data)
    end
  end

  def saved_trips
    detector = TripDetector.new
    detector.save_trips(detector.detect_trips(use_cache: false))
  end

  test 'moving with the engine off for long enough is a ferry, apart from the drives' do
    move(0, 300, RUNNING)
    move(300, 900, OFF)
    move(900, 1200, RUNNING)

    trips = saved_trips

    assert_equal %w[driving ferry driving], trips.map(&:detected_mode)
    assert_equal START + 300, trips[1].start_time
  end

  test 'a short spell without revs does not cut a drive in two' do
    move(0, 300, RUNNING)
    move(300, 400, OFF)
    move(400, 700, RUNNING)

    assert_equal %w[driving], saved_trips.map(&:detected_mode)
  end

  test 'rolling before the engine starts is part of the drive' do
    move(0, 40, OFF)
    move(40, 400, RUNNING)

    trip = saved_trips.sole

    assert_equal [START, 'driving'], [trip.start_time, trip.detected_mode]
  end

  test 'only our own driving counts, and what someone said it was wins' do
    move(0, 300, RUNNING)
    trip = saved_trips.sole
    assert_equal [1, 1], [TripLog.driven.count, TripLog.by_car.count]

    trip.update!(chosen_mode: 'train')
    saved_trips

    assert_equal 'train', trip.reload.travel_mode
    assert_equal [0, 0], [TripLog.driven.count, TripLog.on_roads.count]
    assert_equal 0, TripLog.summary_for([trip])[:total_distance].to_units(:meters).value
  end

  test 'a ferry is not driven, but it is where the car went' do
    move(0, 600, OFF)
    saved_trips

    assert_equal [0, 1], [TripLog.driven.count, TripLog.by_car.count]
  end

  test 'the stops either side of a ferry are labelled for it' do
    move(0, 300, RUNNING)
    # Twenty minutes on the quay, the crossing, then twenty more before driving on.
    move(1500, 2100, OFF)
    move(3300, 3600, RUNNING)
    saved_trips

    assert_equal %w[ferry_boarding ferry_disembarkment routing], Stop.order(:start_time).map(&:stop_type)
  end
end
