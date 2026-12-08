# frozen_string_literal: true

require 'test_helper'

# The hover on the trip log map names a vertex of the line; the trip knows when each vertex
# was recorded, so the exact log comes back whatever its position.
class TripLogVertexLookupTest < ActionDispatch::IntegrationTest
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

  def row(body, label)
    body['rows'].find { |r| r['label'] == label }&.fetch('value')
  end

  # A trip whose vertices are known telemetry logs, as the detector now saves them.
  def indexed_trip
    logs = [telemetry('v0', 10, -23.1, 'ios_activity' => 'walking', 'device' => 'keith'),
            telemetry('v1', 11, -23.2, 'ios_activity' => 'automotive', 'device' => 'keith'),
            telemetry('v2', 12, -23.3, 'ios_activity' => 'cycling', 'device' => 'keith')]
    @trip_log.update!(data: { 'point_times' => logs.map { |l| (l.timestamp.to_r * 1_000_000).to_i } })
    logs
  end

  def point_by_index(index)
    with_class_method(TelemetryLog, :timezone_at, ->(_time) { 'America/Recife' }) do
      get point_trip_log_path(@trip_log, index: index, format: :json)
    end
    response.parsed_body
  end

  test 'a vertex index finds the log recorded at that vertex, whatever its position' do
    indexed_trip

    assert_equal 'Cycling', row(point_by_index(2), 'Mode')
    assert_equal 'Walking', row(point_by_index(0), 'Mode')
  end

  test 'an index past the end of the line is a 404' do
    indexed_trip
    get point_trip_log_path(@trip_log, index: 3, format: :json)

    assert_response :not_found
  end

  test 'an index on a trip with no saved times is a 404 rather than a guess' do
    telemetry('a', 10, -23.1)
    get point_trip_log_path(@trip_log, index: 0, format: :json)

    assert_response :not_found
  end

  test 'an index that is not a whole number is a 400' do
    get point_trip_log_path(@trip_log, index: 'two', format: :json)

    assert_response :bad_request
  end

  test 'the day page draws the matched line and says whether vertices can be looked up' do
    indexed_trip
    @trip_log.update!(matched_geom: TripLog.build_linestring([[-46.5999, -23.0], [-46.5999, -24.0]]),
                      matched_at: Time.current)
    with_class_method(TelemetryLog, :timezone_on, ->(_date) { 'America/Recife' }) do
      get trip_logs_path(date: '2026-12-07')
    end

    trip = JSON.parse(css_select('#trip-log-map').first['data-trip-logs']).sole

    assert trip['indexed']
    assert_equal [-23.0, -46.5999], trip['coordinates'].first
  end

  test 'a trip with no saved times is not marked as indexed' do
    with_class_method(TelemetryLog, :timezone_on, ->(_date) { 'America/Recife' }) do
      get trip_logs_path(date: '2026-12-07')
    end

    assert_not JSON.parse(css_select('#trip-log-map').first['data-trip-logs']).sole['indexed']
  end
end
