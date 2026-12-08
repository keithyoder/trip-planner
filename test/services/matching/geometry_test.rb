# frozen_string_literal: true

require 'test_helper'

class MatchingGeometryTest < ActiveSupport::TestCase
  test 'a thousandth of a degree north is about 111 m' do
    assert_in_delta 111.3, Matching::Geometry.metres([-8.0, -34.9], [-8.001, -34.9]), 0.1
  end

  test 'east-west distance shrinks with latitude' do
    equator = Matching::Geometry.metres([0.0, 0.0], [0.0, 0.001])
    far_south = Matching::Geometry.metres([-60.0, 0.0], [-60.0, 0.001])

    assert_in_delta equator / 2, far_south, 0.5
  end

  test 'distance to a line is measured to the nearest spot on it' do
    line = [[-8.0, -34.9], [-8.002, -34.9]]
    beside = [-8.001, -34.8999] # about 11 m east of the middle

    assert_in_delta 11.0, Matching::Geometry.distance_to_line(beside, line), 0.3
  end

  test 'past the end of a line the distance is to its end point' do
    line = [[-8.0, -34.9], [-8.001, -34.9]]
    beyond = [-8.002, -34.9]

    assert_in_delta 111.3, Matching::Geometry.distance_to_line(beyond, line), 0.3
  end

  test 'a point on the line is zero away' do
    assert_in_delta 0, Matching::Geometry.distance_to_line([-8.0005, -34.9], [[-8.0, -34.9], [-8.001, -34.9]]), 0.01
  end

  test 'metres along a line add up segment by segment, from zero' do
    line = [[-8.0, -34.9], [-8.001, -34.9], [-8.003, -34.9]]

    along = Matching::Geometry.metres_along(line)

    assert_equal 0.0, along.first
    assert_in_delta 111.3, along[1], 0.3
    assert_in_delta 334.0, along[2], 0.5
  end
end
