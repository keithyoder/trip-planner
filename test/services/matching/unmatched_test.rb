# frozen_string_literal: true

require 'test_helper'

class MatchingUnmatchedTest < ActiveSupport::TestCase
  # Ten points 20 m apart, heading north.
  POINTS = Array.new(10) { |i| [-8.0 + (i * 20 / Matching::Geometry::METRES_PER_DEGREE), -34.9] }

  test 'points moved no further than the limit are all matched' do
    assert_empty Matching::Unmatched.indexes(POINTS, Array.new(10, 15.0), limit: 15, margin: 30)
  end

  test 'a point over the limit and the track within the margin either side stay as recorded' do
    offsets = Array.new(10, 2.0).tap { |o| o[5] = 40.0 }

    assert_equal [4, 5, 6], Matching::Unmatched.indexes(POINTS, offsets, limit: 15, margin: 30)
  end

  test 'neighbouring stray points are listed once' do
    offsets = Array.new(10, 2.0).tap do |o|
      o[3] = 40.0
      o[4] = 40.0
    end

    assert_equal [2, 3, 4, 5], Matching::Unmatched.indexes(POINTS, offsets, limit: 15, margin: 30)
  end

  test 'a stray point at the end only takes the neighbour on one side' do
    offsets = Array.new(10, 2.0).tap { |o| o[9] = 40.0 }

    assert_equal [8, 9], Matching::Unmatched.indexes(POINTS, offsets, limit: 15, margin: 30)
  end

  test 'restoring puts the recorded points back and keeps the snapped ones' do
    snapped = POINTS.map { |lat, lon| [lat, lon + 0.001] }

    stored = Matching::Unmatched.restore(snapped, POINTS, [2, 3])

    assert_equal [snapped[0], snapped[1], POINTS[2], POINTS[3], snapped[4]], stored.first(5)
  end

  test 'the ends held out are the first and last point far enough in' do
    assert_equal [2, 7], Matching::Unmatched.bounds(POINTS, 30) # 180 m of track; 30 m is under a quarter of it
  end

  test 'at most a quarter of the track is held out at each end' do
    assert_equal [3, 6], Matching::Unmatched.bounds(POINTS, 1000) # a quarter of 180 m is 45 m: points 3 and 6
  end

  test 'nothing is held out of a trip that is a single spot' do
    assert_equal [0, 1], Matching::Unmatched.bounds([[-8.0, -34.9], [-8.0, -34.9]], 100)
  end

  test 'the track the stray points stand for is counted in metres' do
    offsets = Array.new(10, 2.0).tap { |o| o[4] = 40.0 }

    assert_in_delta 20, Matching::Unmatched.metres(POINTS, offsets, limit: 15), 0.2 # half of 20 m each side
    assert_in_delta 10, Matching::Unmatched.metres(POINTS, offsets.tap { |o|
      o[4] = 2.0
      o[0] = 40.0
    }, limit: 15), 0.2
  end

  test 'nothing over the limit stands for no track' do
    assert_equal 0, Matching::Unmatched.metres(POINTS, Array.new(10, 3.0), limit: 15)
  end

  test 'the share of the track over the limit' do
    offsets = Array.new(10, 2.0).tap { |o| o[4] = 40.0 }

    assert_in_delta 20.0 / 180, Matching::Unmatched.share(POINTS, offsets, limit: 15), 0.002
  end
end
