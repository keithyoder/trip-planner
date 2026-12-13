# frozen_string_literal: true

require 'test_helper'

class FuelGaugeTest < ActiveSupport::TestCase
  setup do
    TelemetryLog.delete_all
    Fuel::FillUp.delete_all
    @now = Time.current.change(usec: 0)
  end

  # A drive due south, one log every 10 s at about 20 m/s, burning 16 mL each:
  # 8 L/100km. Each step is 0.0018 degrees of latitude, 200 m.
  def drive(logs:, ending: @now, fuel_ml: 16, speed: 20)
    TelemetryLog.insert_all!(Array.new(logs) do |i|
      at = ending - ((logs - 1 - i) * 10)
      { mongo_id: "#{ending.to_i}-#{i}", timestamp: at, created_at: at, updated_at: at,
        data: { gps_latitude: -8.0 - (i * 0.0018), gps_longitude: -35.0, gps_speed: speed,
                obd_fuel_used_ml: fuel_ml } }
    end)
  end

  def fill(ago:, litres: 40, full: true)
    Fuel::FillUp.create!(filled_at: @now - ago, litres: litres, full_tank: full)
  end

  def reading
    Fuel::Gauge.new(at: @now).reading
  end

  test 'counts down from the last full tank' do
    fill(ago: 2.hours)
    drive(logs: 301)

    assert_in_delta 70 - (301 * 0.016), reading.litres, 0.01
    assert_in_delta 60, reading.km_since_fill, 0.5
    assert_in_delta 8.0, reading.recent_l_per_100km, 0.3
    assert_in_delta reading.litres / 0.08, reading.range_km, 30
    assert reading.live?(@now)
  end

  test 'a partial fill adds to what was left, never past a full tank' do
    fill(ago: 3.hours)
    drive(logs: 601, ending: @now - 1.hour) # burns about 9.6 L
    fill(ago: 30.minutes, litres: 5, full: false)

    assert_in_delta 70 - (601 * 0.016) + 5, reading.litres, 0.01

    fill(ago: 20.minutes, litres: 60, full: false)

    assert_in_delta 70, reading.litres, 0.01
  end

  test 'gives no level until a full tank is logged' do
    fill(ago: 1.hour, full: false)
    drive(logs: 61)

    assert_nil reading.litres
    assert_nil reading.range_km
    assert_in_delta 12, reading.km_since_fill, 0.5
  end

  test 'kilometres without a fuel reading do not look free' do
    drive(logs: 301, ending: @now - 1.hour, fuel_ml: nil) # 60 km, OBD silent
    drive(logs: 101)

    assert_in_delta 8.0, reading.recent_l_per_100km, 0.3
  end

  test 'a bad GPS fix adds no distance' do
    fill(ago: 2.hours)
    drive(logs: 101)
    TelemetryLog.order(:timestamp).offset(50).first.then do |log|
      log.update!(data: log.data.merge('gps_latitude' => 0.0, 'gps_longitude' => 0.0))
    end

    assert_in_delta 19.6, reading.km_since_fill, 0.3
    # The two steps to and from the bad fix lose their metres, not their fuel.
    assert_in_delta 8.3, reading.recent_l_per_100km, 0.3
  end

  test 'a parked car adds no distance, whatever the GPS drifts' do
    drive(logs: 61, speed: 0.2, fuel_ml: 0)

    assert_nil reading.recent_l_per_100km
    assert_not Fuel::Gauge.new(at: @now + 1.hour).reading.live?(@now + 1.hour)
  end
end
