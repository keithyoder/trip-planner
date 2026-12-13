# frozen_string_literal: true

require 'test_helper'

# A day without drives still shows where the car was.
class TripLogParkedCarTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:keith)
    cookies[:locale] = 'en'
  end

  def fix(at, lat, device: 'pi')
    TelemetryLog.create!(mongo_id: SecureRandom.hex(8), timestamp: at,
                         data: { 'gps_latitude' => lat, 'gps_longitude' => -36.7, 'device' => device })
  end

  def parked_car(date)
    get trip_logs_path(date: date)
    json = css_select('#trip-log-map').first['data-parked-car']
    json && JSON.parse(json)
  end

  test "shows the car's last fix before the end of the day, not a phone's or a later one" do
    zone = Time.find_zone!(Rails.application.config.time_zone)
    fix(zone.local(2027, 3, 8, 18), -8.1)
    fix(zone.local(2027, 3, 8, 19), -8.2, device: 'keith')
    fix(zone.local(2027, 3, 11, 9), -8.3)

    car = parked_car('2027-03-10')

    assert_equal(-8.1, car['lat'])
    assert_match(/last known location/, car['label'])
  end

  test 'has no car before the first fix' do
    assert_nil parked_car('2020-01-01')
  end
end
