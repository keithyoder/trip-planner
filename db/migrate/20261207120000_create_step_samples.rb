# frozen_string_literal: true

# Step-count samples published by the iOS app to the telemetry queue. One row per
# interval, keyed by the app's deterministic id so a retried upload is an upsert.
# The message's `timestamp` always equals `end`, so it is not stored twice.
class CreateStepSamples < ActiveRecord::Migration[8.1]
  def change
    create_table :step_samples do |t|
      t.string :external_id, null: false
      t.string :device
      t.datetime :started_at, null: false
      t.datetime :ended_at, null: false
      t.integer :steps, null: false
      t.float :distance
      t.timestamps
    end

    add_index :step_samples, :external_id, unique: true
    add_index :step_samples, :started_at
    add_index :step_samples, %i[device started_at]
  end
end
