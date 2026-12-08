# frozen_string_literal: true

require 'net/http'
require 'json'

module Matching
  # Valhalla's map matching (`trace_route`): a list of GPS points in, the route that
  # follows the road network out. The server is VALHALLA_URL. The public demo at
  # https://valhalla1.openstreetmap.de is fine for trying things out, but it has fair-use
  # rate limits and is not meant for production, hence the pause between requests.
  class ValhallaClient
    ENDPOINT = '/trace_route'
    OPEN_TIMEOUT = 10
    READ_TIMEOUT = 60
    # The user agent is a generic name: the points we send are our location, so nothing
    # identifying goes with them.
    HEADERS = { 'Content-Type' => 'application/json', 'User-Agent' => 'map-matching' }.freeze

    # @param request_interval [Numeric] seconds to leave between two requests
    # @param transport [#call, nil] given (uri, json_body), returns [status_code, body];
    #   for tests. Defaults to a real HTTP POST.
    def initialize(base_url: ENV.fetch('VALHALLA_URL'), request_interval: 1.0, transport: nil)
      @base_url = base_url.chomp('/')
      @request_interval = request_interval
      @transport = transport || method(:post)
      @last_request_at = nil
    end

    # @param points [Array<Array(Float, Float)>] [lat, lon] pairs, in driving order
    # @param costing [String] 'auto', 'pedestrian' or 'bicycle'
    # @return [Array<Array(Float, Float)>] the matched route as [lat, lon] pairs
    def trace_route(points, costing:)
      pause_between_requests
      body = { shape: points.map { |lat, lon| { lat: lat, lon: lon } }, costing: costing, shape_match: 'map_snap' }
      status, response = @transport.call(URI("#{@base_url}#{ENDPOINT}"), body.to_json)
      if status != 200
        raise Error, "Valhalla answered HTTP #{status} for #{points.size} points: #{response.to_s[0, 300]}"
      end

      shape_of(response)
    end

    private

    def shape_of(response)
      legs = JSON.parse(response).dig('trip', 'legs')
      raise Error, "Valhalla's answer has no route legs: #{response.to_s[0, 300]}" if legs.blank?

      legs.flat_map { |leg| Polyline.decode(leg.fetch('shape')) }
    end

    def pause_between_requests
      wait = @last_request_at ? @request_interval - (Time.current - @last_request_at) : 0
      sleep(wait) if wait.positive?
      @last_request_at = Time.current
    end

    def post(uri, json)
      response = connection(uri).post(uri.request_uri, json, HEADERS)
      [response.code.to_i, response.body]
    rescue SystemCallError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError => e
      raise Error, "Could not reach Valhalla at #{uri.host}: #{e.class}: #{e.message}"
    end

    def connection(uri)
      Net::HTTP.new(uri.host, uri.port).tap do |http|
        http.use_ssl = uri.scheme == 'https'
        http.open_timeout = OPEN_TIMEOUT
        http.read_timeout = READ_TIMEOUT
      end
    end
  end
end
