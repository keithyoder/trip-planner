# frozen_string_literal: true

module TripLogs
  # The pins for one day on the trip log map: where the car was left and what we
  # visited. A saved Stop (see Stops::Recorder) gives its name, type and edit link; a
  # gap between two drives with none, on days from before stops were recorded, still
  # gets its pin. Stops at the same place share a pin. Places are numbered; parking we
  # walked away from is not, being only where the car waited.
  class DayStops
    SAME_PLACE_METRES = 50

    Visit = Struct.new(:lat, :lon, :from, :to, :record, keyword_init: true)

    # @param trip_logs [Array<TripLog>] the day's car drives, oldest first
    # @param stops [Array<Stop>] the day's saved stops
    def initialize(trip_logs, stops, zone: Time.zone)
      @trip_logs = trip_logs
      @stops = stops.dup
      @zone = zone
    end

    def as_json(*)
      places.map do |visits|
        { lat: visits.first.last.lat, lon: visits.first.last.lon,
          label: visits.filter_map(&:first).join(', '),
          stop_type: visits.filter_map { |_, visit| typed(visit.record) }.first,
          visits: visits.map { |number, visit| details(number, visit) } }
      end
    end

    private

    attr_reader :trip_logs, :stops, :zone

    # @return [Array<Array<[Integer, Visit]>>] numbered visits, grouped by place
    def places
      number = 0

      visits.each_with_object([]) do |visit, places|
        numbered = [(number += 1 unless parking?(visit.record)), visit]
        place = places.find { |others| metres(others.first.last, visit) <= SAME_PLACE_METRES }
        place ? place << numbered : places << [numbered]
      end
    end

    # Gaps between trips, plus any saved stop that falls in none of them.
    def visits
      gaps = trip_logs.each_cons(2).map { |previous, following| gap(previous, following) }

      (gaps + stops.map { |stop| saved(stop) }).sort_by(&:from)
    end

    # Where the drawn line ends, so the pin sits on it.
    def gap(previous, following)
      lon, lat = previous.display_coordinates.last
      record = parked_between(previous.end_time, following.start_time)
      stops.delete(record)

      Visit.new(lat: lat, lon: lon, from: previous.end_time, to: following.start_time, record: record)
    end

    def parked_between(from, to)
      stops.find { |stop| !stop.on_foot? && stop.start_time.between?(from - 1.minute, to) }
    end

    def saved(stop)
      Visit.new(**stop.location, from: stop.start_time, to: stop.end_time, record: stop)
    end

    def details(number, visit)
      record = visit.record
      name = record && (record.name.presence || (record.display_name if typed(record)))
      heading = number ? I18n.t('trip_logs.stop.title', number: number) : I18n.t('waypoints.parking')

      { title: [heading, (name unless name == heading)].compact.join(': '),
        rows: rows(visit),
        edit_url: record && Rails.application.routes.url_helpers.edit_stop_path(record) }
    end

    def rows(visit)
      [['trip_logs.stop.arrived', clock(visit.from)], *departure(visit)]
        .map { |key, value| { label: I18n.t(key), value: value } }
    end

    # A night's stop ends on another day, which the time then has to say.
    def departure(visit)
      return [['trip_logs.stop.left', I18n.t('trip_logs.stop.still_here')]] unless visit.to

      [['trip_logs.stop.left', clock(visit.to, same_day?(visit) ? '%H:%M' : '%d/%m %H:%M')],
       ['trip_logs.summary.duration', duration((visit.to - visit.from).to_i)]]
    end

    def same_day?(visit)
      visit.from.in_time_zone(zone).to_date == visit.to.in_time_zone(zone).to_date
    end

    def parking?(record)
      record.present? && record.parking?
    end

    # "routing" is what a stop is before anyone says what happened there.
    def typed(record)
      record.stop_type unless record.nil? || record.routing?
    end

    def clock(time, format = '%H:%M')
      time.in_time_zone(zone).strftime(format)
    end

    def duration(seconds)
      return "#{seconds / 3600}h #{(seconds % 3600) / 60}m" if seconds >= 3600

      "#{seconds / 60}m"
    end

    # Flat distance, which is plenty at tens of metres.
    def metres(one, other)
      scale = Math.cos(one.lat * Math::PI / 180)

      Math.hypot(one.lat - other.lat, (one.lon - other.lon) * scale) * 111_320
    end
  end
end
