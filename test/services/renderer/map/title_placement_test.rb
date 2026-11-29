# frozen_string_literal: true

require 'test_helper'

class TitlePlacementTest < ActiveSupport::TestCase
  Area = Struct.new(:left, :right, :top, :bottom)
  PAGE = Area.new(0, 720, 540, 0)

  def choose(points)
    Renderer::Map::TitlePlacement.choose(PAGE, 200, 40, points)
  end

  test 'sits top left when nothing is there' do
    assert_equal({ left: 10.0, right: 210.0, bottom: 490.0, top: 540.0 - 10 }, choose([[700, 520]]))
  end

  test 'moves clear of a stop near the top left, keeping off the north arrow' do
    rect = choose([[50, 500]])

    assert_equal 530.0, rect[:top]
    assert_equal 680.0, rect[:right]
  end

  test 'goes to the bottom when the route runs along the top' do
    route = (0..720).step(10).map { |x| [x, 510] }

    assert_equal 24.0, choose(route)[:bottom]
  end

  test 'covers as little as possible when no spot is clear' do
    spots = Renderer::Map::TitlePlacement.candidates(PAGE, 200, 40)
    points = spots.flat_map { |r| [[r[:left] + 100, r[:bottom] + 20]] * 3 }
    quietest = spots.last
    points -= [[quietest[:left] + 100, quietest[:bottom] + 20]]

    assert_equal quietest, choose(points)
  end
end
