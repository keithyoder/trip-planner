# frozen_string_literal: true

require 'test_helper'

# A drive at 23:15 in Recife (UTC-3) is 02:15 the next day in UTC, but it belongs to
# the day it happened on where we were.
class TripLogsTimezoneTest < ActionDispatch::IntegrationTest
  include LandingTripHelpers
  include ClassMethodStubbing

  EVENING_RECIFE = Time.utc(2026, 12, 8, 2, 15) # 23:15 on Dec 7 in Recife

  setup do
    sign_in users(:keith)
    cookies[:locale] = 'en'
    @log = add_log(EVENING_RECIFE)
  end

  def logs_on(date)
    get trip_logs_path(date: date, format: :json)
    response.parsed_body['features'].pluck('properties').pluck('id')
  end

  test 'an evening drive is on its local day, not the next UTC day' do
    with_class_method(TelemetryLog, :timezone_on, ->(_date) { 'America/Recife' }) do
      assert_includes logs_on('2026-12-07'), @log.id
      assert_not_includes logs_on('2026-12-08'), @log.id
    end
  end

  test 'in UTC the same drive would land on the next day' do
    with_class_method(TelemetryLog, :timezone_on, ->(_date) { 'UTC' }) do
      assert_includes logs_on('2026-12-08'), @log.id
    end
  end

  test 'the zone follows where we were on that day, so a later zone change does not move it' do
    zone_for = ->(date) { date == Date.new(2026, 12, 7) ? 'America/Recife' : 'America/Lima' }

    with_class_method(TelemetryLog, :timezone_on, zone_for) do
      assert_includes logs_on('2026-12-07'), @log.id
    end
  end

  test 'timezone_at uses the GPS log nearest to the time' do
    at = Time.utc(2026, 11, 1, 15)
    TelemetryLog.create!(mongo_id: 'near', timestamp: at - 5.minutes,
                         data: { 'gps_latitude' => -8.0, 'gps_longitude' => -34.9 })
    TelemetryLog.create!(mongo_id: 'far', timestamp: at + 3.hours,
                         data: { 'gps_latitude' => -12.0, 'gps_longitude' => -77.0 })
    asked = []

    finder = ->(lon, lat) { (asked << [lon, lat]) && 'America/Recife' }
    zone = with_class_method(Boundary, :timezone_at, finder) { TelemetryLog.timezone_at(at) }

    assert_equal 'America/Recife', zone
    assert_equal [[-34.9, -8.0]], asked
  end

  test 'timezone_at falls back to the app zone when there are no logs' do
    assert_equal Rails.application.config.time_zone, TelemetryLog.timezone_at(Time.utc(2020, 1, 1))
  end
end
