# frozen_string_literal: true

require 'test_helper'

# A raw phone track zigzags around the street that was walked, so once a trip has been
# matched to the road network its length is measured along the matched line.
class TripLogDistanceTest < ActiveSupport::TestCase
  START = Time.utc(2026, 12, 8, 1, 53)
  # 221 m going north, but wandering 30 m to either side on the way (251 m along the track).
  ZIGZAG = [[-34.9, -8.0], [-34.89973, -8.0005], [-34.9, -8.001], [-34.89973, -8.0015], [-34.9, -8.002]].freeze
  STRAIGHT = [[-34.9, -8.0], [-34.9, -8.002]].freeze

  setup do
    @trip = TripLog.create!(start_time: START, end_time: START + 1.hour,
                            geom: TripLog.build_linestring(ZIGZAG), data: {})
  end

  test 'an unmatched trip is measured along its raw line' do
    assert_in_delta 251, @trip.distance.to_units(:meters).value, 1
  end

  test 'a matched trip is measured along the matched line' do
    @trip.update!(matched_geom: TripLog.build_linestring(STRAIGHT), matched_at: Time.current)

    assert_in_delta 221.2, @trip.distance.to_units(:meters).value, 1
  end

  test 'a new match is picked up by a trip that already measured itself' do
    before = @trip.distance.to_units(:meters).value
    @trip.update!(matched_geom: TripLog.build_linestring(STRAIGHT), matched_at: Time.current)

    assert_operator @trip.distance.to_units(:meters).value, :<, before
  end

  test 'the trip summary and the day total follow the matched line' do
    @trip.update!(matched_geom: TripLog.build_linestring(STRAIGHT), matched_at: Time.current)

    assert_in_delta 221.2, TripLog.summary_for([@trip])[:total_distance].to_units(:meters).value, 1
  end

  test 'the landing page counts the matched length too' do
    @trip.update!(matched_geom: TripLog.build_linestring(STRAIGHT), matched_at: Time.current)

    metres = TripLog.where(start_time: START..).sum(Arel.sql("ST_Length(#{TripLog::MEASURED_LINE_SQL})")).to_f

    assert_in_delta 221.2, metres, 1
  end
end
