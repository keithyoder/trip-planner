# frozen_string_literal: true

# The trip's line snapped to the road network by a map matcher, kept beside the raw
# `geom` (which stays the record of what the GPS said). Nothing here is computed from
# the raw line at read time: matching is a network call, so it is done once and stored.
# `matched_at` is when that happened; a trip with no match has both columns null.
class AddMatchedGeomToTripLogs < ActiveRecord::Migration[8.1]
  def change
    add_column :trip_logs, :matched_geom, :geography, limit: { srid: 4326, type: 'line_string', geographic: true }
    add_column :trip_logs, :matched_at, :datetime
  end
end
