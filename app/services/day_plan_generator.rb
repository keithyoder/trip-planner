# frozen_string_literal: true

# app/services/day_plan_generator.rb
#
# Generates a multi-language day plan narrative for a route by combining
# waypoint notes, route metadata, and solar information into a structured
# prompt sent to the Anthropic API.
#
# The API is asked to return a JSON object with keys 'en', 'es', 'pt',
# each containing a markdown-formatted day plan narrative.
#
# == Usage
#
#   generator = DayPlanGenerator.new(route)
#   result = generator.generate
#   # => { 'en' => '# Day Plan...', 'es' => '# Plan del Día...', 'pt' => '# Plano do Dia...' }
#
class DayPlanGenerator
  MODEL = 'claude-haiku-4-5-20251001'
  MAX_TOKENS = 8192
  API_URL = URI('https://api.anthropic.com/v1/messages').freeze

  class GenerationError < StandardError; end

  def initialize(route)
    @route = route
  end

  def generate
    prompt = build_prompt
    response = call_api(prompt)
    parse_response(response)
  end

  private

  def build_prompt
    <<~PROMPT
      You are writing a day plan for a road trip through South America.

      Generate a day plan for the following route in English, Spanish, and Portuguese.
      Write without any personal pronouns — no "I", "we", "our", "the group", or "travelers".
      Describe places, stops, and what happens there directly, as if narrating the day itself.

      The tone should be engaged and specific — not dry, but not promotional either. Avoid
      words like "breathtaking", "stunning", "pristine", "incredible", or similar travel-brochure
      language. Instead, add commentary that comes from knowing the place well: historical
      context, local character, what makes a stop worth the time, practical observations.

      Use the waypoint notes as the core content and expand on them. Use markdown formatting
      with headers and paragraphs.

      ## Route Information

      Route: #{@route.waypoint_start.name} → #{@route.waypoint_end.name}
      Date: #{@route.route_sequence&.date&.strftime('%A, %B %d, %Y')}
      Distance: #{@route.route_sequence&.distance}
      Driving time: #{format_duration(@route.route_sequence&.driving_duration)}
      Departure (sunrise): #{@route.waypoint_start.solar_position(@route.route_sequence&.date)&.sunrise&.strftime('%H:%M')}
      Sunset: #{@route.waypoint_end.solar_position(@route.route_sequence&.date)&.sunset&.strftime('%H:%M')}

      ## Waypoints

      #{waypoints_text}

      ## Instructions

      Return ONLY a valid JSON object with exactly three keys: "en", "es", "pt".
      Each value should be a markdown string containing the day plan in that language.
      Do not include any text before or after the JSON object.
      Do not wrap the JSON in markdown code fences.

      Example structure:
      {"en": "# Day Plan: ...\n\n...", "es": "# Plan del Día: ...\n\n...", "pt": "# Plano do Dia: ...\n\n..."}
    PROMPT
  end

  # Load waypoints for this route with boundaries (no geom) eager loaded,
  # avoiding N+1 queries from formatted_toll -> country -> boundaries.
  def route_waypoints
    @route_waypoints ||= begin
      waypoints = @route.waypoints.order(:sequence).to_a
      ActiveRecord::Associations::Preloader.new(
        records: waypoints,
        associations: :boundaries,
        scope: Boundary.without_geom
      ).call
      waypoints
    end
  end

  def waypoints_text
    route_waypoints.map do |waypoint|
      lines = []
      lines << "### #{waypoint.name} (#{waypoint.waypoint_type.to_s.titleize})"
      if waypoint.notes.present?
        waypoint.notes.each do |locale, content|
          next if content.blank?

          lines << "Notes (#{locale.upcase}): #{content}"
        end
      end

      lines.join("\n")
    end.join("\n\n")
  end

  def call_api(prompt)
    request = Net::HTTP::Post.new(API_URL)
    request['Content-Type'] = 'application/json'
    request['x-api-key'] = ENV.fetch('ANTHROPIC_API_KEY')
    request['anthropic-version'] = '2023-06-01'

    request.body = {
      model: MODEL,
      max_tokens: MAX_TOKENS,
      messages: [
        { role: 'user', content: prompt }
      ]
    }.to_json

    http = Net::HTTP.new(API_URL.host, API_URL.port)
    http.use_ssl = true
    http.verify_mode = OpenSSL::SSL::VERIFY_NONE if Rails.env.development?

    response = http.request(request)

    unless response.is_a?(Net::HTTPSuccess)
      raise GenerationError, "Anthropic API returned HTTP #{response.code}: #{response.body.truncate(500)}"
    end

    JSON.parse(response.body, symbolize_names: true)
  end

  def parse_response(response)
    content = response.dig(:content, 0, :text)
    raise GenerationError, 'Empty response from Anthropic API' if content.blank?

    # Strip markdown code fences if the model wrapped the JSON despite instructions
    content = content.gsub(/\A```(?:json)?\n?/, '').gsub(/\n?```\z/, '').strip

    result = JSON.parse(content)

    unless result.key?('en') && result.key?('es') && result.key?('pt')
      raise GenerationError, "Response missing required language keys: #{result.keys.inspect}"
    end

    result
  rescue JSON::ParserError => e
    raise GenerationError, "Failed to parse API response as JSON: #{e.message}"
  end

  def format_duration(duration)
    return nil unless duration

    total_seconds = duration.to_i
    hours = total_seconds / 3600
    minutes = (total_seconds % 3600) / 60

    if hours.positive? && minutes.positive?
      "#{hours}h #{minutes}m"
    elsif hours.positive?
      "#{hours}h"
    else
      "#{minutes}m"
    end
  end
end
