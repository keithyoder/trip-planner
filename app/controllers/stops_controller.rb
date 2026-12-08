# frozen_string_literal: true

# Edits a detected stop (see Stops::Detector). Only the name, type and notes can
# change: its times and place come from the trip logs on either side of it.
class StopsController < ApplicationController
  before_action :set_stop

  def edit; end

  def update
    if @stop.update(stop_params)
      redirect_to trip_logs_path(date: local_date(@stop.start_time)), notice: t('stops.update.success')
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  # The calendar day the stop happened on where we were, matching the trip log page.
  def local_date(time)
    time.in_time_zone(TelemetryLog.timezone_at(time)).to_date
  end

  def set_stop
    @stop = Stop.find(params[:id])
  end

  def stop_params
    params.require(:stop).permit(:name, :stop_type, :notes)
  end
end
