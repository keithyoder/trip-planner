# frozen_string_literal: true

module Follow
  # The "now playing" fragment that /follow asks for every 30 seconds.
  class NowPlayingController < ApplicationController
    skip_before_action :require_admin!

    def show
      @track = Spotify::NowPlaying.current
      return head :no_content unless @track

      render layout: false
    end
  end
end
