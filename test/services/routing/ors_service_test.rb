# frozen_string_literal: true

require 'test_helper'

module Routing
  class OrsServiceTest < ActiveSupport::TestCase
    include FakeOrsHelpers

    COORDINATES = [[-51.8166, -16.93076], [-51.82432, -16.9400]].freeze

    test 'asks for driving routes to continue straight, so ORS respects turn restrictions' do
      assert_equal true, body_sent_for('driving-car')[:continue_straight]
    end

    test 'leaves walking routes free to double back' do
      assert_not body_sent_for('foot-hiking').key?(:continue_straight)
    end

    private

    def body_sent_for(profile)
      sent = nil
      client = FakeOrsHelpers::Client.new do |_, body|
        sent = body
        { features: [{ geometry: { coordinates: COORDINATES }, properties: { segments: [] } }] }
      end
      with_ors(client) { OrsService.new(nil).fetch_single_leg(profile, COORDINATES) }
      sent
    end
  end
end
