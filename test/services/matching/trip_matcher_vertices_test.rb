# frozen_string_literal: true

require 'test_helper'

# The matched line keeps the raw line's vertices, one for one, so vertex i is still the
# log recorded at point_times[i].
class MatchingTripMatcherVerticesTest < ActiveSupport::TestCase
  include MatchingTripHelpers

  test 'the matched line has one vertex for each raw vertex, even where points were thinned' do
    trip = trip_log(count: 100, step_m: 5) # about a third of these are sent
    result = Matching::TripMatcher.new(hold_out_metres: 0, client: FakeValhallaClient.new).call(trip)

    assert_operator result.points_sent, :<, 100
    assert_equal 100, trip.reload.matched_coordinates.size
  end

  test 'each matched vertex is its raw vertex put onto the route' do
    trip = trip_log(count: 30, step_m: 20)

    Matching::TripMatcher.new(hold_out_metres: 0, client: FakeValhallaClient.new(nudge_metres: 6)).call(trip)

    pairs = trip.reload.coordinates.zip(trip.matched_coordinates)
    assert(pairs.all? { |raw, matched| Matching::Geometry.metres(raw.reverse, matched.reverse).between?(5, 7) })
  end
end
