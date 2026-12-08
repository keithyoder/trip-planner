# frozen_string_literal: true

module TripLogs
  # What the popup shows when you click a trip on the trip log map: when it started and
  # ended, how long and how far, the speeds, and how we were moving.
  class TripSummaryPresenter
    include LocalizedUnits

    # @param zone [String, ActiveSupport::TimeZone] the zone to show times in, normally
    #   the one the day was looked up in
    def initialize(trip_log, zone: Time.zone, locale: I18n.locale)
      @trip_log = trip_log
      @zone = zone
      @locale = locale
    end

    def as_json(*)
      { title: mode || t(:title), rows: rows }
    end

    private

    attr_reader :trip_log, :zone, :locale

    def t(key)
      I18n.t("trip_logs.summary.#{key}", locale: locale)
    end

    def rows
      [[:start, clock(trip_log.start_time)], [:end, clock(trip_log.end_time)],
       [:duration, duration], [:distance, distance],
       [:avg_speed, speed(average_speed)], [:max_speed, speed(trip_log.max_speed)]]
        .filter_map { |key, value| { label: t(key), value: value } if value }
    end

    def clock(time)
      time.in_time_zone(zone).strftime('%H:%M:%S')
    end

    def duration
      seconds = trip_log.duration
      return "#{seconds / 3600}h #{(seconds % 3600) / 60}m" if seconds >= 3600

      "#{seconds / 60}m #{seconds % 60}s"
    end

    def distance
      localized(trip_log.distance, 2).to_s(units: true)
    end

    # The distance shown divided by the duration shown, so the three always agree. The
    # stored average is the detector's own figure, from a slightly different distance.
    def average_speed
      return unless trip_log.duration.positive?

      trip_log.distance.to_units(:meters).value / trip_log.duration
    end

    def speed(metres_per_second)
      localized(Units::Speed.new(metres_per_second.to_f), 1).to_s(units: true) if metres_per_second
    end

    def mode
      key = TripMode.for(trip_log)
      I18n.t("trip_logs.point.activities.#{key}", locale: locale) if key
    end
  end
end
