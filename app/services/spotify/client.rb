# frozen_string_literal: true

module Spotify
  # The few Spotify calls we make, over plain Net::HTTP. Authorization code flow:
  # the client secret and the tokens never leave the server.
  class Client
    class Error < StandardError; end
    # The sign-in is gone (expired, revoked or replaced). Only signing in again helps.
    class InvalidGrant < Error; end
    class Unauthorized < Error; end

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
    SCOPE = 'user-read-currently-playing'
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
        request = Net::HTTP::Get.new(CURRENTLY_PLAYING_URL)
        request['Authorization'] = "Bearer #{access_token}"
        response = perform(CURRENTLY_PLAYING_URL, request)

        case response
        when Net::HTTPNoContent then nil
        when Net::HTTPOK then JSON.parse(response.body)
        when Net::HTTPUnauthorized then raise Unauthorized, 'Spotify rejected the access token'
        else fail_with(response)
        end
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

        raise Error, "Spotify answered #{response.code} #{code}".strip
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
