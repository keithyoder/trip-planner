# frozen_string_literal: true

require 'test_helper'

class DayPlanCondenserTest < ActiveSupport::TestCase
  include LandingTripHelpers

  setup do
    trip = trips(:one)
    Route.where(trip: trip).delete_all
    Waypoint.where(trip: trip).delete_all

    add_route(trip, from_seq: 1, to_seq: 2, lat_from: -23.0, lat_to: -24.0)

    @route = Route.where(trip: trip).sole
    @start, @finish = trip.waypoints.order(:sequence).to_a
    @start.update!(notes: { 'en' => 'one two three', 'es' => 'uno dos tres' })
    @finish.update!(notes: { 'en' => 'four five six', 'es' => 'cuatro cinco seis' })
  end

  test 'condenses each waypoint and clears its stale translations' do
    assert condenser(target_words: 4).condense

    assert_equal({ 'en' => 'one two' }, @start.reload.notes)
    assert_equal({ 'en' => 'four five' }, @finish.reload.notes)
  end

  test 'leaves a day that is already within the target alone' do
    service = condenser(target_words: 6)
    service.define_singleton_method(:call_api) { |*| raise 'the API must not be called' }

    assert_not service.condense
    assert_equal({ 'en' => 'one two three', 'es' => 'uno dos tres' }, @start.reload.notes)
  end

  test 'saves nothing when one waypoint fails to save' do
    service = condenser(target_words: 4)
    failing_id = @finish.id
    service.define_singleton_method(:stale_locales_for) do |waypoint|
      raise 'save failed' if waypoint.id == failing_id

      ['es']
    end

    assert_raises(RuntimeError) { service.condense }
    assert_equal({ 'en' => 'one two three', 'es' => 'uno dos tres' }, @start.reload.notes)
  end

  private

  # A condenser whose API conversation is replaced by a canned result.
  def condenser(target_words:)
    result = { @start.id.to_s => 'one two', @finish.id.to_s => 'four five' }

    DayPlanCondenser.new(@route, target_words: target_words).tap do |service|
      service.define_singleton_method(:call_api) { |*| result }
    end
  end
end
