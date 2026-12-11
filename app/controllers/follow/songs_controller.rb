# frozen_string_literal: true

module Follow
  # Followers find a song and put it straight into the car's Spotify queue, with
  # no approval. They are all invited, so a limit per person is the only brake.
  # Everything answers with the one Turbo frame on /follow.
  class SongsController < ApplicationController
    skip_before_action :require_admin!

    TRACK_URI = /\Aspotify:track:[A-Za-z0-9]+\z/
    SEARCH_LIMIT = { to: 30, within: 5.minutes }.freeze
    QUEUE_LIMIT = { to: 5, within: 10.minutes }.freeze

    rate_limit(**SEARCH_LIMIT, only: :show, name: 'search', by: -> { current_user.id },
                               with: -> { too_many }, store: Spotify::CacheCounter)
    rate_limit(**QUEUE_LIMIT, only: :create, name: 'queue', by: -> { current_user.id },
                              with: -> { too_many }, store: Spotify::CacheCounter)

    def show
      search if params[:q].present?
      render_frame
    end

    def create
      uri = params.require(:uri)
      return head :unprocessable_content unless uri.match?(TRACK_URI)

      Spotify::Player.queue(uri)
      back notice: t('follow.songs.queued', title: params[:title])
    rescue Spotify::Client::Error => e
      back alert: failure(e)
    end

    private

    def search
      @songs = Spotify::Player.search(params[:q].first(250))
    rescue Spotify::Client::Error => e
      flash.now[:alert] = failure(e)
    end

    # The reason is for the log: a follower can only wait or tell us.
    def failure(error)
      Rails.logger.error("[Spotify] Follower request failed: #{error.message}")
      error.is_a?(Spotify::Client::NoActiveDevice) ? t('follow.songs.no_device') : t('follow.songs.failed')
    end

    # Back to the same results, to add another.
    def back(**flash)
      redirect_to follow_songs_path(q: params[:q].presence), flash
    end

    def too_many
      flash.now[:alert] = t('follow.songs.too_many')
      render_frame(status: :too_many_requests)
    end

    def render_frame(status: :ok)
      render :show, layout: false, status: status
    end
  end
end
