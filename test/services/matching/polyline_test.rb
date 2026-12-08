# frozen_string_literal: true

require 'test_helper'

class MatchingPolylineTest < ActiveSupport::TestCase
  include PolylineEncoding

  test 'decodes the reference example from the polyline format description' do
    # That example is written with 5 decimal digits; Valhalla's are 6, so every value reads 10x smaller.
    decoded = Matching::Polyline.decode('_p~iF~ps|U_ulLnnqC_mqNvxq`@')

    assert_equal [[3.85, -12.02], [4.07, -12.095], [4.3252, -12.6453]], decoded
  end

  test 'round-trips points with 6 decimal digits, in either hemisphere' do
    points = [[-8.040175, -34.894883], [-8.039, -34.9], [51.5, 0.12], [-33.4489, -70.6693]]

    assert_equal points, Matching::Polyline.decode(encode_polyline(points))
  end

  test 'an empty string is no points' do
    assert_empty Matching::Polyline.decode('')
  end
end
