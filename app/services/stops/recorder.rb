# frozen_string_literal: true

module Stops
  # Keeps a Stop for every place the car was left. One is opened as soon as a drive
  # is saved (no end time: we are still there) and closed when the car drives off.
  #
  # Only car drives count: walking to lunch or taking a taxi leaves the car, and so
  # the stop, where it is. Saving the same drives again changes nothing, which the
  # live service does many times a day.
  class Recorder
    # Anything shorter is a split between two drives rather than a stop.
    MIN_SECONDS = 5.minutes

    # Reconciles the stop before and after each car drive among those saved.
    # @param trip_logs [Array<TripLog>]
    def record(trip_logs)
      drives = trip_logs.select { |trip_log| car?(trip_log) }
      drives += drives.filter_map { |drive| neighbour(drive, :before) }

      drives.uniq(&:id).sort_by(&:start_time).each { |drive| reconcile(drive) }
    end

    # Closes the open stop as soon as the next drive is under way, without waiting
    # for that drive to end and be saved.
    # @param trip [Hash] the detector's unfinished trip
    def drive_off(trip)
      return unless trip && car_moving?(trip[:points])

      left = trip[:start_time]
      Stop.ongoing.where(start_time: ...left).find_each { |stop| stop.update!(end_time: left) }
    end

    private

    # Leaves one stop between this drive and the next, however the drives have
    # moved since it was last looked at.
    def reconcile(drive)
      following = neighbour(drive, :after)
      stop, *extras = stops_between(drive, following)
      extras.reject { |extra| touched?(extra) }.each(&:destroy!)

      return discard(stop) if following && following.start_time - drive.end_time < MIN_SECONDS

      write(stop || Stop.new, drive, following)
    end

    def write(stop, drive, following)
      location = drive.end_location
      stop.assign_attributes(trip_id: drive.trip_id, start_time: drive.end_time,
                             geom: point(location[:lat], location[:lon]))
      # With no next drive saved, an end set by drive_off is left as it is.
      stop.end_time = following.start_time if following
      stop.save!
    end

    # The ones someone has filled in come first, so that they are the ones kept.
    def stops_between(drive, following)
      stops = Stop.where('start_time > ?', drive.start_time)
      stops = stops.where(start_time: ...following.start_time) if following

      stops.order(:start_time).to_a.sort_by { |stop| touched?(stop) ? 0 : 1 }
    end

    def discard(stop)
      stop.destroy! if stop && !touched?(stop)
    end

    def touched?(stop)
      stop.name.present? || stop.notes.present? || !stop.routing? || stop.expenses.exists?
    end

    def neighbour(drive, side)
      scope = TripLog.select(:id, :start_time, :end_time)
      scope = if side == :before
                scope.where(start_time: ...drive.start_time).order(start_time: :desc)
              else
                scope.where('start_time > ?', drive.start_time).order(:start_time)
              end
      found = scope.detect { |trip_log| car?(trip_log) }

      found && TripLog.find(found.id)
    end

    def car?(trip_log)
      TripLogs::TripMode.for(trip_log) == 'driving'
    end

    # The same test that tells our car from a taxi: the Pi, which sits in it, moving.
    def car_moving?(logs)
      logs.any? do |log|
        !log.from_phone? && log.data['gps_speed'].to_f > Dashboard::Situation::CAR_MOVING_MPS
      end
    end

    def point(lat, lon)
      RGeo::Geographic.spherical_factory(srid: 4326).point(lon, lat)
    end
  end
end
