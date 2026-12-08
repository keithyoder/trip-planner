# frozen_string_literal: true

require 'test_helper'

class MatchingSnapperTest < ActiveSupport::TestCase
  M = Matching::Geometry::METRES_PER_DEGREE

  # A [lat, lon] `north` metres north and `east` metres east of the origin (at lat -8).
  def at(north, east = 0)
    [-8.0 + (north / M), -34.9 + (east / (M * Math.cos(-8.0 * Math::PI / 180)))]
  end

  def metres_between(one, other)
    Matching::Geometry.metres(one, other)
  end

  test 'gives back one point for every point it is given' do
    route = [at(0), at(200)]
    points = (0..40).map { |i| at(i * 5, 4) }

    assert_equal points.size, Matching::Snapper.new(route).snap(points).size
  end

  test 'puts a point beside the route onto it' do
    snapped = Matching::Snapper.new([at(0), at(200)]).snap([at(0), at(50, 6), at(100, -7)])

    assert_in_delta 0, metres_between(snapped[1], at(50)), 0.1
    assert_in_delta 0, metres_between(snapped[2], at(100)), 0.1
  end

  test 'a point already on the route stays where it is' do
    point = at(80)

    assert_in_delta 0, metres_between(Matching::Snapper.new([at(0), at(200)]).snap([at(0), point]).last, point), 0.1
  end

  test 'a point beyond the end of the route lands on its end' do
    snapped = Matching::Snapper.new([at(0), at(100)]).snap([at(0), at(10), at(120)])

    assert_in_delta 0, metres_between(snapped.last, at(100)), 0.1
  end

  test 'follows a route round a corner' do
    route = [at(0), at(100), at(100, 100)]
    snapped = Matching::Snapper.new(route).snap([at(0), at(60, 5), at(100, 5), at(97, 60), at(95, 100)])

    assert_in_delta 0, metres_between(snapped[1], at(60)), 0.2
    assert_in_delta 0, metres_between(snapped[3], at(100, 60)), 3.5 # near the bend, so lands on the east leg
    assert_in_delta 0, metres_between(snapped[4], at(100, 100)), 6
  end

  test 'on a route that doubles back, a point goes to the pass it is on, not the equally near one' do
    # Out along the line 0 m east, back along the line 4 m east; the points walk out
    # 2 m east of the start (the same distance from both passes) and then keep going.
    route = [at(0), at(200), at(200, 4), at(0, 4)]
    points = [at(0, 2), at(10, 2), at(20, 2)]

    snapped = Matching::Snapper.new(route).snap(points)

    assert(snapped.all? { |spot| metres_between(spot, at(0, 0)) < 400 }) # sanity: on the route
    assert_in_delta 2, metres_between(snapped[1], points[1]), 0.1
    assert_in_delta 0, metres_between([snapped[1][0], at(0, 0)[1]], snapped[1]), 0.1 # on the outbound pass
  end

  test 'never moves backwards along the route' do
    route = [at(0), at(300)]
    snapped = Matching::Snapper.new(route).snap([at(0), at(100), at(60), at(120)]) # a point jitters back

    norths = snapped.map(&:first)
    assert_equal norths.sort, norths
  end

  test 'a fix far off the route is still put on it, and its large offset is what gets the match refused' do
    snapped = Matching::Snapper.new([at(0), at(200)]).snap([at(0), at(50, 300)])

    assert_in_delta 0, metres_between(snapped.last, at(50)), 0.5
    assert_in_delta 300, metres_between(snapped.last, at(50, 300)), 1
  end
end
