# frozen_string_literal: true

require 'net/http'

class Overpass
  # The one place that talks to the public Overpass API. Callers write their own
  # Overpass QL (with [out:json]) and decide what a failure means to them.
  class Client
    class Error < StandardError; end
    # Rate limited or overloaded: the same query may work later.
    class BusyError < Error; end

    API_URL = URI('https://overpass-api.de/api/interpreter').freeze
    # overpass-api.de answers 406 to library default agents such as "Ruby".
    HEADERS = {
      'Accept' => 'application/json',
      'Content-Type' => 'application/x-www-form-urlencoded',
      'User-Agent' => 'trip-planner/1.0'
    }.freeze
    OPEN_TIMEOUT = 15
    READ_TIMEOUT = 120
    BUSY_CODES = %w[429 502 504].freeze
    # Seconds to wait before each retry of a busy server.
    RETRY_DELAYS = [15, 30].freeze
    NETWORK_ERRORS = [IOError, SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError].freeze

    def initialize(read_timeout: READ_TIMEOUT)
      @read_timeout = read_timeout
    end

    # @return [Hash] the decoded response, with string keys
    # @raise [Error] on any failure, including a BusyError that outlasts the retries
    def query(overpass_ql)
      delays = RETRY_DELAYS.dup

      begin
        attempt(overpass_ql)
      rescue BusyError => e
        delay = delays.shift
        raise unless delay

        Rails.logger.warn("[Overpass] #{e.message.lines.first.strip}. Retrying in #{delay}s...")
        sleep(delay)
        retry
      end
    end

    private

    attr_reader :read_timeout

    def attempt(overpass_ql)
      response = post(overpass_ql)
      # Net::HTTP hands back binary strings; Overpass always sends UTF-8.
      body = response.body.to_s.dup.force_encoding(Encoding::UTF_8)

      unless response.code == '200'
        error_class = BUSY_CODES.include?(response.code) ? BusyError : Error
        raise error_class, "Overpass returned HTTP #{response.code}: #{excerpt(body)}"
      end

      decode(body)
    rescue *NETWORK_ERRORS => e
      raise Error, "Overpass request failed: #{e.class}: #{e.message}"
    end

    def post(overpass_ql)
      options = { use_ssl: true, open_timeout: OPEN_TIMEOUT, read_timeout: read_timeout }

      Net::HTTP.start(API_URL.host, API_URL.port, **options) do |http|
        http.post(API_URL.path, URI.encode_www_form(data: overpass_ql), HEADERS)
      end
    end

    def decode(body)
      data = JSON.parse(body)
      # A query that times out or runs out of memory still answers 200, with
      # partial results and a "remark" saying so.
      remark = data['remark'].to_s
      raise Error, "Overpass query failed: #{remark}" if remark.include?('runtime error')

      data
    rescue JSON::ParserError
      raise Error, "Overpass returned something other than JSON: #{excerpt(body)}"
    end

    def excerpt(body)
      body.scrub.strip.truncate(500)
    end
  end
end
