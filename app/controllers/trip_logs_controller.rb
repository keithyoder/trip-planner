# frozen_string_literal: true

# The trip log page: one calendar day of drives and stops on a map, as HTML or as
# GeoJSON for the same day.
class TripLogsController < ApplicationController
  # A day is a calendar day where we were, not in UTC: an evening drive in Recife
  # (UTC-3) is still that day even though it is already tomorrow in UTC. Running the
  # action in that zone makes Time.zone.today and the on_date scopes follow it.
  around_action :use_day_timezone, only: :index

  def index
    @date = params[:date].present? ? Date.parse(params[:date]) : Time.zone.today
    load_day

    respond_to do |format|
      format.html
      format.json do
        render json: { type: 'FeatureCollection', features: @trip_logs.map(&:to_geojson) }
      end
    end
  end

  def show
    @trip_log = TripLog.find(params[:id])

    respond_to do |format|
      format.html
      format.json { render json: @trip_log.to_geojson }
    end
  end

  # What we recorded at one point of a trip, for the hover on the map. The map says
  # which vertex of the line it is over (?index=), and the trip knows when that vertex was
  # recorded, so this finds the exact log. A trip saved before times were kept (see
  # TripLogs::PointTimes) has none, and is looked up by position instead (?lat=&lon=).
  def point
    trip_log = TripLog.find(params[:id])
    log = params[:index] ? log_at_vertex(trip_log) : log_near(trip_log)
    raise ActiveRecord::RecordNotFound, "No telemetry log found for trip log #{trip_log.id}" unless log

    render json: TripLogs::PointPresenter.new(log, zone: TelemetryLog.timezone_at(log.timestamp)).as_json
  end

  # Says what a trip was, when the telemetry can't: an empty choice goes back to
  # what was detected. The stops around it depend on the answer.
  def update
    trip_log = TripLog.find(params[:id])
    trip_log.update!(chosen_mode: params.require(:trip_log).permit(:chosen_mode)[:chosen_mode].presence)
    Stops::Recorder.new.record([trip_log])

    redirect_to trip_logs_path(date: day_of(trip_log)), status: :see_other
  end

  def today
    @trip_logs = TripLog.today.recent

    render json: {
      type: 'FeatureCollection',
      features: @trip_logs.map(&:to_geojson)
    }
  end

  private

  # The calendar day the trip started on where we were, which is the page it is on.
  def day_of(trip_log)
    trip_log.start_time.in_time_zone(TelemetryLog.timezone_at(trip_log.start_time)).to_date
  end

  def log_at_vertex(trip_log)
    time = trip_log.time_at(whole_number(:index))
    TelemetryLog.with_gps.find_by(timestamp: time) if time
  end

  def log_near(trip_log)
    TelemetryLog.nearest_to(coordinate(:lat), coordinate(:lon), within: trip_log.start_time..trip_log.end_time)
  end

  def whole_number(name)
    Integer(params.require(name))
  rescue ArgumentError
    raise ActionController::BadRequest, "#{name} must be a whole number"
  end

  def coordinate(name)
    Float(params.require(name))
  rescue ArgumentError
    raise ActionController::BadRequest, "#{name} must be a number"
  end

  def load_day
    @trip_logs = TripLog.on_date(@date).order(:start_time).to_a
    @stops = day_stops
    @summary = TripLog.summary_for(@trip_logs)
    @presenter = TripLogs::DaySummaryPresenter.new(@summary, TelemetryLog.total_fuel_used(@date.all_day))
    @parked_car = parked_car
    # Inside use_day_timezone, so Time.zone is where we were that day.
    @trip_summaries = @trip_logs.to_h { |log| [log.id, TripLogs::TripSummaryPresenter.new(log).as_json] }
  end

  # Built inside use_day_timezone, so its clock times are those of where we were.
  def day_stops
    drives = @trip_logs.select { |trip_log| %w[driving ferry].include?(trip_log.travel_mode) }

    TripLogs::DayStops.new(drives, Stop.on_date(@date).recent.to_a).as_json
  end

  # With no drive to draw, the map shows where the car was at the end of the day: its
  # last fix, however long before. The Pi's only, since a phone may be far from the car.
  # @return [Hash, nil] nil on a day with drives, or when there is no fix that early
  def parked_car
    return if @trip_logs.any?

    log = TelemetryLog.from_pi.with_gps.where(timestamp: ..@date.end_of_day).order(timestamp: :desc).first
    return unless log

    { lat: log.data['gps_latitude'].to_f, lon: log.data['gps_longitude'].to_f, label: parked_label(log) }
  end

  def parked_label(log)
    t('trip_logs.index.last_location', time: l(log.timestamp.in_time_zone, format: :short))
  end

  def use_day_timezone(&)
    zone = params[:date].present? ? TelemetryLog.timezone_on(Date.parse(params[:date])) : TelemetryLog.current_timezone
    Time.use_zone(zone, &)
  end
end
