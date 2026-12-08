# frozen_string_literal: true

require 'test_helper'

# A trip starts and ends in car parks and on private roads the road network does not
# have, so its first and last stretch are left as recorded instead of being matched.
class MatchingTripMatcherEndsTest < ActiveSupport::TestCase
  include MatchingTripHelpers

  def matcher(**)
    Matching::TripMatcher.new(**)
  end

  test 'the first and last 100 m are not sent to the matcher' do
    trip = trip_log(count: 40, step_m: 21) # 819 m: points 0..4 and 35..39 are within 100 m of an end
    client = FakeValhallaClient.new

    matcher(client: client).call(trip)

    raw = trip.coordinates.map(&:reverse)
    sent = client.calls.sole[:points]
    assert_equal raw[5], sent.first
    assert_equal raw[34], sent.last
  end

  test 'the held-out points keep their recorded position and the rest are snapped' do
    trip = trip_log(count: 40, step_m: 21)

    result = matcher(client: FakeValhallaClient.new(nudge_metres: 8)).call(trip)

    pairs = trip.reload.coordinates.zip(trip.matched_coordinates)
    assert_equal 40, pairs.size
    assert_equal 10, result.held_out_points
    held_out = pairs.values_at(*(0..4), *(35..39))
    snapped = pairs.values_at(*(5..34))
    assert(held_out.all? { |raw, matched| raw == matched })
    assert(snapped.all? { |raw, matched| Matching::Geometry.metres(raw.reverse, matched.reverse).between?(7, 9) })
  end

  test 'a short trip holds out at most a quarter of its length from each end' do
    trip = trip_log(count: 8, step_m: 20) # 140 m, so 35 m from each end

    result = matcher(client: FakeValhallaClient.new).call(trip)

    assert_equal 4, result.held_out_points # points 0, 1 and 6, 7
    assert_equal 8, trip.reload.matched_geom.num_points
  end

  test 'a trip can be matched with nothing held out' do
    trip = trip_log(count: 40, step_m: 21)

    result = matcher(client: FakeValhallaClient.new, hold_out_metres: 0).call(trip)

    assert_equal 0, result.held_out_points
  end

  test 'a matcher that follows only the start of the track is refused, and says so' do
    trip = trip_log(count: 40, step_m: 21)

    error = assert_raises(Matching::Error) { matcher(client: FakeValhallaClient.new(keep: 3)).call(trip) }

    assert_match(/followed only/, error.message)
    assert_nil trip.reload.matched_at
  end
end
