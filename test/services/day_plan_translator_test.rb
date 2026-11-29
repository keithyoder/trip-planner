# frozen_string_literal: true

require 'test_helper'

class DayPlanTranslatorTest < ActiveSupport::TestCase
  include LandingTripHelpers

  setup do
    trip = trips(:one)
    Route.where(trip: trip).delete_all
    Waypoint.where(trip: trip).delete_all

    add_route(trip, from_seq: 1, to_seq: 3, lat_from: -23.0, lat_to: -24.0)
    insert_waypoint(trip, 2)

    @route = Route.where(trip: trip).sole
    @start, @middle, @finish = trip.waypoints.order(:sequence).to_a
    @start.update!(notes: { 'en' => "#### Morning\n\nLeaves __Três Passos__." })
    @finish.update!(notes: { 'en' => 'Arrives.', 'es' => 'Viejo.' })
  end

  test 'sends the whole day in one prompt and saves each section to its waypoint' do
    prompts = []

    assert translator(reply, prompts: prompts).translate

    assert_equal 1, prompts.size
    assert_includes prompts.first, "--- SECTION #{@start.id} ---\n#### Morning"
    assert_includes prompts.first, "--- SECTION #{@finish.id} ---\nArrives."
    assert_not_includes prompts.first, "--- SECTION #{@middle.id} ---"
    assert_equal "#### Mañana\n\nSale de __Três Passos__.", @start.reload.notes['es']
    assert_equal 'Chega.', @finish.reload.notes['pt']
    assert_equal 'Llega.', @finish.notes['es']
    assert_equal 'Arrives.', @finish.notes['en']
    assert_empty @middle.reload.notes
  end

  test 'saves nothing when one language is missing a section' do
    text = reply.sub("--- SECTION #{@finish.id} ---\nChega.", 'Chega.')

    assert_rejected(text, /Expected sections .* for 'pt'/)
  end

  test 'saves nothing when sections come back out of order' do
    ids = { @start.id.to_s => @finish.id.to_s, @finish.id.to_s => @start.id.to_s }

    assert_rejected(reply.gsub(Regexp.union(ids.keys), ids), /Expected sections/)
  end

  test 'saves nothing when a language is missing' do
    assert_rejected(reply.split('=== Português ===').first, /Expected sections for \["es", "pt"\]/)
  end

  test 'saves nothing when the reply was cut off' do
    assert_rejected(reply, /max_tokens/, stop_reason: 'max_tokens')
  end

  test 'does not call the API when no waypoint has source notes' do
    prompts = []

    assert_not translator(reply, prompts: prompts, source_locale: :pt).translate
    assert_empty prompts
  end

  private

  def reply
    <<~REPLY
      === Español ===

      --- SECTION #{@start.id} ---
      #### Mañana

      Sale de __Três Passos__.

      --- SECTION #{@finish.id} ---
      Llega.

      === Português ===

      --- SECTION #{@start.id} ---
      #### Manhã

      Sai de __Três Passos__.

      --- SECTION #{@finish.id} ---
      Chega.
    REPLY
  end

  # A translator whose HTTP call is replaced by a canned API response.
  def translator(text, prompts: [], stop_reason: 'end_turn', source_locale: :en)
    DayPlanTranslator.new(@route, source_locale: source_locale).tap do |service|
      service.define_singleton_method(:post_message) do |prompt|
        prompts << prompt
        { content: [{ text: text }], stop_reason: stop_reason }
      end
    end
  end

  def assert_rejected(text, message, stop_reason: 'end_turn')
    error = assert_raises(DayPlanTranslator::TranslationError) do
      translator(text, stop_reason: stop_reason).translate
    end

    assert_match message, error.message
    assert_nil @start.reload.notes['es']
    assert_equal 'Viejo.', @finish.reload.notes['es']
  end
end
