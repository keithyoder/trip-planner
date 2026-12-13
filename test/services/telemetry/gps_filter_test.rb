# frozen_string_literal: true

require 'test_helper'

class TelemetryGpsFilterTest < ActiveSupport::TestCase
  def data(**changes)
    { device: 'pi', gps_latitude: -8.1, gps_longitude: -34.9, gps_altitude: 10, gps_speed: 9.0,
      gps_satellites: 9, obd_rpm: nil, obd_battery_voltage: 12.4, obd_coolant_temp: 80 }.merge(changes).stringify_keys
  end

  def filtered(**changes)
    Telemetry::GpsFilter.apply(data(**changes), at: Time.current)
  end

  test 'sets the position aside under a roof, and keeps the rest' do
    result = filtered

    assert_nil result['gps_latitude']
    assert_nil result['gps_speed']
    assert_equal(-8.1, result['gps_rejected']['gps_latitude'])
    assert_equal 80, result['obd_coolant_temp']
    assert_equal 9, result['gps_satellites']
  end

  test 'trusts fewer satellites with the engine running, and a clear sky with it off' do
    assert filtered(obd_rpm: 900)['gps_latitude']
    assert filtered(gps_satellites: 20)['gps_latitude']
  end

  test 'keeps positions while the OBD reader is silent' do
    TelemetryLog.delete_all

    assert filtered(obd_battery_voltage: nil)['gps_latitude']
  end

  test 'knows the engine is off between two battery readings' do
    TelemetryLog.create!(mongo_id: 'heard', timestamp: 1.minute.ago, data: { device: 'pi', obd_battery_voltage: 12.4 })

    assert_nil filtered(obd_battery_voltage: nil)['gps_latitude']
  end

  test 'never trusts an impossible speed or altitude' do
    [{ gps_speed: 220 }, { gps_altitude: -1098 }, { gps_altitude: 9000 }].each do |bad|
      assert_nil filtered(obd_rpm: 900, gps_satellites: 25, **bad)['gps_latitude'], bad.to_s
    end
  end

  test 'leaves phone logs alone' do
    assert filtered(device: 'keith')['gps_latitude']
  end

  test 'is applied to logs as they arrive' do
    document = data.merge('_id' => 'bad-1', 'timestamp' => Time.current.iso8601)
    TelemetrySyncService.new.send(:process_message, { 'collection' => 'logs', 'document' => document })

    log = TelemetryLog.find_by!(mongo_id: 'bad-1')
    assert_nil log.data['gps_latitude']
    assert_equal(-8.1, log.data['gps_rejected']['gps_latitude'])
  end
end
