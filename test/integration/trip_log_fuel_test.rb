# frozen_string_literal: true

require 'test_helper'

# A day's fuel is everything burned that day, not only what was burned driving.
class TripLogFuelTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:keith)
    cookies[:locale] = 'pt'
  end

  def burn(millilitres, at:)
    TelemetryLog.create!(mongo_id: SecureRandom.hex(8), timestamp: at, data: { 'obd_fuel_used_ml' => millilitres })
  end

  test 'counts idling on a day without any drive, in the local day only' do
    zone = Time.find_zone!(Rails.application.config.time_zone)
    burn(1500, at: zone.local(2027, 3, 10, 9))
    burn(500, at: zone.local(2027, 3, 10, 23, 30))
    burn(9000, at: zone.local(2027, 3, 11, 0, 30))

    get trip_logs_path(date: '2027-03-10')

    assert_response :success
    assert_select 'h4', '2.0 L'
  end

  test 'a day with no readings used nothing' do
    total = TelemetryLog.total_fuel_used(Date.new(2027, 3, 10).all_day)

    assert_equal 0, total.to_f
  end
end
