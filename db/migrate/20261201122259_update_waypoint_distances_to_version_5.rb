class UpdateWaypointDistancesToVersion5 < ActiveRecord::Migration[8.1]
  def change
    update_view :waypoint_distances, version: 5, revert_to_version: 4
  end
end
