# frozen_string_literal: true

require 'test_helper'

class SpotifyNowPlayingTest < ActiveSupport::TestCase
  include SpotifyHelpers

  test 'asks Spotify once per interval however often it is called' do
    connect_spotify

    with_memory_cache do
      with_spotify(playing_payload) do |calls|
        tracks = Array.new(5) { Spotify::NowPlaying.current }

        assert_equal ['access'], calls
        assert_equal ['Estrada'] * 5, tracks.map(&:title)
        assert_equal 'Almir, Renato', tracks.first.subtitle
        assert_equal 'https://i.scdn.co/medium', tracks.first.art_url

        travel 31.seconds
        Spotify::NowPlaying.current
        assert_equal 2, calls.size
      end
    end
  end

  test 'shows nothing when paused, and drops a song that has ended' do
    connect_spotify

    with_memory_cache do
      with_spotify(playing_payload(is_playing: false)) { assert_nil Spotify::NowPlaying.current }

      travel 31.seconds
      with_spotify(playing_payload(progress_ms: 199_000)) { assert Spotify::NowPlaying.current }
      # Between checks, long after the song's last second.
      SpotifyConnection.current.update!(next_check_at: 10.minutes.from_now)
      travel 40.seconds
      assert_nil Spotify::NowPlaying.current
    end
  end

  test 'refreshes an expired access token and keeps the rotated refresh token' do
    connect_spotify(access_token_expires_at: 1.minute.ago)
    refreshed = Spotify::Client::Tokens.new(access_token: 'new access', refresh_token: 'new refresh', expires_in: 3600)

    with_class_method(Spotify::Client, :refresh, ->(_) { refreshed }) do
      with_spotify(nil) do |calls|
        Spotify::NowPlaying.current
        assert_equal ['new access'], calls
      end
    end
    stored = SpotifyConnection.current.refresh_token_ciphertext
    assert_not_includes stored, 'new refresh'
    assert_equal 'new refresh', SpotifyConnection.encryptor.decrypt_and_verify(stored)
  end

  test 'an ended sign-in stops the checks until someone signs in again' do
    connect_spotify(access_token_expires_at: 1.minute.ago)
    refreshes = 0
    refuse = lambda do |_|
      refreshes += 1
      raise Spotify::Client::InvalidGrant, 'expired'
    end

    with_class_method(Spotify::Client, :refresh, refuse) do
      assert_nil Spotify::NowPlaying.current
      travel 1.hour
      assert_nil Spotify::NowPlaying.current
    end
    assert_equal 1, refreshes
    assert SpotifyConnection.current.needs_reauthorization?
  end

  test 'waits as long as Spotify asks after a rate limit' do
    connect_spotify

    with_spotify(-> { raise Spotify::Client::RateLimited, 10.minutes }) do |calls|
      Spotify::NowPlaying.current
      travel 5.minutes
      Spotify::NowPlaying.current
      assert_equal 1, calls.size
    end
  end
end
