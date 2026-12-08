# frozen_string_literal: true

require 'test_helper'

class MatchingTripMatcherTest < ActiveSupport::TestCase
  include MatchingTripHelpers

  # These tests use short tracks and judge the whole of them, so nothing is held out.
  def unheld(client)
    Matching::TripMatcher.new(hold_out_metres: 0, client: client)
  end

  test 'stores the matched line and when it was made' do
    trip = trip_log(count: 20, step_m: 20)

    result = Matching::TripMatcher.new(hold_out_metres: 0, client: FakeValhallaClient.new).call(trip)

    assert_equal :matched, result.status
    assert_not_nil trip.reload.matched_at
    assert_equal 20, trip.matched_geom.num_points
  end

  test 'points closer together than the thinning distance are not sent' do
    trip = trip_log(count: 100, step_m: 5)
    client = FakeValhallaClient.new

    result = Matching::TripMatcher.new(hold_out_metres: 0, client: client).call(trip)

    sent = client.calls.sole[:points]
    assert_equal sent.size, result.points_sent
    assert_operator sent.size, :<, 40 # 100 points 5 m apart, one in three kept, plus the last
    assert_equal trip.coordinates.last.reverse, sent.last
  end

  test 'the routing profile follows how we were moving' do
    { nil => 'auto', 'walking' => 'pedestrian', 'running' => 'pedestrian', 'cycling' => 'bicycle',
      'automotive' => 'auto' }.each do |activity, costing|
      TripLog.delete_all
      TelemetryLog.delete_all
      trip = trip_log(count: 10, step_m: 20)
      phone_activity(activity) if activity
      client = FakeValhallaClient.new

      Matching::TripMatcher.new(hold_out_metres: 0, client: client).call(trip)

      assert_equal costing, client.calls.sole[:costing], "for #{activity.inspect}"
    end
  end

  test 'a long trip is matched in chunks that share their joining point' do
    trip = trip_log(count: 700, step_m: 20)
    client = FakeValhallaClient.new

    result = Matching::TripMatcher.new(hold_out_metres: 0, client: client).call(trip)

    assert_equal 3, result.requests
    assert_equal client.calls[0][:points].last, client.calls[1][:points].first
    assert_equal 700, trip.reload.matched_geom.num_points # the shared points are kept once
  end

  test 'a match that moves the points too far is refused and the trip stays unmatched' do
    trip = trip_log(count: 20, step_m: 20)

    error = assert_raises(Matching::Error) do
      unheld(FakeValhallaClient.new(nudge_metres: 20)).call(trip)
    end

    assert_match(/from the track/, error.message)
    assert_nil trip.reload.matched_at
  end

  test 'a match within the limit is accepted' do
    trip = trip_log(count: 20, step_m: 20)

    result = unheld(FakeValhallaClient.new(nudge_metres: 8)).call(trip)

    assert_in_delta 8, result.max_offset_metres, 0.5
    assert_in_delta 8, result.offset_metres, 0.5
  end

  test 'a point the match cannot explain stays as recorded, with the track either side of it' do
    trip = trip_log(count: 30, step_m: 20)

    result = unheld(FakeValhallaClient.new(nudge_metres: 8, extra: { 14 => 30 })).call(trip)

    pairs = trip.reload.coordinates.zip(trip.matched_coordinates)
    assert_equal 3, result.unmatched_points # the stray point and its neighbours, 20 m away
    assert(pairs.values_at(13, 14, 15).all? { |raw, matched| raw == matched })
    assert(pairs.values_at(12, 16).all? { |raw, matched| Matching::Geometry.metres(raw.reverse, matched.reverse) > 7 })
    assert_in_delta 8, result.offset_metres, 0.5
    assert_operator result.max_offset_metres, :>, 15
  end

  test 'a lone stray point does not refuse a walk either' do
    trip = trip_log(count: 30, step_m: 20)
    phone_activity('walking')

    result = unheld(FakeValhallaClient.new(nudge_metres: 30, only: [14])).call(trip)

    assert_operator result.max_offset_metres, :>, 15
    assert_operator result.offset_metres, :<, 1
  end

  test 'a trip with many points off the track is still refused' do
    trip = trip_log(count: 30, step_m: 20)
    phone_activity('walking')

    assert_raises(Matching::Error) do
      unheld(FakeValhallaClient.new(nudge_metres: 30, only: (10..14).to_a)).call(trip)
    end
  end

  test 'a failing matcher leaves the trip as it was' do
    trip = trip_log(count: 20, step_m: 20)

    assert_raises(Matching::Error) do
      unheld(FakeValhallaClient.new(error: Matching::Error.new('down'))).call(trip)
    end
    assert_nil trip.reload.matched_at
  end

  test 'a trip that already has a match is left alone unless forced' do
    trip = trip_log(count: 20, step_m: 20)
    client = FakeValhallaClient.new
    matcher = Matching::TripMatcher.new(hold_out_metres: 0, client: client)
    matcher.call(trip)

    assert_equal :already_matched, matcher.call(trip).status
    assert_equal 1, client.calls.size
    assert_equal :matched, matcher.call(trip, force: true).status
    assert_equal 2, client.calls.size
  end

  test 'a trip with no line to match is an error' do
    trip = trip_log(count: 2, step_m: 20)
    trip.define_singleton_method(:coordinates) { [] }

    assert_raises(Matching::Error) { Matching::TripMatcher.new(hold_out_metres: 0, client: FakeValhallaClient.new).call(trip) }
  end
end
