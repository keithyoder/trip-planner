# frozen_string_literal: true

module Fuel
  # The log of visits to the pump.
  class FillUpsController < ApplicationController
    # Times are typed and shown on the clock where the car is now.
    around_action :use_car_timezone
    before_action :set_fill_up, only: %i[edit update destroy]

    def index
      @fill_ups = FillUp.recent
    end

    def new
      last = FillUp.recent.first
      @fill_up = FillUp.new(filled_at: Time.zone.now, fuel_type: last&.fuel_type || :gasoline)
    end

    def edit; end

    def create
      @fill_up = FillUp.new(fill_up_params)
      return render :new, status: :unprocessable_content unless @fill_up.save

      redirect_to fuel_fill_ups_path, notice: t('.saved')
    end

    def update
      return render :edit, status: :unprocessable_content unless @fill_up.update(fill_up_params)

      redirect_to fuel_fill_ups_path, notice: t('.saved')
    end

    def destroy
      @fill_up.destroy!
      redirect_to fuel_fill_ups_path, notice: t('.deleted'), status: :see_other
    end

    private

    def set_fill_up
      @fill_up = FillUp.find(params[:id])
    end

    def fill_up_params
      params.require(:fuel_fill_up).permit(:filled_at, :litres, :full_tank, :fuel_type)
    end

    def use_car_timezone(&)
      Time.use_zone(TelemetryLog.current_timezone, &)
    end
  end
end
