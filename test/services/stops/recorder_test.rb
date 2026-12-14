# frozen_string_literal: true

require 'test_helper'

class StopsRecorderTest < ActiveSupport::TestCase
  HOME = [-34.90, -8.05].freeze
  SHOP = [-34.91, -8.06].freeze

  def at(clock, day = 13) = Time.utc(2026, 12, day, *clock.split(':').map(&:to_i))

  def log(time, data)
    TelemetryLog.create!(mongo_id: SecureRandom.hex(12), timestamp: time, data: data)
  end

  # A trip with the Pi moving during it is a car drive; a phone walking is not.
  def trip(from, to, ends_at, walking: false, starts_at: [-34.95, -8.0])
    data = { 'gps_latitude' => ends_at[1], 'gps_longitude' => ends_at[0], 'gps_speed' => walking ? 1.2 : 10 }
    data.merge!('device' => 'iphone', 'ios_activity' => 'walking') if walking
    log(from + 1.minute, data)
    TripLog.create!(start_time: from, end_time: to, data: {},
                    geom: TripLog.build_linestring([starts_at, ends_at]))
  end

  def record(*trips) = Stops::Recorder.new.record(trips)

  def walk(from, to, starts_at, ends_at) = trip(from, to, ends_at, walking: true, starts_at: starts_at)

  def parking = Stop.where(on_foot: false).order(:start_time)
  def visits = Stop.where(on_foot: true).order(:start_time)

  test 'a saved drive opens a stop where it ended' do
    record trip(at('09:00'), at('09:13'), SHOP)

    stop = Stop.sole
    assert_equal at('09:13'), stop.start_time
    assert_nil stop.end_time
    assert_in_delta(-8.06, stop.location[:lat])
  end

  test 'the next drive closes it and opens another, however often they are saved' do
    drives = [trip(at('09:00'), at('09:13'), SHOP), trip(at('09:48'), at('10:00'), HOME)]
    2.times { record(*drives) }

    first, second = Stop.order(:start_time).to_a
    assert_equal [at('09:13'), at('09:48')], [first.start_time, first.end_time]
    assert_equal [at('10:00'), nil], [second.start_time, second.end_time]
  end

  test 'a night is a stop too' do
    record trip(at('18:00'), at('18:30'), HOME)
    record trip(at('08:00', 14), at('08:20', 14), SHOP)

    assert_equal at('08:00', 14), Stop.order(:start_time).first.end_time
  end

  test 'a walk leaves the car where it was, now known to be parked' do
    record trip(at('09:00'), at('09:13'), SHOP)
    record walk(at('09:20'), at('09:40'), SHOP, HOME)

    stop = parking.sole
    assert_equal [at('09:13'), nil, 'parking'], [stop.start_time, stop.end_time, stop.stop_type]
  end

  test 'where a walk ends is visited, inside the time the car is parked' do
    record trip(at('09:00'), at('09:13'), SHOP)
    record walk(at('09:15'), at('09:20'), SHOP, HOME)
    assert_equal [at('09:20'), nil], [visits.sole.start_time, visits.sole.end_time]

    record walk(at('10:05'), at('10:10'), HOME, SHOP)
    record trip(at('10:20'), at('10:40'), HOME, starts_at: SHOP)

    assert_equal [at('09:20'), at('10:05')], [visits.sole.start_time, visits.sole.end_time]
    assert_equal [at('09:13'), at('10:20')], [parking.first.start_time, parking.first.end_time]
  end

  test 'quiet time is not a visit if the next walk starts somewhere else' do
    record walk(at('09:00'), at('09:10'), SHOP, HOME)
    assert_equal 1, visits.count

    record walk(at('10:00'), at('10:10'), [-34.93, -8.07], SHOP)

    assert_equal [at('10:10')], visits.pluck(:start_time)
  end

  test 'a pause under five minutes is not a visit' do
    record walk(at('09:00'), at('09:10'), SHOP, HOME)
    record walk(at('09:13'), at('09:20'), HOME, SHOP)

    assert_equal [at('09:20')], visits.pluck(:start_time)
  end

  test 'walking back to the car is not a visit' do
    record trip(at('09:00'), at('09:13'), SHOP)
    record walk(at('09:20'), at('09:40'), HOME, SHOP)

    assert_empty visits
  end

  test 'setting off on foot ends a visit and leaves the car parked' do
    record trip(at('09:00'), at('09:13'), SHOP)
    record walk(at('09:15'), at('09:20'), SHOP, HOME)
    walking = TelemetryLog.new(timestamp: at('10:05'), data: { 'device' => 'iphone', 'gps_speed' => 1.2 })
    Stops::Recorder.new.moved_on(start_time: at('10:05'), points: [walking])

    assert_equal at('10:05'), visits.sole.end_time
    assert_nil parking.sole.end_time
  end

  test 'a short break between two drives is not a stop' do
    record trip(at('09:00'), at('09:13'), SHOP)
    record trip(at('09:15'), at('09:30'), HOME)

    assert_equal [at('09:30')], Stop.pluck(:start_time)
  end

  test 'a drive that now ends later moves its stop, keeping what was filled in' do
    drive = trip(at('09:00'), at('09:13'), SHOP)
    record drive
    Stop.sole.update!(name: 'Posto Shell')
    drive.update!(end_time: at('09:16'))
    record drive

    assert_equal ['Posto Shell', at('09:16')], [Stop.sole.name, Stop.sole.start_time]
  end

  test 'driving off closes the open stop before the drive is saved' do
    drive = trip(at('09:00'), at('09:13'), SHOP)
    record drive
    moving = TelemetryLog.new(timestamp: at('09:48'), data: { 'gps_speed' => 10 })
    Stops::Recorder.new.moved_on(start_time: at('09:48'), points: [moving])
    record drive

    assert_equal at('09:48'), Stop.sole.end_time
  end
end
