# frozen_string_literal: true

require 'test_helper'

# Followers putting songs into the car's Spotify queue.
class FollowSongsTest < ActionDispatch::IntegrationTest
  include SpotifyHelpers

  # What the fake Spotify says is playing and queued: nothing, unless a test says so.
  setup do
    cookies[:locale] = 'en'
    @player = { 'queue' => [] }
    @current_queue = Spotify::Client.method(:current_queue)
    test = self
    Spotify::Client.define_singleton_method(:current_queue) { |_| test.player }
  end

  teardown { Spotify::Client.define_singleton_method(:current_queue, @current_queue) }

  attr_reader :player

  test 'a follower searches and adds a song to the queue without approval' do
    sign_in users(:watcher)
    connect_spotify
    found = [track_item('Romaria').merge('uri' => 'spotify:track:abc')]
    queued = []

    get follow_path
    assert_select 'turbo-frame#songs input[name=q]'

    with_class_method(Spotify::Client, :search, ->(_, _) { found }) { get follow_songs_path(q: 'romaria') }
    assert_select '.songs-list li', /Romaria/
    assert_select 'form[action=?] input[name=uri][value=?]', follow_queue_path, 'spotify:track:abc'

    with_class_method(Spotify::Client, :add_to_queue, ->(_, uri) { queued << uri }) do
      post follow_queue_path, params: { uri: 'spotify:track:abc', title: 'Romaria', q: 'romaria' }
    end
    assert_equal ['spotify:track:abc'], queued
    # The search closes: no results left, an empty box.
    assert_redirected_to follow_songs_path
    follow_redirect!
    assert_select '.songs-message', 'Added to the queue: Romaria'
    assert_select '.songs-list', 0
    assert_select 'input[name=q][value]', 0
  end

  test 'adding a song brings the next check forward, but not past a rate limit' do
    sign_in users(:watcher)
    connection = connect_spotify(next_check_at: 20.seconds.from_now)
    add = -> { post follow_queue_path, params: { uri: 'spotify:track:abc' } }

    with_class_method(Spotify::Client, :add_to_queue, ->(_, _) {}) do
      add.call
      assert_operator connection.reload.next_check_at, :<=, 2.seconds.from_now

      connection.postpone_checks!(10.minutes)
      add.call
      assert_operator connection.reload.next_check_at, :>, 9.minutes.from_now
    end
  end

  test 'a song that is playing or already queued is not added again' do
    sign_in users(:watcher)
    connect_spotify
    @player = { 'currently_playing' => track_item('Estrada').merge('uri' => 'spotify:track:now'),
                'queue' => [track_item('Romaria').merge('uri' => 'spotify:track:abc')] }
    queued = []

    with_class_method(Spotify::Client, :add_to_queue, ->(_, uri) { queued << uri }) do
      # The same release, the song now playing, and the queued song from another album.
      [{ uri: 'spotify:track:abc' }, { uri: 'spotify:track:now' },
       { uri: 'spotify:track:other', title: 'Romaria', credit: 'Almir, Renato' }].each do |song|
        post follow_queue_path, params: song
        assert_equal 'That song is already playing or in the queue.', flash[:alert]
      end
      post follow_queue_path, params: { uri: 'spotify:track:new', title: 'Romaria', credit: 'Someone else' }
    end

    assert_equal ['spotify:track:new'], queued
  end

  test 'each follower can add only a few songs at a time' do
    sign_in users(:watcher)
    connect_spotify
    queued = []

    with_memory_cache do
      with_class_method(Spotify::Client, :add_to_queue, ->(_, uri) { queued << uri }) do
        7.times { post follow_queue_path, params: { uri: 'spotify:track:abc' } }
      end
    end

    assert_equal 5, queued.size
    assert_response :too_many_requests
    assert_select '.songs-message.is-alert', /Wait a few minutes/
  end

  test 'only tracks can be queued, and a silent car is explained' do
    sign_in users(:watcher)
    connect_spotify

    post follow_queue_path, params: { uri: 'spotify:playlist:abc' }
    assert_response :unprocessable_content

    nothing_playing = ->(_, _) { raise Spotify::Client::NoActiveDevice, 'none' }
    with_class_method(Spotify::Client, :add_to_queue, nothing_playing) do
      post follow_queue_path, params: { uri: 'spotify:track:abc' }
    end
    assert_match(/Nothing is playing/, flash[:alert])
  end

  test 'strangers cannot queue, and the box is hidden without a sign-in' do
    post follow_queue_path, params: { uri: 'spotify:track:abc' }
    assert_redirected_to new_user_session_path

    sign_in users(:watcher)
    get follow_path
    assert_select 'turbo-frame#songs', 0
  end
end
