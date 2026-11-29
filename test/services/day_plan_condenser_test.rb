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

  test 'sends an answer over the ceiling back with its real count' do
    sent = []
    service = scripted_condenser([answer('one two three', 'four five'), answer('one two', 'four five')], sent)

    assert service.condense
    assert_equal 'one two', @start.reload.notes['en']
    assert_includes sent.last.last[:content], '5 words, 1 over the 4-word ceiling'
  end

  test 'counts the words of each section separately' do
    sent = []
    drafts = { @start.id.to_s.to_sym => 'one two.', @finish.id.to_s.to_sym => 'four five' }
    tool_call = [{ type: 'tool_use', id: 'call_1', name: 'count_words', input: { sections: drafts } }]

    scripted_condenser([tool_call, answer('one two', 'four five')], sent).condense

    assert_equal "Total: 4 words (section #{@start.id}: 2, section #{@finish.id}: 2)",
                 sent.last.last[:content].first[:content]
  end

  test 'gives up without saving when every answer is over the ceiling' do
    answers = Array.new(DayPlanCondenser::MAX_API_CALLS) { answer('one two three', 'four five') }

    error = assert_raises(DayPlanCondenser::CondensationError) { scripted_condenser(answers, []).condense }

    assert_match 'last answer: 5 words', error.message
    assert_equal({ 'en' => 'one two three', 'es' => 'uno dos tres' }, @start.reload.notes)
  end

  private

  # The content blocks of a final reply holding both sections.
  def answer(start_text, finish_text)
    [{ type: 'text', text: { @start.id => start_text, @finish.id => finish_text }.to_json }]
  end

  # A condenser that receives canned API replies in order. `sent` collects the
  # conversation as it stood at each call.
  def scripted_condenser(replies, sent)
    DayPlanCondenser.new(@route, target_words: 4).tap do |service|
      service.define_singleton_method(:post_messages) do |messages|
        sent << messages.dup
        { content: replies.shift }
      end
    end
  end

  # A condenser whose API conversation is replaced by a canned result.
  def condenser(target_words:)
    result = { @start.id.to_s => 'one two', @finish.id.to_s => 'four five' }

    DayPlanCondenser.new(@route, target_words: target_words).tap do |service|
      service.define_singleton_method(:call_api) { |*| result }
    end
  end
end
