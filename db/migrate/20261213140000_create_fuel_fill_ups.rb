# frozen_string_literal: true

# The log of visits to the pump.
class CreateFuelFillUps < ActiveRecord::Migration[8.1]
  def change
    # No trip: the fuel is in the car whether or not a trip is running, and a
    # trip's fill-ups can be found by their dates.
    create_table :fuel_fill_ups do |t|
      t.datetime :filled_at, null: false
      t.decimal :litres, precision: 6, scale: 2, null: false
      # Only a full tank gives a known level to count down from.
      t.boolean :full_tank, null: false, default: true
      t.integer :fuel_type, null: false, default: 0
      t.timestamps
    end
    add_index :fuel_fill_ups, :filled_at
  end
end
