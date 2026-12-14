# frozen_string_literal: true

# How each trip was travelled: worked out from the telemetry when it is saved, and
# kept because distance totals add up only the car's own drives. chosen_mode is what
# someone says it was, for the things telemetry can't tell apart (a train, a taxi).
class AddModesToTripLogs < ActiveRecord::Migration[8.1]
  def up
    add_column :trip_logs, :detected_mode, :string
    add_column :trip_logs, :chosen_mode, :string

    TripLog.reset_column_information
    TripLog.find_each { |trip_log| trip_log.update_columns(detected_mode: TripLogs::TripMode.for(trip_log)) }
  end

  def down
    remove_column :trip_logs, :detected_mode
    remove_column :trip_logs, :chosen_mode
  end
end
