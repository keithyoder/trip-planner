# frozen_string_literal: true

# app/services/day_plan_condenser.rb
#
# Condenses the notes across ALL waypoints on a single Route (one day) down
# to a combined target word count, via one Anthropic API conversation that
# sees every section at once and trims from each with judgment rather than
# gutting any single one. Uses a real count_words tool call (rather than
# asking the model to self-estimate) to verify the combined total before
# it finalizes, since word-count self-estimation during generation is
# unreliable.
#
# Reads waypoint.notes[source_locale] for every waypoint on the route,
# sends them together as labeled sections, and writes the condensed text
# back to each waypoint individually. Waypoints with no notes for the
# source locale are skipped entirely (not included in the prompt, not
# touched on write-back). A route already within the target is left alone, and
# the write-back is all or nothing.
#
# By default, clears any existing notes in the OTHER two locales for each
# waypoint that gets condensed — those are translations of text that no
# longer exists once the source is rewritten. Re-run DayPlanTranslator /
# TranslateRoutes afterward to regenerate them from the new, shorter text.
#
# == Usage
#
#   DayPlanCondenser.new(Route.find(2), source_locale: :en).condense
#   DayPlanCondenser.new(Route.find(2), source_locale: :en, target_words: 400).condense
#   DayPlanCondenser.new(Route.find(2), source_locale: :en, clear_other_locales: false).condense
#
# == Console
#
#   DayPlanCondenser.new(Route.find(2)).condense
#
class DayPlanCondenser
  MODEL      = 'claude-sonnet-5'
  MAX_TOKENS = 8192
  API_URL    = URI('https://api.anthropic.com/v1/messages').freeze

  DEFAULT_TARGET_WORDS = 500
  MAX_API_CALLS        = 10
  UNDER_TARGET_CUSHION = 30
  OPEN_TIMEOUT         = 15
  READ_TIMEOUT         = 180

  # Takes the sections separately so the tool counts exactly as the final check
  # does. Counting one concatenated string can come out lower, since words merge
  # wherever two sections are joined without a space.
  WORD_COUNT_TOOL = {
    name: 'count_words',
    description: 'Precisely counts the words in a draft, per section and in total. Call this ' \
                 'with the draft of every section to verify the total word count against the ' \
                 'target before finalizing your answer. Do not estimate — always check with ' \
                 'this tool before submitting.',
    input_schema: {
      type: 'object',
      properties: {
        sections: {
          type: 'object',
          description: 'The draft text of every section, keyed by section identifier.',
          additionalProperties: { type: 'string' }
        }
      },
      required: ['sections']
    }
  }.freeze

  class CondensationError < StandardError; end
  class InvalidLocaleError < StandardError; end

  # @param route [Route]
  # @param source_locale [String, Symbol] the locale to condense ('en', 'es', or 'pt')
  # @param target_words [Integer] combined word count target across all sections
  # @param clear_other_locales [Boolean] clear the other two locales' notes on any
  #   waypoint that gets condensed, since they're now stale translations
  def initialize(route, source_locale: :en, target_words: DEFAULT_TARGET_WORDS, clear_other_locales: true)
    @route               = route
    @source_locale       = source_locale.to_s
    @target_words        = target_words
    @clear_other_locales = clear_other_locales

    return if DayPlanTranslator::LOCALES.include?(@source_locale)

    raise InvalidLocaleError,
          "Invalid source locale '#{@source_locale}'. Must be one of: #{DayPlanTranslator::LOCALES.join(', ')}"
  end

  # Condenses and saves back to each waypoint that had source-locale notes.
  #
  # @return [Boolean] true if any waypoint was condensed, false if the route had
  #   no waypoints with source-locale notes or was already within the target
  # @raise [CondensationError] if the API call fails or returns an unexpected response
  def condense
    sections = build_sections

    if sections.empty?
      Rails.logger.info(
        "[DayPlanCondenser] Route ##{@route.id}: skipped — no #{@source_locale} notes on any waypoint"
      )
      return false
    end

    original_words = sections.sum { |s| word_count(s[:text]) }

    # The prompt asks for a cut, so sending a day that already fits would rewrite
    # good notes and discard their translations for nothing.
    if original_words <= @target_words
      Rails.logger.info(
        "[DayPlanCondenser] Route ##{@route.id}: skipped — #{original_words} words, " \
        "already within the #{@target_words}-word target"
      )
      return false
    end

    Rails.logger.info(
      "[DayPlanCondenser] Route ##{@route.id}: condensing #{sections.size} sections " \
      "(#{original_words} words) toward #{@target_words} words total"
    )

    condensed = call_api(sections, original_words)

    final_words = total_words(condensed)

    save(sections, condensed)

    Rails.logger.info(
      "[DayPlanCondenser] Route ##{@route.id}: done — #{original_words} -> #{final_words} words"
    )

    true
  end

  private

  # @return [Array<Hash>] one entry per waypoint with source-locale notes, in
  #   route sequence order: { key:, waypoint:, text: }. `key` is the string
  #   used both in the prompt and to match the API's JSON response back to
  #   the right waypoint.
  def build_sections
    @route.waypoints.order(:sequence).filter_map do |wp|
      text = wp.notes&.dig(@source_locale).presence
      next unless text

      { key: wp.id.to_s, waypoint: wp, text: text }
    end
  end

  # In one transaction: a day left half condensed would sit between the two
  # lengths, with only some of its translations cleared.
  def save(sections, condensed)
    Waypoint.transaction do
      sections.each do |section|
        waypoint = section[:waypoint]
        new_text = condensed.fetch(section[:key])

        notes = (waypoint.notes || {}).merge(@source_locale => new_text)
        notes = notes.except(*stale_locales_for(waypoint)) if @clear_other_locales

        waypoint.update!(notes: notes)
      end
    end
  end

  def stale_locales_for(waypoint)
    (DayPlanTranslator::LOCALES - [@source_locale]).select do |loc|
      waypoint.notes&.dig(loc).present?
    end
  end

  def word_count(text)
    text.to_s.split(/\s+/).count(&:present?)
  end

  # @param texts [Hash] section key => text
  def total_words(texts)
    texts.values.sum { |text| word_count(text) }
  end

  def build_prompt(sections, original_words)
    source_language = DayPlanTranslator::LANGUAGE_NAMES[@source_locale]
    words_to_cut     = original_words - @target_words
    cut_percent      = ((words_to_cut.to_f / original_words) * 100).round

    sections_block = sections.map do |s|
      <<~SECTION
        --- SECTION #{s[:key]} (#{s[:waypoint].waypoint_type}: "#{s[:waypoint].name}", #{word_count(s[:text])} words) ---
        #{s[:text]}
      SECTION
    end.join("\n")

    <<~PROMPT
      You are an editorial travel writer who works in #{source_language}, specialising in South
      American road trips. Below are the narrative notes for a single day of a road trip, split
      across #{sections.size} sections — one per stop on the route, in order. Together they run
      #{original_words} words.

      ## Task

      Reduce the sections to AT MOST #{@target_words} words COMBINED across all sections — not
      per section. #{@target_words} is a hard ceiling, never to be exceeded. Landing a bit under
      it is fine, even good — aim to land somewhere between #{@target_words - UNDER_TARGET_CUSHION}
      and #{@target_words} words. Going over is not acceptable under any circumstance; going
      further under than that range is also not desired, since the day plan still needs enough
      content to be useful.

      That means cutting roughly #{words_to_cut} words overall, about #{cut_percent}% of the
      current text — a substantial edit. Make your FIRST draft take that full cut directly rather
      than trimming lightly and converging toward the target over several revisions: expect to
      remove whole sentences and clauses per section on this first pass, not just individual
      words. Cut evenly across sections in spirit — don't gut one section to nothing while
      leaving another untouched — but use judgment on where each section's actual fat is; a
      section heavy with description may have more room to cut than one that's already lean and
      fact-dense, and that's fine as long as every section stays non-empty and coherent.

      Use the count_words tool to verify your draft's actual combined word count before
      finalizing — do not estimate. If your draft is at or under #{@target_words} words and
      within the #{UNDER_TARGET_CUSHION}-word landing zone described above, that counts as done —
      finalize immediately rather than continuing to iterate for an exact number. If your draft
      is over #{@target_words} words, even by a little, you must cut further and check again
      before finalizing — do not submit an answer over the limit.

      ## Rules for the cut

      - Preserve the section structure exactly as-is: headers, `__place-name__` markers, and
        paragraph breaks all stay where they are.
      - Every section must remain non-empty and self-contained: a reader looking at just one
        waypoint's notes should still get a complete, coherent piece of writing.
      - Prioritize cutting: redundant phrasing, secondary adjectives, filler transitions (e.g.
        "in time for" -> "for"), and restated ideas.
      - Preserve: specific facts, numbers, dates, names, and any single memorable or literary
        line per section.
      - Don't change the tone or turn anything into a bullet list — it should still read as
        flowing prose.

      ## Sections

      #{sections_block}

      ## Output instructions

      Once the count_words tool confirms your draft is at or under #{@target_words} words (and
      not more than #{UNDER_TARGET_CUSHION} words under it), respond with ONLY a valid JSON
      object whose keys are the section identifiers exactly as given above
      (#{sections.map { |s| "\"#{s[:key]}\"" }.join(', ')}).
      Each value must be the full condensed markdown string for that section only.
      Do not include any text before or after the JSON object — no preamble like "Final
      answer:", no closing remarks, nothing but the JSON itself.
      Do not wrap the JSON in markdown code fences.
    PROMPT
  end

  # Runs the tool-use conversation loop: Claude drafts, calls count_words on the
  # draft to check the real total, revises if needed, and finalizes with a
  # JSON-only response. A final answer still over the ceiling is sent back with
  # its real count, since the model can edit after its last check. Gives up
  # after MAX_API_CALLS.
  #
  # @return [Hash{String => String}] condensed text by section key, within the target
  def call_api(sections, original_words)
    messages = [{ role: 'user', content: build_prompt(sections, original_words) }]
    words    = nil

    MAX_API_CALLS.times do |i|
      Rails.logger.info("[DayPlanCondenser] Route ##{@route.id}: API call #{i + 1}/#{MAX_API_CALLS}...")

      content = post_messages(messages).fetch(:content)
      messages << { role: 'assistant', content: content }

      tool_uses = content.select { |block| block[:type] == 'tool_use' }

      if tool_uses.any?
        messages << { role: 'user', content: tool_uses.map { |tu| build_tool_result(tu) } }
        next
      end

      text = content.find { |block| block[:type] == 'text' }&.dig(:text)
      raise CondensationError, 'Empty response from Anthropic API' if text.blank?

      result = parse_response(text, sections)
      words  = total_words(result)
      return result if words <= @target_words

      Rails.logger.info(
        "[DayPlanCondenser] Route ##{@route.id}: answer has #{words} words, " \
        "over the #{@target_words}-word ceiling — asking for a further cut"
      )
      messages << { role: 'user', content: over_ceiling_message(words) }
    end

    raise CondensationError,
          "No answer within the #{@target_words}-word ceiling after #{MAX_API_CALLS} API calls " \
          "(last answer: #{words ? "#{words} words" : 'none'}). Nothing was written to any waypoint."
  end

  def over_ceiling_message(words)
    "That answer has #{words} words, #{words - @target_words} over the #{@target_words}-word " \
      'ceiling. Cut further, check the new draft with count_words, then reply again with ' \
      'ONLY the JSON object containing every section.'
  end

  def build_tool_result(tool_use_block)
    drafts = tool_use_block.dig(:input, :sections)
    unless drafts.is_a?(Hash)
      raise CondensationError, "count_words called without a sections object: #{tool_use_block[:input].inspect}"
    end

    total = total_words(drafts)
    Rails.logger.info(
      "[DayPlanCondenser] Route ##{@route.id}: model called count_words (#{total} words in draft)"
    )

    breakdown = drafts.map { |key, text| "section #{key}: #{word_count(text)}" }.join(', ')

    {
      type: 'tool_result',
      tool_use_id: tool_use_block.fetch(:id),
      content: "Total: #{total} words (#{breakdown})"
    }
  end

  def post_messages(messages)
    request = Net::HTTP::Post.new(API_URL)
    request['Content-Type']      = 'application/json'
    request['x-api-key']         = ENV.fetch('ANTHROPIC_API_KEY')
    request['anthropic-version'] = '2023-06-01'

    request.body = {
      model: MODEL,
      max_tokens: MAX_TOKENS,
      tools: [WORD_COUNT_TOOL],
      messages: messages
    }.to_json

    http = Net::HTTP.new(API_URL.host, API_URL.port)
    http.use_ssl = true
    http.open_timeout = OPEN_TIMEOUT
    http.read_timeout = READ_TIMEOUT
    http.verify_mode = OpenSSL::SSL::VERIFY_NONE if Rails.env.development?

    response = http.request(request)

    unless response.is_a?(Net::HTTPSuccess)
      raise CondensationError,
            "Anthropic API returned HTTP #{response.code}: #{response.body.truncate(500)}"
    end

    JSON.parse(response.body, symbolize_names: true)
  end

  def parse_response(text, sections)
    content = extract_json_object(text)
    content = sanitize_json(content)
    result  = JSON.parse(content)

    expected_keys = sections.map { |s| s[:key] }
    missing = expected_keys - result.keys
    raise CondensationError, "Response missing expected section keys: #{missing.inspect}" unless missing.empty?

    # Only the requested sections count toward the ceiling or get saved.
    result.slice(*expected_keys)
  rescue JSON::ParserError => e
    raise CondensationError, "Failed to parse API response as JSON: #{e.message}"
  end

  # The model is instructed not to add any preamble or closing remarks around
  # the JSON, but that's a request, not a guarantee — e.g. a stray "Final
  # answer:" before the opening brace has been observed in practice. Slicing
  # from the first '{' to the last '}' tolerates that without needing the
  # model's compliance to be perfect.
  def extract_json_object(text)
    start_idx = text.index('{')
    end_idx   = text.rindex('}')

    if start_idx.nil? || end_idx.nil? || end_idx < start_idx
      raise CondensationError, "No JSON object found in response: #{text.truncate(300)}"
    end

    text[start_idx..end_idx]
  end

  # Repairs the model's JSON: strips code fences and control characters, and
  # escapes literal newlines inside string values.
  def sanitize_json(content)
    content = content.gsub(/\A```(?:json)?\n?/, '').gsub(/\n?```\z/, '').strip
    content = content.gsub(/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/, '')

    result  = +''
    in_str  = false
    escaped = false

    content.each_char do |ch|
      if escaped
        result  << ch
        escaped  = false
      elsif ch == '\\'
        result  << ch
        escaped  = true
      elsif ch == '"'
        result  << ch
        in_str   = !in_str
      elsif in_str && ch == "\n"
        result << '\\n'
      elsif in_str && ch == "\r"
        result << '\\r'
      else
        result << ch
      end
    end

    result
  end
end
