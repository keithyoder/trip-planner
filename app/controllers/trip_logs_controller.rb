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

  def today
    @trip_logs = TripLog.today.recent

    render json: {
      type: 'FeatureCollection',
      features: @trip_logs.map(&:to_geojson)
    }
  end

  private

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
    @stops = Stop.on_date(@date).recent.to_a
    @summary = TripLog.summary_for(@trip_logs)
    @fuel_used = TelemetryLog.total_fuel_used(@date.all_day)
    @presenter = TripLogs::DaySummaryPresenter.new(@summary, @fuel_used)
    # Inside use_day_timezone, so Time.zone is where we were that day.
    @trip_summaries = @trip_logs.to_h { |log| [log.id, TripLogs::TripSummaryPresenter.new(log).as_json] }
  end

  def use_day_timezone(&)
    zone = params[:date].present? ? TelemetryLog.timezone_on(Date.parse(params[:date])) : TelemetryLog.current_timezone
    Time.use_zone(zone, &)
  end
end
