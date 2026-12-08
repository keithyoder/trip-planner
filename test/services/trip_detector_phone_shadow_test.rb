# frozen_string_literal: true

require 'test_helper'

# Phone tracking left on while the Pi drives must not count twice. Rows are made
# with direct inserts so no callbacks run.
class TripDetectorPhoneShadowTest < ActiveSupport::TestCase
  START = Time.utc(2026, 12, 8, 14, 0)
  METRES_PER_DEGREE = 111_320.0

  # One log per `every` seconds heading north at `mps`, for `seconds`.
  def track(device:, mps:, seconds:, every:, extra: {}, lat_offset: 0.0)
    (0..seconds).step(every).map do |t|
      data = { 'device' => device, 'gps_latitude' => -8.0 + (mps * t / METRES_PER_DEGREE) + lat_offset,
               'gps_longitude' => -34.9, 'gps_speed' => mps }.merge(extra)
      TelemetryLog.create!(mongo_id: "#{device}-#{START.to_i + t}-#{rand(1_000_000)}", timestamp: START + t, data: data)
    end
  end

  def trips
    TripDetector.new.detect_trips(use_cache: false)
  end

  test 'phone logs are ignored while the Pi reports the car moving' do
    pi = track(device: 'pi', mps: 15.0, seconds: 120, every: 1)
    # Offset and faster, so including it would visibly change the trip.
    track(device: 'keith', mps: 30.0, seconds: 120, every: 10, lat_offset: 0.0003,
          extra: { 'ios_activity' => 'automotive' })

    trip = trips.sole

    assert_equal pi.map(&:id), trip[:points].map(&:id)
    assert_in_delta 15.0, trip[:max_speed_ms]
  end

  test 'a phone walking away from a parked car with the Pi still on is the trip' do
    track(device: 'pi', mps: 0.0, seconds: 120, every: 1)
    phone = track(device: 'keith', mps: 1.4, seconds: 120, every: 5, extra: { 'ios_activity' => 'walking' })

    trip = trips.sole

    assert_equal phone.map(&:id), trip[:points].map(&:id)
  end

  test 'phone logs alone still make a trip' do
    phone = track(device: 'keith', mps: 12.0, seconds: 120, every: 5, extra: { 'ios_activity' => 'automotive' })

    assert_equal phone.map(&:id), trips.sole[:points].map(&:id)
  end

  test 'phone logs outside the Pi movement window are kept' do
    track(device: 'pi', mps: 15.0, seconds: 120, every: 1)
    later = track(device: 'keith', mps: 12.0, seconds: 120, every: 5, extra: { 'ios_activity' => 'automotive' })
                .each { |log| log.update!(timestamp: log.timestamp + 2.hours) }

    phone_trip = trips.find { |t| t[:points].first.from_phone? }

    assert_equal later.map(&:id), phone_trip[:points].map(&:id)
  end
end
