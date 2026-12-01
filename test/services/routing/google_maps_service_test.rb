# frozen_string_literal: true

require 'test_helper'

module Routing
  class GoogleMapsServiceTest < ActiveSupport::TestCase
    include FakeOrsHelpers

    # Google's documented example line: three points.
    POLYLINE = '_p~iF~ps|U_ulLnnqC_mqNvxq`@'

    test 'fills in the elevation that Google does not send' do
      service = GoogleMapsService.new(nil, nil, nil)
      step = { polyline: { points: POLYLINE }, duration: { value: 60 }, distance: { value: 100 },
               travel_mode: 'WALKING', html_instructions: 'Walk' }
      service.define_singleton_method(:fetch_directions) { { legs: [{ steps: [step] }] } }
      client = FakeOrsHelpers::Client.new do |_, body|
        { geometry: { coordinates: body[:geometry]['coordinates'].map { |lon, lat| [lon, lat, 42] } } }
      end

      leg = with_ors(client) { service.fetch_leg }

      assert_equal([42, 42, 42], leg.coordinates.map { |point| point[2] })
    end
  end
end
