# frozen_string_literal: true

# A stop is now recorded while the car is still there, so it has no end yet.
class AllowOpenStops < ActiveRecord::Migration[8.1]
  def change
    change_column_null :stops, :end_time, true
  end
end
