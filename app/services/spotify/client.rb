# frozen_string_literal: true

module Spotify
  # The few Spotify calls we make, over plain Net::HTTP. Authorization code flow:
  # the client secret and the tokens never leave the server.
  class Client
    class Error < StandardError; end
    # The sign-in is gone (expired, revoked or replaced). Only signing in again helps.
    class InvalidGrant < Error; end
    class Unauthorized < Error; end
    class Forbidden < Error; end
    # Nothing is playing or recently paused, so there is no queue to add to.
    class NoActiveDevice < Error; end

    # Too many requests: nothing may be asked before retry_after has passed.
    class RateLimited < Error
      attr_reader :retry_after

      def initialize(retry_after)
        @retry_after = retry_after
        super("Spotify asked us to wait #{retry_after.inspect}")
      end
    end

    Tokens = Data.define(:access_token, :refresh_token, :expires_in)

    AUTHORIZE_URL = 'https://accounts.spotify.com/authorize'
    TOKEN_URL = URI('https://accounts.spotify.com/api/token')
    CURRENTLY_PLAYING_URL = URI('https://api.spotify.com/v1/me/player/currently-playing?additional_types=episode')
    SEARCH_URL = 'https://api.spotify.com/v1/search'
    QUEUE_URL = URI('https://api.spotify.com/v1/me/player/queue')
    # Changing this means signing in again: a refresh never adds permissions.
    SCOPE = 'user-read-currently-playing user-read-playback-state user-modify-playback-state'
    # The most a search may ask for.
    SEARCH_LIMIT = 10
    # Used when a 429 comes without a Retry-After header.
    DEFAULT_RETRY_AFTER = 5.minutes

    class << self
      def configured?
        ENV['SPOTIFY_CLIENT_ID'].present? && ENV['SPOTIFY_CLIENT_SECRET'].present?
      end

      def authorize_url(redirect_uri:, state:)
        query = { client_id: ENV.fetch('SPOTIFY_CLIENT_ID'), response_type: 'code', scope: SCOPE,
                  redirect_uri: redirect_uri, state: state }
        "#{AUTHORIZE_URL}?#{query.to_query}"
      end

      def exchange(code:, redirect_uri:)
        token_request(grant_type: 'authorization_code', code: code, redirect_uri: redirect_uri)
      end

      def refresh(refresh_token)
        token_request(grant_type: 'refresh_token', refresh_token: refresh_token)
      end

      # @return [Hash, nil] nil when Spotify has nothing to report (204)
      def currently_playing(access_token)
        response = authorized(Net::HTTP::Get, CURRENTLY_PLAYING_URL, access_token)
        return if response.is_a?(Net::HTTPNoContent)

        fail_with(response) unless response.is_a?(Net::HTTPOK)
        JSON.parse(response.body)
      end

      # @return [Array<Hash>] matching tracks
      def search(access_token, query)
        uri = URI("#{SEARCH_URL}?#{{ q: query, type: 'track', limit: SEARCH_LIMIT }.to_query}")
        response = authorized(Net::HTTP::Get, uri, access_token)
        fail_with(response) unless response.is_a?(Net::HTTPOK)

        JSON.parse(response.body).fetch('tracks').fetch('items')
      end

      # @return [Hash] 'currently_playing', and 'queue': what plays next, soonest first
      def current_queue(access_token)
        response = authorized(Net::HTTP::Get, QUEUE_URL, access_token)
        return { 'queue' => [] } if response.is_a?(Net::HTTPNoContent)

        fail_with(response) unless response.is_a?(Net::HTTPOK)
        JSON.parse(response.body)
      end

      def add_to_queue(access_token, track_uri)
        uri = URI("#{QUEUE_URL}?#{{ uri: track_uri }.to_query}")
        # An empty body, so that a Content-Length is sent.
        response = authorized(Net::HTTP::Post, uri, access_token, body: '')
        return if response.is_a?(Net::HTTPSuccess)
        raise NoActiveDevice, 'No active Spotify device' if response.is_a?(Net::HTTPNotFound)

        fail_with(response)
      end

      private

      def token_request(params)
        request = Net::HTTP::Post.new(TOKEN_URL)
        request.basic_auth(ENV.fetch('SPOTIFY_CLIENT_ID'), ENV.fetch('SPOTIFY_CLIENT_SECRET'))
        request.set_form_data(params)
        response = perform(TOKEN_URL, request)
        fail_with(response) unless response.is_a?(Net::HTTPOK)

        body = JSON.parse(response.body)
        Tokens.new(access_token: body.fetch('access_token'), refresh_token: body['refresh_token'],
                   expires_in: body.fetch('expires_in'))
      end

      def authorized(verb, uri, access_token, body: nil)
        uri = URI(uri.to_s)
        request = verb.new(uri)
        request['Authorization'] = "Bearer #{access_token}"
        request.body = body
        perform(uri, request)
      end

      def perform(uri, request)
        Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 3, read_timeout: 5) do |http|
          http.request(request)
        end
      end

      # The error code only: a response body must never put a token in the log.
      def fail_with(response)
        if response.is_a?(Net::HTTPTooManyRequests)
          seconds = response['Retry-After'].to_i
          raise RateLimited, seconds.positive? ? seconds.seconds : DEFAULT_RETRY_AFTER
        end

        code = error_code(response)
        raise InvalidGrant, 'Spotify says the sign-in is no longer valid' if code == 'invalid_grant'

        raise error_class(response), "Spotify answered #{response.code} #{code}".strip
      end

      def error_class(response)
        case response
        when Net::HTTPUnauthorized then Unauthorized
        when Net::HTTPForbidden then Forbidden
        else Error
        end
      end

      def error_code(response)
        error = JSON.parse(response.body.to_s)['error']
        error.is_a?(Hash) ? error['message'] : error
      rescue JSON::ParserError
        nil # The status code alone still names the failure.
      end
    end
  end
end
