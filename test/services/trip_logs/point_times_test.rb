# frozen_string_literal: true

require 'test_helper'

class TripLogsPointTimesTest < ActiveSupport::TestCase
  START = Time.utc(2026, 12, 8, 1, 53)

  def log(second, lat, lon = -34.9, **data)
    TelemetryLog.create!(mongo_id: "pt-#{second}-#{lat}-#{rand(1_000_000)}", timestamp: START + second,
                         data: { 'gps_latitude' => lat, 'gps_longitude' => lon }.merge(data))
  end

  # A trip whose line is made of the given logs, as the detector would have saved it.
  def trip_of(logs)
    line = logs.map { |l| [l.data['gps_longitude'], l.data['gps_latitude']] }
    TripLog.create!(start_time: logs.first.timestamp, end_time: logs.last.timestamp,
                    geom: TripLog.build_linestring(line), data: {})
  end

  def micros(second)
    ((START + second).to_r * 1_000_000).to_i
  end

  test 'gives each vertex the time of the log it came from' do
    trip = trip_of([log(0, -8.0), log(10, -8.0003), log(20, -8.0006)])

    assert_equal [micros(0), micros(10), micros(20)], TripLogs::PointTimes.for(trip)
  end

  test 'logs that are not on the line, such as stationary ones, are skipped over' do
    kept = [log(0, -8.0), log(30, -8.0003)]
    log(10, -8.0001, -34.8999) # not a vertex of the trip
    log(20, -8.0002, -34.8999)

    assert_equal [micros(0), micros(30)], TripLogs::PointTimes.for(trip_of(kept))
  end

  test 'two vertices at the same place take the two logs there, in order' do
    trip = trip_of([log(0, -8.0), log(10, -8.0), log(20, -8.0003)])

    assert_equal [micros(0), micros(10), micros(20)], TripLogs::PointTimes.for(trip)
  end

  test 'a vertex that matches no log is an error, not a guessed time' do
    trip = trip_of([log(0, -8.0), log(10, -8.0003)])
    TelemetryLog.where(timestamp: START + 10).delete_all

    assert_raises(TripLogs::PointTimes::Error) { TripLogs::PointTimes.for(trip) }
  end

  test 'backfill saves the times on the trip, once' do
    trip = trip_of([log(0, -8.0), log(10, -8.0003)])

    assert TripLogs::PointTimes.backfill!(trip)
    assert_equal [micros(0), micros(10)], trip.reload.point_times
    assert_not TripLogs::PointTimes.backfill!(trip)
  end
end
