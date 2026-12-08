# frozen_string_literal: true

require 'test_helper'

# Hovering a trip on the map asks what was recorded at that spot. The trip log keeps only
# its line, so the answer is the telemetry log nearest to the spot within the trip's hours.
class TripLogPointTest < ActionDispatch::IntegrationTest
  include LandingTripHelpers
  include ClassMethodStubbing

  START = Time.utc(2026, 12, 8, 1, 0)

  setup do
    sign_in users(:keith)
    cookies[:locale] = 'en'
    @trip_log = add_log(START)
  end

  def telemetry(id, minutes, lat, data = {})
    TelemetryLog.create!(mongo_id: id, timestamp: START + minutes.minutes,
                         data: { 'gps_latitude' => lat, 'gps_longitude' => -46.6, 'gps_speed' => 2.5 }.merge(data))
  end

  def point_at(lat, lon = -46.6)
    with_class_method(TelemetryLog, :timezone_at, ->(_time) { 'America/Recife' }) do
      get point_trip_log_path(@trip_log, lat: lat, lon: lon, format: :json)
    end
    response.parsed_body
  end

  def row(body, label)
    body['rows'].find { |r| r['label'] == label }&.fetch('value')
  end

  test 'returns the nearest log, with the time in the local zone' do
    telemetry('a', 10, -23.1, 'ios_activity' => 'walking', 'device' => 'keith')
    telemetry('b', 20, -23.9)

    body = point_at(-23.11)

    assert_equal(-23.1, body['lat'])
    assert_equal '2026-12-07 22:10:00 -03', body['time']
    assert_equal 'Walking', row(body, 'Mode')
  end

  test 'speed is converted to the locale unit' do
    telemetry('a', 10, -23.1)

    assert_equal '5.6 mph', row(point_at(-23.1), 'Speed')
  end

  test 'a log from the Pi, with no phone activity, is driving' do
    telemetry('pi', 10, -23.1, 'device' => 'pi')

    assert_equal 'Driving', row(point_at(-23.1), 'Mode')
  end

  test 'a phone that says automotive is a taxi when the car is not moving' do
    telemetry('phone', 10, -23.1, 'device' => 'keith', 'ios_activity' => 'automotive')

    assert_equal 'Taxi', row(point_at(-23.1), 'Mode')
  end

  test 'a phone that says automotive is our car when the Pi is moving at the same time' do
    telemetry('phone', 10, -23.1, 'device' => 'keith', 'ios_activity' => 'automotive')
    telemetry('pi', 10.5, -23.1001, 'device' => 'pi', 'gps_speed' => 12.0)

    assert_equal 'Driving', row(point_at(-23.1), 'Mode')
  end

  test 'readings with no named row are listed as they came, and nulls are left out' do
    telemetry('a', 10, -23.1, 'device' => 'pi', 'obd_engine_rpm' => 2150.456, 'ltr390_lux' => nil)

    body = point_at(-23.1)

    assert_equal 2150.46, row(body, 'Obd engine rpm')
    assert_nil row(body, 'Ltr390 lux')
  end

  test 'logs outside the trip hours are not considered' do
    telemetry('inside', 30, -23.5)
    TelemetryLog.create!(mongo_id: 'later', timestamp: START + 3.hours,
                         data: { 'gps_latitude' => -23.1, 'gps_longitude' => -46.6 })

    assert_equal(-23.5, point_at(-23.1)['lat'])
  end

  test 'a trip with no telemetry in its hours is a 404' do
    get point_trip_log_path(@trip_log, lat: -23.1, lon: -46.6, format: :json)

    assert_response :not_found
  end

  test 'a coordinate that is not a number is a 400' do
    get point_trip_log_path(@trip_log, lat: 'north', lon: -46.6, format: :json)

    assert_response :bad_request
  end

  test 'a signed-out visitor is sent to log in' do
    sign_out users(:keith)
    get point_trip_log_path(@trip_log, lat: -23.1, lon: -46.6, format: :json)

    assert_response :unauthorized
  end

  test 'the day page carries each trip\'s summary for the click popup' do
    with_class_method(TelemetryLog, :timezone_on, ->(_date) { 'America/Recife' }) do
      get trip_logs_path(date: '2026-12-07')
    end

    trips = JSON.parse(css_select('#trip-log-map').first['data-trip-logs'])
    summary = trips.sole['summary']

    assert_equal 'Trip', summary['title']
    assert_equal '22:00:00', summary['rows'].find { |r| r['label'] == 'Start' }['value']
  end
end
