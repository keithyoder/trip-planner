# frozen_string_literal: true

require 'test_helper'

class TripSummaryPresenterTest < ActiveSupport::TestCase
  include LandingTripHelpers

  START = Time.utc(2026, 12, 8, 1, 53, 21) # 22:53:21 in Recife

  setup do
    @trip_log = add_log(START)
    @trip_log.update!(end_time: START + 19.minutes + 34.seconds, avg_speed: 0.5, max_speed: 1.2)
  end

  def activity_logs(activity, count, device: 'keith')
    count.times do |i|
      TelemetryLog.create!(mongo_id: "#{activity}-#{device}-#{i}", timestamp: START + (i * 10).seconds,
                           data: { 'device' => device, 'ios_activity' => activity,
                                   'gps_latitude' => -23.0, 'gps_longitude' => -46.6 }.compact)
    end
  end

  def summary(locale: :en)
    TripLogs::TripSummaryPresenter.new(@trip_log, zone: 'America/Recife', locale: locale).as_json
  end

  def value(summary, label)
    summary[:rows].find { |r| r[:label] == label }&.fetch(:value)
  end

  test 'times are in the zone of the day, not UTC' do
    result = summary

    assert_equal '22:53:21', value(result, 'Start')
    assert_equal '23:12:55', value(result, 'End')
  end

  test 'duration shows seconds for a short trip and hours for a long one' do
    assert_equal '19m 34s', value(summary, 'Duration')

    @trip_log.update!(end_time: START + 2.hours + 5.minutes)

    assert_equal '2h 5m', value(summary, 'Duration')
  end

  test 'average speed is the distance shown divided by the duration shown' do
    @trip_log.update!(end_time: START + 1.hour, avg_speed: 99) # the stored figure is ignored
    metres = @trip_log.distance.to_units(:meters).value

    assert_equal "#{(metres / 3600 * 2.23694).round(1)} mph", value(summary, 'Average speed')
  end

  test 'a trip with no duration has no average speed' do
    @trip_log.update_columns(end_time: @trip_log.start_time)

    assert_nil value(summary, 'Average speed')
  end

  test 'max speed is in the locale unit' do
    assert_equal '2.7 mph', value(summary, 'Max speed')
    assert_equal '4.3 km/h', value(summary(locale: :pt), 'Velocidade máxima')
  end

  test 'the title is the activity the phone reported most during the trip' do
    activity_logs('walking', 5)
    activity_logs('automotive', 2, device: 'other')

    assert_equal 'Walking', summary[:title]
  end

  test 'unknown and stationary never name the mode' do
    activity_logs('unknown', 5)
    activity_logs('cycling', 1, device: 'other')

    assert_equal 'Cycling', summary[:title]
  end

  test 'a trip only the Pi recorded is driving' do
    TelemetryLog.create!(mongo_id: 'pi-1', timestamp: START + 1.minute,
                         data: { 'device' => 'pi', 'gps_latitude' => -23.0, 'gps_longitude' => -46.6 })

    assert_equal 'Driving', summary[:title]
  end

  test 'a phone that says automotive is a taxi when the car was not moving' do
    activity_logs('automotive', 5)

    assert_equal 'Taxi', summary[:title]
  end

  test 'a phone that says automotive is our car when the Pi was moving during the trip' do
    activity_logs('automotive', 5)
    TelemetryLog.create!(mongo_id: 'pi-moving', timestamp: START + 20.seconds,
                         data: { 'device' => 'pi', 'gps_speed' => 12.0,
                                 'gps_latitude' => -23.0, 'gps_longitude' => -46.6 })

    assert_equal 'Driving', summary[:title]
  end

  test 'with no telemetry at all it is just a trip' do
    assert_equal 'Trip', summary[:title]
  end

  test 'logs outside the trip hours do not count' do
    TelemetryLog.create!(mongo_id: 'later', timestamp: START + 3.hours,
                         data: { 'device' => 'keith', 'ios_activity' => 'running',
                                 'gps_latitude' => -23.0, 'gps_longitude' => -46.6 })

    assert_equal 'Trip', summary[:title]
  end
end
