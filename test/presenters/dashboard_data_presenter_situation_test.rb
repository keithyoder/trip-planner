# frozen_string_literal: true

require 'test_helper'

class DashboardDataPresenterSituationTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 12, 8, 14, 0)

  def make_log(device:, speed:, at: NOW, extra: {})
    data = { 'device' => device, 'gps_latitude' => -8.0, 'gps_longitude' => -34.9, 'gps_speed' => speed }.merge(extra)
    TelemetryLog.create!(mongo_id: "#{device}-#{at.to_i}-#{rand(1_000_000)}", timestamp: at, data: data)
  end

  def situation_of(log)
    Dashboard::DataPresenter.new(log, locale: :en).as_json[:situation]
  end

  test 'a phone driving with no Pi moving is a taxi' do
    phone = make_log(device: 'keith', speed: 12.0, extra: { 'ios_activity' => 'automotive' })

    assert_equal :taxi, situation_of(phone)
  end

  test 'a phone driving while a Pi log shows the car moving is us driving' do
    make_log(device: 'pi', speed: 15.0, at: NOW + 20.seconds)
    phone = make_log(device: 'keith', speed: 12.0, extra: { 'ios_activity' => 'automotive' })

    assert_equal :driving, situation_of(phone)
  end

  test 'a phone driving while the Pi is parked is still a taxi' do
    make_log(device: 'pi', speed: 0.0, at: NOW + 20.seconds)
    phone = make_log(device: 'keith', speed: 12.0, extra: { 'ios_activity' => 'automotive' })

    assert_equal :taxi, situation_of(phone)
  end

  test 'a phone walking is on foot' do
    phone = make_log(device: 'keith', speed: 1.3, extra: { 'ios_activity' => 'walking' })

    assert_equal :on_foot, situation_of(phone)
  end

  test 'a moving Pi log is driving and a parked one says nothing' do
    assert_equal :driving, situation_of(make_log(device: 'pi', speed: 15.0))
    assert_nil situation_of(make_log(device: 'pi', speed: 0.0, at: NOW + 1.hour))
  end

  test 'the payload carries the situation as a string for the dashboard' do
    phone = make_log(device: 'keith', speed: 12.0, extra: { 'ios_activity' => 'automotive' })

    assert_equal 'taxi', Dashboard::DataPresenter.new(phone, locale: :en).as_json.as_json['situation']
  end
end
