# frozen_string_literal: true

module Stops
  # The trips either side of one another, and how each was travelled.
  class Timeline
    # Whether the car went somewhere: driven, or carried on a ferry.
    def car?(trip_log)
      %w[driving ferry].include?(mode(trip_log))
    end

    def ferry?(trip_log)
      mode(trip_log) == 'ferry'
    end

    def on_foot?(trip_log)
      Dashboard::Situation::FOOT_MODES.include?(mode(trip_log))
    end

    # @return [TripLog, nil] the trip just before, of any kind
    def before(trip_log)
      load(earlier(trip_log).first)
    end

    def after(trip_log)
      load(later(trip_log).first)
    end

    def drive_before(trip_log)
      load(earlier(trip_log).detect { |other| car?(other) })
    end

    def drive_after(trip_log)
      load(later(trip_log).detect { |other| car?(other) })
    end

    # Whether we walked anywhere between a drive and the next one.
    def walked_between?(drive, following)
      walks = later(drive)
      walks = walks.where(start_time: ...following.start_time) if following

      walks.any? { |trip_log| on_foot?(trip_log) }
    end

    private

    def earlier(trip_log)
      summaries.where(start_time: ...trip_log.start_time).order(start_time: :desc)
    end

    def later(trip_log)
      summaries.where('start_time > ?', trip_log.start_time).order(:start_time)
    end

    # Without the geometry, which is large and not needed to pick a trip.
    def summaries
      TripLog.select(:id, :start_time, :end_time, :detected_mode, :chosen_mode)
    end

    def load(summary)
      summary && TripLog.find(summary.id)
    end

    # Each answer takes several queries, and the same trips are asked about again and
    # again while one batch is reconciled.
    def mode(trip_log)
      @modes ||= {}
      @modes.fetch(trip_log.id) { @modes[trip_log.id] = trip_log.travel_mode }
    end
  end
end
