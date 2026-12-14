# frozen_string_literal: true

# Places visited on foot are stops too, and overlap the parking stop they are made
# from. Telling them apart can't be worked out cheaply from anything else.
class AddOnFootToStops < ActiveRecord::Migration[8.1]
  def change
    add_column :stops, :on_foot, :boolean, null: false, default: false
  end
end
