# frozen_string_literal: true

# Signing in to Spotify, for the "now playing" on /follow. Admin only (the
# ApplicationController default): visitors never sign in.
class SpotifyConnectionsController < ApplicationController
  def show
    @connection = SpotifyConnection.current
  end

  def create
    state = SecureRandom.hex(24)
    session[:spotify_state] = state
    redirect_to Spotify::Client.authorize_url(redirect_uri: spotify_callback_url, state: state),
                allow_other_host: true
  end

  def callback
    problem = sign_in_problem
    return refuse(problem) if problem

    connect(params.require(:code))
    redirect_to spotify_connection_path, notice: t('spotify.connected')
  rescue Spotify::Client::Error => e
    Rails.logger.error("[Spotify] Sign-in failed: #{e.message}")
    refuse(e.message)
  end

  def destroy
    SpotifyConnection.delete_all
    Rails.cache.delete(Spotify::NowPlaying::CACHE_KEY)
    redirect_to spotify_connection_path, notice: t('spotify.disconnected')
  end

  private

  def connect(code)
    SpotifyConnection.connect!(Spotify::Client.exchange(code: code, redirect_uri: spotify_callback_url))
    Rails.cache.delete(Spotify::NowPlaying::CACHE_KEY)
  end

  # Why Spotify's reply can't be used, or nil. The state is single use.
  def sign_in_problem
    state = session.delete(:spotify_state)
    return t('spotify.state_mismatch') if state.blank? || params[:state] != state

    params[:error]
  end

  def refuse(reason)
    redirect_to spotify_connection_path, alert: t('spotify.failed', reason: reason)
  end
end
