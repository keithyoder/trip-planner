# frozen_string_literal: true

module Stops
  # Keeps a Stop for every place we spend time, of two kinds that can overlap:
  #
  # - parking: from the end of a car drive until the car moves off, driven or ferried.
  #   Walking or taking a taxi leaves the car, and so this stop, where it is.
  # - a visit (on_foot): somewhere we walked to and stayed, from the end of a walk
  #   until we walk or ride on from the same place.
  #
  # A stop is opened as soon as the drive or walk is saved (no end time: we are still
  # there). Saving the same trips again changes nothing, which the live service does
  # many times a day.
  class Recorder
    # Anything shorter is a split between two trips rather than a stop.
    MIN_SECONDS = 5.minutes
    # The next trip has to start this close to where a walk ended for the time between
    # to have been spent there. Otherwise the phone was off and we don't guess.
    SAME_PLACE_METRES = 100
    # A walk ending this close to the car is a return to it, not a visit.
    AT_CAR_METRES = 50

    # Types the recorder sets by itself, which say nothing anyone would mind losing.
    AUTOMATIC_TYPES = %w[routing parking ferry_boarding ferry_disembarkment].freeze

    def initialize
      @timeline = Timeline.new
    end

    # Reconciles the stops around each trip saved.
    # @param trip_logs [Array<TripLog>]
    def record(trip_logs)
      drives_around(trip_logs).each { |drive| reconcile_parking(drive) }
      walks_around(trip_logs).each { |walk| reconcile_visit(walk) }
    end

    # Closes open stops as soon as we are under way again, without waiting for that
    # trip to end and be saved: a visit when we move at all, parking when the car does.
    # @param trip [Hash] the detector's unfinished trip
    def moved_on(trip)
      return unless trip

      left = trip[:start_time]
      stops = Stop.ongoing.where(start_time: ...left)
      stops = stops.where(on_foot: true) unless car_moving?(trip[:points])
      stops.find_each { |stop| stop.update!(end_time: left) }
    end

    private

    attr_reader :timeline

    # The drives saved and the one before each. A walk or taxi ride saved brings in
    # the drive before it too, whose stop learns from it that the car was parked.
    def drives_around(trip_logs)
      drives = trip_logs.filter_map { |log| timeline.car?(log) ? log : timeline.drive_before(log) }
      drives += drives.filter_map { |drive| timeline.drive_before(drive) }

      drives.uniq(&:id).sort_by(&:start_time)
    end

    def walks_around(trip_logs)
      around = trip_logs + trip_logs.filter_map { |log| timeline.before(log) }

      around.uniq(&:id).select { |log| timeline.on_foot?(log) }.sort_by(&:start_time)
    end

    # Leaves one parking stop between this drive and the next, however the drives
    # have moved since it was last looked at.
    def reconcile_parking(drive)
      following = timeline.drive_after(drive)
      stop = single_stop(drive, following, on_foot: false)
      return discard(stop) if following && too_short?(drive, following)

      stop ||= Stop.new(on_foot: false)
      type = parking_type(drive, following)
      stop.stop_type = type if type && AUTOMATIC_TYPES.include?(stop.stop_type)
      write(stop, drive, following)
    end

    # What the trips around a stop say it was, if they say anything.
    def parking_type(drive, following)
      return :ferry_boarding if following && timeline.ferry?(following)
      return :ferry_disembarkment if timeline.ferry?(drive)

      :parking if timeline.walked_between?(drive, following)
    end

    def reconcile_visit(walk)
      following = timeline.after(walk)
      stop = single_stop(walk, following, on_foot: true)
      return discard(stop) unless visit?(walk, following)

      write(stop || Stop.new(on_foot: true), walk, following)
    end

    def visit?(walk, following)
      return false if at_the_car?(walk)
      return true unless following

      !too_short?(walk, following) &&
        metres(walk.end_location, following.start_location) <= SAME_PLACE_METRES
    end

    def at_the_car?(walk)
      drive = timeline.drive_before(walk)

      drive.present? && metres(walk.end_location, drive.end_location) <= AT_CAR_METRES
    end

    def too_short?(trip_log, following)
      following.start_time - trip_log.end_time < MIN_SECONDS
    end

    def write(stop, trip_log, following)
      location = trip_log.end_location
      stop.assign_attributes(trip_id: trip_log.trip_id, start_time: trip_log.end_time,
                             geom: point(location[:lat], location[:lon]))
      # With no next trip saved, an end set by moved_on is left as it is.
      stop.end_time = following.start_time if following
      stop.save!
    end

    # The one stop of this kind between a trip and the next, clearing away any others
    # that nobody has filled in.
    def single_stop(trip_log, following, on_foot:)
      stops = Stop.where(on_foot: on_foot).where('start_time > ?', trip_log.start_time)
      stops = stops.where(start_time: ...following.start_time) if following

      stop, *extras = stops.order(:start_time).to_a.sort_by { |found| touched?(found) ? 0 : 1 }
      extras.reject { |extra| touched?(extra) }.each(&:destroy!)
      stop
    end

    def discard(stop)
      stop.destroy! if stop && !touched?(stop)
    end

    def touched?(stop)
      stop.name.present? || stop.notes.present? || AUTOMATIC_TYPES.exclude?(stop.stop_type) || stop.expenses.exists?
    end

    # The same test that tells our car from a taxi: the Pi, which sits in it, moving.
    def car_moving?(logs)
      logs.any? do |log|
        !log.from_phone? && log.data['gps_speed'].to_f > Dashboard::Situation::CAR_MOVING_MPS
      end
    end

    # Flat distance, which is plenty at tens of metres.
    def metres(one, other)
      scale = Math.cos(one[:lat] * Math::PI / 180)

      Math.hypot(one[:lat] - other[:lat], (one[:lon] - other[:lon]) * scale) * 111_320
    end

    def point(lat, lon)
      RGeo::Geographic.spherical_factory(srid: 4326).point(lon, lat)
    end
  end
end
