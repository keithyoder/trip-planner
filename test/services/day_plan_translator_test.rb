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
    @start.update!(notes: { 'en' => "#### Morning\n\nLeaves __Três Passos__ early." })
    @finish.update!(notes: { 'en' => 'Arrives.', 'es' => 'Viejo.' })
  end

  test 'sends the whole day in one prompt and saves each section to its waypoint' do
    prompts = []

    assert translator(reply, calls: prompts).translate

    assert_equal 1, prompts.size
    prompt = prompts.first.sole[:content]
    assert_includes prompt, "--- SECTION #{@start.id} ---\n#### Morning"
    assert_includes prompt, "--- SECTION #{@finish.id} ---\nArrives."
    assert_not_includes prompt, "--- SECTION #{@middle.id} ---"
    # a short day still gets the whole page
    assert_includes prompt, 'must NOT exceed 500 words'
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

  test 'saves nothing when the reply was cut off, without asking again' do
    assert_rejected(reply, /max_tokens/, stop_reason: 'max_tokens', attempts: 1)
  end

  test 'asks again when the opening text is lifted above the first marker' do
    marker = "--- SECTION #{@start.id} ---\n"
    lifted = reply.gsub(marker, "Un día de subida.\n\n#{marker}")
    calls = []

    assert translator(lifted, reply, calls: calls).translate

    assert_equal 2, calls.size
    assert_includes calls.last.last[:content], "Unexpected text before the first section of 'es'"
    assert_includes calls.last.last[:content], 'Spanish (Latin American) and Portuguese (Brazilian)'
    assert_equal "#### Mañana\n\nSale de __Três Passos__.", @start.reload.notes['es']
  end

  test 'sends a long translation back and keeps the language that already fitted' do
    long = spanish_padded_to(520)
    shorter = reply.split('=== Português ===').first.sub('Llega.', 'Arriba.')
    calls = []

    assert translator(long, shorter, calls: calls).translate

    assert_equal 2, calls.size
    follow_up = calls.last.last
    assert_equal %w[user assistant user], calls.last.pluck(:role)
    assert_includes follow_up[:content], 'Spanish (Latin American): 520 words, 20 more than allowed'
    assert_includes follow_up[:content], "section #{@finish.id}: 1 -> 514"
    assert_not_includes follow_up[:content], 'Portuguese'
    assert_equal 'Arriba.', @finish.reload.notes['es']
    assert_equal 'Chega.', @finish.notes['pt']
  end

  test 'accepts a few words over the page' do
    calls = []

    assert translator(spanish_padded_to(505), calls: calls).translate
    assert_equal 1, calls.size
  end

  test 'lets a day longer than the page keep its own length' do
    @finish.update!(notes: { 'en' => ('word ' * 994).strip })
    calls = []

    assert translator(spanish_padded_to(1010), calls: calls).translate
    assert_equal 1, calls.size
    assert_includes calls.first.first[:content], 'must NOT exceed 1000 words'
  end

  test 'ignores a language that already fitted when it is sent again' do
    long = spanish_padded_to(506)
    both_again = reply.sub('Chega.', 'Chegou.')

    assert translator(long, both_again).translate
    assert_equal 'Llega.', @finish.reload.notes['es']
    assert_equal 'Chega.', @finish.notes['pt']
  end

  test 'saves nothing when a translation stays longer than the source' do
    long = spanish_padded_to(520)
    shorter_but_still_long = long.split('=== Português ===').first
    calls = []

    error = assert_raises(DayPlanTranslator::TranslationError) do
      translator(long, *([shorter_but_still_long] * 3), calls: calls).translate
    end

    assert_equal 4, calls.size
    assert_match(/Still longer than the 500-word limit after 4 attempts: es 520 words/, error.message)
    assert_nil @start.reload.notes['pt']
    assert_equal 'Viejo.', @finish.reload.notes['es']
  end

  test 'reads the text of a reply that opens with thinking' do
    service = translator(reply, leading: [{ type: 'thinking', thinking: '', signature: 'x' }])

    assert service.translate
    assert_equal 'Llega.', @finish.reload.notes['es']
  end

  test 'does not call the API when no waypoint has source notes' do
    prompts = []

    assert_not translator(reply, calls: prompts, source_locale: :pt).translate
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

  # The reply with its Spanish, 7 words as it stands, padded to a given length.
  def spanish_padded_to(words)
    reply.sub('Llega.', "Llega. #{'más ' * (words - 7)}")
  end

  # A translator whose HTTP call is replaced by canned API responses, one per call.
  def translator(*texts, calls: [], stop_reason: 'end_turn', source_locale: :en, leading: [])
    DayPlanTranslator.new(@route, source_locale: source_locale).tap do |service|
      service.define_singleton_method(:post_message) do |messages|
        calls << messages
        text = texts.fetch(calls.size - 1)
        { content: leading + [{ type: 'text', text: text }], stop_reason: stop_reason }
      end
    end
  end

  # The same unusable reply every time it is asked for.
  def assert_rejected(text, message, stop_reason: 'end_turn', attempts: DayPlanTranslator::MAX_ATTEMPTS)
    calls = []
    error = assert_raises(DayPlanTranslator::TranslationError) do
      translator(*([text] * attempts), calls: calls, stop_reason: stop_reason).translate
    end

    assert_equal attempts, calls.size
    assert_match message, error.message
    assert_nil @start.reload.notes['es']
    assert_equal 'Viejo.', @finish.reload.notes['es']
  end
end
