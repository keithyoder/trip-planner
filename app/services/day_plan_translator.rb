# frozen_string_literal: true

# app/services/day_plan_translator.rb
#
# Translates a Route's day plan (the notes on all its waypoints) into the other
# two locales, in a single Anthropic API call.
#
# The whole day goes in one call because it is read as one text: terms and
# phrasing stay consistent between stops, and the length ceiling (one printed
# page) applies to the day, so a tight section can borrow words from a looser
# one. Each waypoint's notes are sent under a marker line that the model has to
# repeat, which is how the reply is split back into waypoints.
#
# Takes an explicit source locale so re-running always overwrites the
# translations rather than skipping waypoints that already have all three
# locales populated. Waypoints with no notes for the source locale are left out.
# Nothing is saved unless every section comes back in every target locale.
#
# A translation may be as long as its source, or the page's 500 words if that is
# more, give or take 1%. Any longer and the day outgrows its page. Models can't
# count reliably as they write, so the words are counted here and a long
# translation is sent back to be shortened. A reply that breaks the
# format is sent back too: the model slips now and then, such as by lifting the
# day's opening paragraph above the first marker.
#
# Consecutive routes share their boundary waypoint, so its notes are translated
# with both days and the later run wins.
#
# == Usage
#
#   DayPlanTranslator.new(route, source_locale: :en).translate
#   DayPlanTranslator.new(route, source_locale: :es).translate
#
# == Console
#
#   DayPlanTranslator.new(Route.find(2), source_locale: :en).translate
#
class DayPlanTranslator
  MODEL      = 'claude-haiku-5-5'
  # The model's thinking counts against this too, not only the translations.
  MAX_TOKENS = 16_000
  # How hard the model thinks. At 'high' it can spend all of MAX_TOKENS thinking and
  # never write the translation; at 'low' it falls short of the word ceiling.
  EFFORT     = 'medium'
  API_URL    = URI('https://api.anthropic.com/v1/messages').freeze
  # A whole day in two languages can outlast Net::HTTP's 60-second default.
  READ_TIMEOUT = 180
  # Replies asked for in all: the first, then up to three to put right a reply that
  # ran long or broke the format.
  MAX_ATTEMPTS = 4
  # A day plan page holds this many words, so no translation has to be shorter.
  PAGE_WORDS = 500
  # How far over the limit is still close enough to fit: 505 words against 500.
  LEEWAY_PERCENT = 1
  # How much of the limit a shortening aims for, since replies overshoot.
  RETRY_TARGET = 0.96

  LOCALES = %w[en es pt].freeze

  LANGUAGE_NAMES = {
    'en' => 'English',
    'es' => 'Spanish (Latin American)',
    'pt' => 'Portuguese (Brazilian)'
  }.freeze

  # The prompt asks for "=== Language ===" lines without fixing which language
  # the name is written in, so accept each one in all three.
  HEADER_NAMES = {
    'en' => %w[english inglés inglês],
    'es' => %w[español spanish espanhol],
    'pt' => %w[português portuguese portugués]
  }.freeze

  LANGUAGE_HEADER = /^===[ \t]*(.+?)[ \t]*===[ \t]*$/
  SECTION_MARKER  = /^---[ \t]*SECTION[ \t]+(\d+)[ \t]*---[ \t]*$/

  class TranslationError < StandardError; end
  # A complete reply that can't be split into languages and sections.
  class MalformedReplyError < TranslationError; end
  class InvalidLocaleError < StandardError; end

  # @param route [Route]
  # @param source_locale [String, Symbol] the locale to translate from ('en', 'es', or 'pt')
  def initialize(route, source_locale: :en)
    @route         = route
    @source_locale = source_locale.to_s

    return if LOCALES.include?(@source_locale)

    raise InvalidLocaleError, "Invalid source locale '#{@source_locale}'. Must be one of: #{LOCALES.join(', ')}"
  end

  # Translates from the source locale into the other two and saves them back to the waypoints.
  # Always overwrites the target locales even if they already have content.
  #
  # @return [Boolean] true if translations were saved, false if no waypoint has source notes
  # @raise [TranslationError] if the API call fails or is cut off, or the reply is
  #   still malformed or too long after MAX_ATTEMPTS
  def translate
    waypoints = @route.waypoints.select { |wp| wp.notes&.dig(@source_locale).present? }

    if waypoints.empty?
      Rails.logger.info("[DayPlanTranslator] Route ##{@route.id}: skipped — no #{@source_locale} notes")
      return false
    end

    target_locales = LOCALES - [@source_locale]

    Rails.logger.info(
      "[DayPlanTranslator] Route ##{@route.id}: translating #{waypoints.size} sections " \
      "from #{@source_locale} into #{target_locales.join(', ')}"
    )

    save(waypoints, call_api(waypoints, target_locales))

    true
  end

  private

  def word_count(texts)
    texts.sum { |text| text.split.size }
  end

  def word_limit(waypoints)
    [word_count(waypoints.map { |wp| wp.notes[@source_locale] }), PAGE_WORDS].max
  end

  def over_limit?(sections, limit)
    word_count(sections.values) > limit + (limit * LEEWAY_PERCENT / 100)
  end

  def build_prompt(waypoints, target_locales, limit)
    target_descriptions = target_locales.map { |l| LANGUAGE_NAMES[l] }.join(' and ')
    source_language     = LANGUAGE_NAMES[@source_locale]
    source_text         = waypoints.map do |wp|
      "--- SECTION #{wp.id} ---\n#{wp.notes[@source_locale].strip}"
    end.join("\n\n")

    <<~PROMPT
      You are an editorial travel writer who works across English, Latin American Spanish, and Brazilian Portuguese, specialising in South American road trips. You know Brazil well (from Minas Gerais and the Estrada Real to the south), the Andean altiplano (Bolivia, Peru, Lake Titicaca), Argentina, Uruguay and Chile.

      Below is a day plan narrative written in #{source_language}. Produce #{target_descriptions} versions of it.

      ## Output format

      Return only the translations, with no preamble, commentary or notes. Start each translation with a line containing only its language name between triple equals signs (for example, === Español ===), followed by the translated text.

      The source is divided into sections, one per stop, in route order. Each section begins with a marker line such as --- SECTION 123 ---. In every translation, repeat each marker line exactly as written, on its own line and in the same order, followed by that section's text. Do not merge, split, drop or reorder sections, or move content between them. Nothing may come between a language line and its first marker: an opening paragraph that introduces the whole day still belongs under the marker it follows in the source.

      ## Translation philosophy

      This is not a word-for-word translation. The goal is natural, idiomatic prose that a native speaker would recognise as good writing in their own language. Re-express the content; do not convert it mechanically. Where the source uses a construction that would sound foreign or stilted if translated directly, find the equivalent that carries the same meaning and tone.

      Preserve the facts, the historical detail and the editorial judgement. Change phrasing, sentence structure and idiom as needed.

      ## Idioms and set phrases

      English travel writing uses idioms and metaphors that do not translate literally. Translate the idea, not the words. Find the construction a native writer would actually use, or rephrase as plain description if no clean equivalent exists.

      Examples of what NOT to do:

      - "on the waterfront" -> "na beira da água" is wrong. Use "à beira do rio", "no cais", "na orla" or the place name, depending on context. In Spanish, use "junto al río", "en la costanera" or similar.
      - "the distance feels both smaller and larger than that" -> "a distância se sente ao mesmo tempo menor e maior" is wrong; "sentir" used this way is an English calque. Rephrase, or cut the observation if it cannot be expressed naturally.
      - "it feels like..." -> never "parece que se sente", "se sente como" or "se siente como". Use "parece", "dá a sensação de", "da la impresión de", or restructure.
      - "worth the time" -> "vale a pena" (pt), "vale la pena" (es). Never "merece o tempo" / "merece el tiempo".
      - "stretch your legs" -> do not translate literally. Use "esticar as pernas" (pt) or "estirar las piernas" (es) only if the context fits; otherwise state the plain idea ("fazer uma pausa", "hacer una pausa").

      The test: would a native Brazilian or Latin American writer actually write this sentence? If not, rewrite it. When in doubt, simpler and more direct beats a clever construction that lands awkwardly.

      ## Style conventions to preserve

      **Place names**: Any name wrapped in __double underscores__ must stay wrapped in __double underscores__ in every translation. Keep Portuguese place names in their original form (__São Miguel das Missões__, __Três Passos__). In Spanish, use the established Spanish form only where one is in common use (__río Uruguay__ for __Rio Uruguai__), and keep the underscores either way. Never translate the names of churches, museums, parks or companies unless the source text itself translates them.

      **Cultural and ecological terms**: Terms such as restinga, arrudear, lajedo and similar local words stay in the original language. Add no gloss unless the source has one.

      **Prose only**: No bullet points, numbered lists or tables. Keep flowing paragraphs.

      **Markdown structure**: Preserve every markdown header at its original level (if the source uses ####, the translation uses ####), the blank lines between paragraphs, and any bold or italic formatting. Translate header text naturally, not word for word: "The Drive" might become "El camino" or "A estrada".

      **Tone**: Editorial, informed, specific, unhurried. Not enthusiastic or promotional. Do not use "breathtaking", "stunning", "pristine", "incredible", "impresionante" (in that sense), "deslumbrante", "incrível" or equivalents.

      **No personal pronouns, no reader address**: No "I", "we", "our", "the group", "travellers", "visitors" or equivalents (nosotros, viajeros, visitantes, nós, viajantes). Narrate the day directly. Do not address the reader as tú, usted, você or tu. Where the source gives an instruction ("Check the dam's releases"), use an impersonal form: "convém verificar" (pt), "conviene revisar" (es).

      **Times**: Where the source uses loose phrasing ("mid-morning", "early afternoon"), keep it loose. Spanish: "a media mañana", "a primera hora de la tarde", "al caer la tarde". Portuguese: "no meio da manhã", "no início da tarde", "ao fim da tarde". Exact clock times appear only for fixed schedules (ferries, opening hours, shows) and must use the 24-hour clock: Portuguese "8h", "16h", "20h30"; Spanish "8:00", "16:00", "20:30".

      **Numbers and dates**: Use the target-language convention for separators: 17,500 becomes 17.500 and 1,800 becomes 1.800; decimals use a comma. Translate day and month names (Thursday through Monday -> "de quinta a segunda" / "de jueves a lunes"; November through February -> "de novembro a fevereiro" / "de noviembre a febrero"), in lower case.

      **Measurements**: Spanish and Portuguese use metric only. If the source gives imperial equivalents in parentheses, drop them.

      **Historical context**: Translate historical and cultural detail accurately. Do not omit or compress facts. Names, dates, distances and figures must all survive. Add no information that is not in the source.

      ## Language register

      - Spanish: Latin American vocabulary and register, not Castilian. No vosotros.
      - Portuguese: Brazilian vocabulary, register and spelling, not European.
      - In both: adapt idioms, connectives and transitions so they read as native, not imported from English sentence structure.

      ## Length: hard ceiling

      Each translation must NOT exceed #{limit} words, because the day plan has to fit on one page. Spanish and Portuguese naturally run longer than English, so tighten as you write. Aim for 3-5% under that limit to leave a margin.

      The ceiling applies to the total across all sections, not to each one: a section may run longer if others are tighter.

      Tighten through sentence construction, never by cutting facts, names, dates, distances or context:

      - Merge sentences that share a subject or a cause-and-effect link.
      - Cut secondary clauses that restate something already established.
      - Drop softening phrases ("cabe destacar que", "vale mencionar", "cabe señalar que") and state the fact directly.
      - Prefer the shorter of two equally natural synonyms.
      - Cut adjectives and adverbs that add tone but no information; keep those that carry content.
      - Use impersonal or participial constructions in place of relative clauses where natural.

      Do not show any counting or revision in the output.

      ## Source text (#{source_language})

      #{source_text}
    PROMPT
  end

  # @return [Hash{String => Hash{Integer => String}}] locale => waypoint id => text,
  #   each locale within the word limit
  def call_api(waypoints, target_locales)
    limit = word_limit(waypoints)
    messages = [{ role: 'user', content: build_prompt(waypoints, target_locales, limit) }]
    translations = {}
    pending = target_locales
    failure = nil

    MAX_ATTEMPTS.times do |attempt|
      response = post_message(messages)
      translations.merge!(parse_response(response, pending, waypoints.map(&:id), settled: translations.keys - pending))
      log_word_counts(attempt, limit, translations)

      pending = pending.select { |locale| over_limit?(translations[locale], limit) }
      return translations if pending.empty?

      failure = too_long_error(limit, translations.slice(*pending))
      messages += follow_up(response, shorten_message(waypoints, translations.slice(*pending), limit))
    rescue MalformedReplyError => e
      failure = e
      messages += follow_up(response, reformat_message(e, pending))
    end

    raise failure
  end

  # The reply goes back as it came, followed by what was wrong with it.
  def follow_up(response, correction)
    [{ role: 'assistant', content: response[:content] }, { role: 'user', content: correction }]
  end

  def too_long_error(limit, too_long)
    TranslationError.new(
      "Still longer than the #{limit}-word limit after #{MAX_ATTEMPTS} attempts: #{word_counts(too_long)}"
    )
  end

  def reformat_message(error, locales)
    <<~MESSAGE
      That reply could not be used: #{error.message}

      Reply again with #{locales.map { |l| LANGUAGE_NAMES[l] }.join(' and ')}, complete: each "=== Language ===" line, then straight away the first section marker. Every line of text goes under the marker it follows in the source, including an opening paragraph that introduces the whole day. Repeat every marker, in order, and add nothing else.
    MESSAGE
  end

  def word_counts(translations)
    translations.map { |locale, sections| "#{locale} #{word_count(sections.values)} words" }.join(', ')
  end

  def log_word_counts(attempt, limit, translations)
    Rails.logger.info(
      "[DayPlanTranslator] Route ##{@route.id}: attempt #{attempt + 1}, limit #{limit} words, " \
      "#{word_counts(translations)}"
    )
  end

  # Asks again for just the languages that ran long, saying where the words are.
  def shorten_message(waypoints, too_long, limit)
    languages = too_long.map do |locale, sections|
      total = word_count(sections.values)
      by_section = waypoints.map do |wp|
        "section #{wp.id}: #{word_count([wp.notes[@source_locale]])} -> #{word_count([sections.fetch(wp.id)])}"
      end

      "- #{LANGUAGE_NAMES[locale]}: #{total} words, #{total - limit} more than allowed. " \
        "Words by section, source -> yours: #{by_section.join('; ')}."
    end

    <<~MESSAGE
      These translations are longer than the limit of #{limit} words:

      #{languages.join("\n")}

      Shorten them as described under "Length: hard ceiling", aiming for about #{(limit * RETRY_TARGET).floor} words each and keeping every fact, name, date and figure. Reply with only these languages, complete, in the same format: each "=== Language ===" line followed by every section marker and its text.
    MESSAGE
  end

  def post_message(messages)
    request = Net::HTTP::Post.new(API_URL)
    request['Content-Type']      = 'application/json'
    request['x-api-key']         = ENV.fetch('ANTHROPIC_API_KEY')
    request['anthropic-version'] = '2023-06-01'

    request.body = {
      model: MODEL,
      max_tokens: MAX_TOKENS,
      output_config: { effort: EFFORT },
      messages: messages
    }.to_json

    http = Net::HTTP.new(API_URL.host, API_URL.port)
    http.use_ssl = true
    http.read_timeout = READ_TIMEOUT
    http.verify_mode = OpenSSL::SSL::VERIFY_NONE if Rails.env.development?

    response = http.request(request)

    unless response.is_a?(Net::HTTPSuccess)
      raise TranslationError,
            "Anthropic API returned HTTP #{response.code}: #{response.body.truncate(500)}"
    end

    JSON.parse(response.body, symbolize_names: true)
  end

  # @param settled [Array<String>] locales that already fit, ignored if sent again
  def parse_response(response, target_locales, waypoint_ids, settled: [])
    # A reply cut off at max_tokens still has valid headers, so without this
    # check a truncated translation would be saved as if it were complete.
    unless response[:stop_reason] == 'end_turn'
      raise TranslationError, "Incomplete response from Anthropic API (stop_reason: #{response[:stop_reason].inspect})"
    end

    # A reply can open with blocks that aren't text, such as the model's thinking.
    content = Array(response[:content]).select { |block| block[:type] == 'text' }.pluck(:text).join
    raise TranslationError, 'Empty response from Anthropic API' if content.blank?

    parse_languages(content, target_locales, settled).to_h do |locale, body|
      [locale, parse_sections(body, locale, waypoint_ids)]
    end
  rescue TranslationError
    # The error only names what is missing; the reply shows why, and it is gone
    # once this raises.
    Rails.logger.error("[DayPlanTranslator] Route ##{@route.id}: rejected reply:\n#{content}") if content.present?
    raise
  end

  # @return [Hash{String => String}] each language's block keyed by locale
  def parse_languages(content, target_locales, settled)
    preamble, *parts = content.gsub("\r\n", "\n").split(LANGUAGE_HEADER, -1)

    if preamble.present?
      raise MalformedReplyError, "Unexpected text before the first language header: #{preamble.truncate(200).inspect}"
    end

    result = parts.each_slice(2).with_object({}) do |(header, body), sections|
      locale = locale_for_header(header)
      raise MalformedReplyError, "Duplicate section for locale '#{locale}'" if sections.key?(locale)
      raise MalformedReplyError, "Empty translation for locale '#{locale}'" if body.blank?

      sections[locale] = body.strip
    end

    # Asked to shorten one language, the model sometimes repeats the others too.
    result = result.except(*settled)
    return result if result.keys.sort == target_locales.sort

    raise MalformedReplyError,
          "Expected sections for #{target_locales.inspect}, got #{result.keys.inspect}"
  end

  # The ids must match exactly, order included: a lost or renumbered marker would
  # put one stop's text on another.
  #
  # @return [Hash{Integer => String}] translated markdown keyed by waypoint id
  def parse_sections(body, locale, waypoint_ids)
    preamble, *parts = body.split(SECTION_MARKER, -1)

    if preamble.present?
      raise MalformedReplyError,
            "Unexpected text before the first section of '#{locale}': #{preamble.strip.truncate(200).inspect}"
    end

    sections = parts.each_slice(2).map { |id, text| [id.to_i, text.strip] }
    found_ids = sections.map(&:first)

    unless found_ids == waypoint_ids
      raise MalformedReplyError,
            "Expected sections #{waypoint_ids.inspect} for '#{locale}', got #{found_ids.inspect}"
    end

    empty_id, = sections.find { |_, text| text.empty? }
    raise MalformedReplyError, "Empty section #{empty_id} for '#{locale}'" if empty_id

    sections.to_h
  end

  def locale_for_header(header)
    # Drops a regional qualifier, as in "Português (Brasil)"
    name = header.sub(/\s*\(.*\)\z/, '').downcase

    HEADER_NAMES.find { |_, names| names.include?(name) }&.first ||
      raise(MalformedReplyError, "Unrecognised language header: #{header.inspect}")
  end

  # @param translations [Hash{String => Hash{Integer => String}}] locale => waypoint id => text
  def save(waypoints, translations)
    Waypoint.transaction do
      waypoints.each do |wp|
        translated = translations.transform_values { |sections| sections.fetch(wp.id) }
        wp.update!(notes: wp.notes.merge(translated))
      end
    end
  end
end
