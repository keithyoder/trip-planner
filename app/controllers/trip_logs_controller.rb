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

  def today
    @trip_logs = TripLog.today.recent

    render json: {
      type: 'FeatureCollection',
      features: @trip_logs.map(&:to_geojson)
    }
  end

  private

  def load_day
    @trip_logs = TripLog.on_date(@date).order(:start_time).to_a
    @stops = Stop.on_date(@date).recent.to_a
    @summary = TripLog.summary_for(@trip_logs)
    @fuel_used = TelemetryLog.total_fuel_used(@trip_logs)
    @presenter = TripLogs::DaySummaryPresenter.new(@summary, @fuel_used)
  end

  def use_day_timezone(&)
    zone = params[:date].present? ? TelemetryLog.timezone_on(Date.parse(params[:date])) : TelemetryLog.current_timezone
    Time.use_zone(zone, &)
  end
end
