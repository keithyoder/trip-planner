# frozen_string_literal: true

require 'test_helper'

# Whether a stopped car has its engine running, for the live view's status badge.
class DashboardEngineStateTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 12, 13, 12, 0)

  def make_log(at:, rpm: nil, device: 'pi')
    TelemetryLog.create!(mongo_id: "#{device}-#{at.to_i}-#{rand(1_000_000)}", timestamp: at,
                         data: { 'device' => device, 'obd_rpm' => rpm }.compact)
  end

  def engine_on?(log)
    Dashboard::DataPresenter.new(log, locale: :en).as_json[:engine_on]
  end

  test 'on with a recent RPM reading, even when the latest log is a phone' do
    make_log(at: NOW - 30.seconds, rpm: 950)

    assert engine_on?(make_log(at: NOW, device: 'keith'))
  end

  test 'off once the readings stop, and at zero RPM' do
    make_log(at: NOW - 2.minutes, rpm: 950)

    assert_not engine_on?(make_log(at: NOW))
    assert_not engine_on?(make_log(at: NOW + 1.minute, rpm: 0))
  end
end
