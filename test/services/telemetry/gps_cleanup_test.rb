# frozen_string_literal: true

require 'test_helper'

class TelemetryGpsCleanupTest < ActiveSupport::TestCase
  DATE = Date.new(2026, 12, 13)

  setup do
    TelemetryLog.delete_all
    TripLog.delete_all
    @start = Time.utc(2026, 12, 13, 12)
    # Five minutes driven at 10 m/s, then five minutes of reflections under a roof.
    drive = Array.new(60) { |i| row(i, -8.0 - (i * 0.0009), rpm: 1500, satellites: 22) }
    junk = Array.new(60) { |i| row(60 + i, -8.2 - (i * 0.01), rpm: nil, satellites: 7) }
    TelemetryLog.insert_all!(drive + junk)
    TripDetector.new.detect_and_save_trips(start_date: @start.beginning_of_day, end_date: @start.end_of_day,
                                           use_cache: false)
  end

  def row(index, latitude, rpm:, satellites:)
    at = @start + (index * 5)
    { mongo_id: "c#{index}", timestamp: at, created_at: at, updated_at: at,
      data: { device: 'pi', gps_latitude: latitude, gps_longitude: -35.0, gps_speed: 10,
              gps_satellites: satellites, obd_rpm: rpm, obd_battery_voltage: 12.4 } }
  end

  def cleanup = Telemetry::GpsCleanup.new(DATE, zone: 'America/Recife')

  test 'a dry run changes nothing' do
    before = TripLog.first.distance_km

    assert_equal 60, cleanup.call(dry_run: true).logs
    assert_equal before, TripLog.first.distance_km
    assert_equal 120, TelemetryLog.with_gps.count
  end

  test 'does not save an untouched trip a second time' do
    later = Array.new(60) { |i| row(500 + i, -8.0 - (i * 0.0009), rpm: 1500, satellites: 22) }
    TelemetryLog.insert_all!(later)
    TripDetector.new.detect_and_save_trips(start_date: @start.beginning_of_day, end_date: @start.end_of_day,
                                           use_cache: false)
    untouched = TripLog.order(:start_time).last
    # As the live service sometimes has it: a second off what a rebuild finds.
    untouched.update_columns(start_time: untouched.start_time - 1)

    cleanup.call

    assert_equal 2, TripLog.count
  end

  test 'sets the junk aside and rebuilds the trip without it' do
    assert_operator TripLog.all.sum(&:distance_km), :>, 60

    cleanup.call

    assert_equal 60, TelemetryLog.with_gps.count
    assert_equal 1, TripLog.count
    assert_in_delta 5.9, TripLog.first.distance_km, 0.2
  end
end
