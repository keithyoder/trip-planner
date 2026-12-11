# frozen_string_literal: true

require 'test_helper'

class NowPlayingTest < ActionDispatch::IntegrationTest
  include SpotifyHelpers

  setup { cookies[:locale] = 'en' }

  test 'a viewer gets the song, with its attribution and link' do
    sign_in users(:watcher)
    connect_spotify

    with_memory_cache do
      with_spotify(playing_payload) { get follow_now_playing_path }
    end

    assert_response :success
    assert_select '.now-playing-label', 'Now playing on Spotify'
    assert_select '.now-playing-title', 'Estrada'
    assert_select 'a[href=?]', 'https://open.spotify.com/track/abc', /Listen on Spotify/
    assert_not_includes response.body, '<html'
  end

  test 'answers with no content when nothing is connected, and refuses strangers' do
    get follow_now_playing_path, xhr: true
    assert_response :unauthorized

    sign_in users(:watcher)
    get follow_now_playing_path
    assert_response :no_content
  end

  test 'the follow page loads the script that asks for it' do
    sign_in users(:watcher)
    get follow_path

    assert_select '[data-controller=now-playing][data-now-playing-url-value=?]', follow_now_playing_path
    assert_select 'script[src*=application]'
  end

  test 'viewers cannot reach the Spotify sign-in' do
    sign_in users(:watcher)

    get spotify_connection_path
    assert_redirected_to follow_path
    post spotify_connection_path
    assert_redirected_to follow_path
  end

  test 'an admin signs in, and a reply that did not start here is refused' do
    sign_in users(:keith)
    tokens = Spotify::Client::Tokens.new(access_token: 'a', refresh_token: 'r', expires_in: 3600)
    previous = ENV.fetch('SPOTIFY_CLIENT_ID', nil)
    ENV['SPOTIFY_CLIENT_ID'] = 'client-id'

    post spotify_connection_path
    state = Rack::Utils.parse_query(URI(response.location).query).fetch('state')
    assert_equal 'accounts.spotify.com', URI(response.location).host

    with_class_method(Spotify::Client, :exchange, ->(**) { tokens }) do
      get spotify_callback_path(code: 'c', state: 'forged')
      assert_nil SpotifyConnection.current

      post spotify_connection_path
      state = Rack::Utils.parse_query(URI(response.location).query).fetch('state')
      get spotify_callback_path(code: 'c', state: state)
    end

    assert SpotifyConnection.current
    follow_redirect!
    assert_select '.alert-success', 'Spotify is connected.'
  ensure
    ENV['SPOTIFY_CLIENT_ID'] = previous
  end

  test 'admin pages warn when the sign-in has ended' do
    sign_in users(:keith)
    connect_spotify(needs_reauthorization: true)

    get trips_path
    assert_select 'a.alert-link[href=?]', spotify_connection_path
    get spotify_connection_path
    assert_response :success
  end
end
