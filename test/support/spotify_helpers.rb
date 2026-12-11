# frozen_string_literal: true

# A connected account and canned Spotify answers; no test reaches Spotify.
module SpotifyHelpers
  include ClassMethodStubbing

  def connect_spotify(**attributes)
    SpotifyConnection.connect!(Spotify::Client::Tokens.new(access_token: 'access', refresh_token: 'refresh',
                                                           expires_in: 3600))
                     .tap { |connection| connection.update!(attributes) if attributes.any? }
  end

  def playing_payload(title: 'Estrada', progress_ms: 1000, is_playing: true)
    {
      'is_playing' => is_playing, 'progress_ms' => progress_ms,
      'item' => track_item(title)
    }
  end

  def track_item(title)
    images = { 'large' => 640, 'medium' => 300, 'small' => 64 }
    {
      'type' => 'track', 'name' => title, 'duration_ms' => 200_000,
      'artists' => [{ 'name' => 'Almir' }, { 'name' => 'Renato' }],
      'external_urls' => { 'spotify' => 'https://open.spotify.com/track/abc' },
      'album' => { 'images' => images.map { |name, width| { 'url' => "https://i.scdn.co/#{name}", 'width' => width } } }
    }
  end

  # Replaces Spotify's answer for the block and counts how often it was asked.
  def with_spotify(answer, queue: [])
    calls = []
    reply = lambda do |token|
      calls << token
      answer.respond_to?(:call) ? answer.call : answer
    end
    upcoming = ->(_) { { 'queue' => queue.respond_to?(:call) ? queue.call : queue } }
    with_class_method(Spotify::Client, :current_queue, upcoming) do
      with_class_method(Spotify::Client, :currently_playing, reply) { yield calls }
    end
  end

  # The test environment's cache is a null store.
  def with_memory_cache(&)
    store = ActiveSupport::Cache::MemoryStore.new
    with_class_method(Rails, :cache, -> { store }, &)
  end
end
