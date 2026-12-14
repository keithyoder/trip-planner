# frozen_string_literal: true

# == Schema Information
#
# Table name: trip_logs
#
#  id         :bigint           not null, primary key
#  name       :string
#  start_time :datetime         not null
#  end_time   :datetime         not null
#  max_speed  :decimal(8, 3)
#  avg_speed  :decimal(8, 3)
#  geom       :geography        geometry, 4326
#  matched_geom :geography      line_string, 4326
#  matched_at :datetime
#  detected_mode :string
#  chosen_mode   :string
#  data       :jsonb            not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#
# The model is long for historical reasons: it carries the geometry-derived values and
# the GeoJSON export that the trip log pages read. Splitting it is a separate change.
class TripLog < ApplicationRecord # rubocop:disable Metrics/ClassLength
  # What someone can say a trip was. The car itself only drives or is ferried.
  MODES = %w[driving taxi bus train ferry walking running cycling].freeze
  # A trip nothing is known about is old telemetry, long gone: it was a drive.
  MODE_SQL = "COALESCE(chosen_mode, detected_mode, 'driving')"

  # has_many :telemetry_logs, dependent: :nullify
  belongs_to :trip, optional: true

  validates :start_time, presence: true, uniqueness: true
  validates :end_time, presence: true
  validates :geom, presence: true

  validate :end_time_after_start_time
  validates :chosen_mode, inclusion: { in: MODES }, allow_nil: true

  scope :recent, -> { order(start_time: :desc) }
  scope :today, -> { where('start_time >= ?', Time.find_zone(TelemetryLog.current_timezone).now.beginning_of_day) }
  scope :on_date, ->(date) { where('start_time >= ? AND start_time < ?', date.beginning_of_day, date.end_of_day) }
  scope :between, ->(start_date, end_date) { where(start_time: start_date..end_date) }
  scope :unmatched, -> { where(trip_id: nil) }
  scope :needing_road_match, -> { where(matched_at: nil) }
  # Our own car's drives, the only ones whose distance counts as driven.
  scope :driven, -> { where("#{MODE_SQL} = 'driving'") }
  # Where the car went, on its wheels or carried.
  scope :by_car, -> { where("#{MODE_SQL} IN ('driving', 'ferry')") }
  # Trips that followed roads, and so can be matched to them.
  scope :on_roads, -> { where("#{MODE_SQL} NOT IN ('ferry', 'train')") }

  # Spatial queries
  scope :near, lambda { |lat, lon, distance_meters|
    where('ST_DWithin(geom, ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography, ?)', lon, lat, distance_meters)
  }

  scope :intersecting, lambda { |wkt_polygon|
    where('ST_Intersects(geom, ST_GeomFromText(?, 4326))', wkt_polygon)
  }

  before_save :set_default_name, if: -> { name.blank? }
  after_save { @distance = @matched_coordinates = nil } # a new match changes both

  # What someone said it was, else what was detected. Asked of the telemetry only for
  # a trip that was saved without being classified.
  def travel_mode
    chosen_mode.presence || detected_mode || TripLogs::TripMode.for(self)
  end

  def driven?
    [nil, 'driving'].include?(travel_mode)
  end

  # Calculated from timestamps
  def duration
    (end_time - start_time).to_i
  end

  def duration_minutes
    (duration / 60.0).round(1)
  end

  def duration_hours
    (duration / 3600.0).round(2)
  end

  # The line distances are measured along: the road-matched one when there is one,
  # otherwise the raw GPS line. A raw phone track zigzags around the street we really
  # walked (up to 8% longer), so the matched line is the better length. As SQL, for
  # sums over many trips.
  MEASURED_LINE_SQL = 'COALESCE(matched_geom, geom)::geography'

  # Distance along the trip, from its geometry (the matched line if it has one)
  def distance
    return 0 unless geom

    @distance ||= Units::Distance.new(self.class.connection.select_value(
      "SELECT ST_Length(#{MEASURED_LINE_SQL}) FROM trip_logs WHERE id = #{id}"
    )&.to_f || 0)
  end

  def distance_km
    distance.to_units(:km).round(2).value.to_f
  end

  # Speed conversions
  def max_speed_kmh
    (max_speed * 3.6).round(1) if max_speed
  end

  def avg_speed_kmh
    (avg_speed * 3.6).round(1) if avg_speed
  end

  # Calculated from geometry
  def start_location
    return nil unless geom

    @start_location ||= begin
      result = self.class.connection.select_one(
        "SELECT ST_X(ST_StartPoint(geom::geometry)) as lon, ST_Y(ST_StartPoint(geom::geometry)) as lat
         FROM trip_logs WHERE id = #{id}"
      )

      { lat: result['lat'].to_f, lon: result['lon'].to_f } if result
    end
  end

  def end_location
    return nil unless geom

    @end_location ||= begin
      result = self.class.connection.select_one(
        "SELECT ST_X(ST_EndPoint(geom::geometry)) as lon, ST_Y(ST_EndPoint(geom::geometry)) as lat
         FROM trip_logs WHERE id = #{id}"
      )

      { lat: result['lat'].to_f, lon: result['lon'].to_f } if result
    end
  end

  def start_lat
    start_location&.dig(:lat)
  end

  def start_lon
    start_location&.dig(:lon)
  end

  def end_lat
    end_location&.dig(:lat)
  end

  def end_lon
    end_location&.dig(:lon)
  end

  def point_count
    return 0 unless geom

    @point_count ||= self.class.connection.select_value(
      "SELECT ST_NPoints(geom::geometry) FROM trip_logs WHERE id = #{id}"
    ).to_i
  end

  def points
    telemetry_logs.order(:timestamp)
  end

  # Get geometry as GeoJSON
  def geom_geojson
    return nil unless geom

    @geom_geojson ||= begin
      result = self.class.connection.select_value(
        "SELECT ST_AsGeoJSON(geom) FROM trip_logs WHERE id = #{id}"
      )
      JSON.parse(result) if result
    end
  end

  # Get geometry as WKT
  def geom_wkt
    return nil unless geom

    self.class.connection.select_value(
      "SELECT ST_AsText(geom) FROM trip_logs WHERE id = #{id}"
    )
  end

  # Get coordinates as array [[lon, lat], [lon, lat], ...]
  def coordinates
    geom_geojson&.dig('coordinates') || []
  end

  # The matched line's coordinates, [[lon, lat], ...], one for each vertex of the raw
  # line and in the same order (see Matching::TripMatcher); empty if not matched.
  def matched_coordinates
    return [] unless matched_geom

    @matched_coordinates ||= JSON.parse(self.class.connection.select_value(
                                          "SELECT ST_AsGeoJSON(matched_geom) FROM trip_logs WHERE id = #{id}"
                                        )).fetch('coordinates')
  end

  # What the map draws: the matched line when there is one, otherwise the raw one. Both
  # have a vertex per recorded point, so a vertex index means the same on either.
  def display_coordinates
    matched_geom ? matched_coordinates : coordinates
  end

  # When each vertex of the line was recorded, in whole microseconds since the epoch.
  # Nil for trips saved before this was kept (see TripLogs::PointTimes).
  def point_times
    data['point_times']
  end

  # @param index [Integer] a vertex of the line
  # @return [Time, nil] when it was recorded
  def time_at(index)
    microseconds = point_times&.at(index)
    Time.at(microseconds / 1_000_000, microseconds % 1_000_000, :usec).utc if microseconds
  end

  # Export as GeoJSON Feature
  def to_geojson # rubocop:disable Metrics/MethodLength
    {
      type: 'Feature',
      geometry: geom_geojson,
      properties: {
        id: id,
        name: name,
        start_time: start_time.iso8601,
        end_time: end_time.iso8601,
        distance_km: distance_km,
        duration_minutes: duration_minutes,
        max_speed_kmh: max_speed_kmh,
        avg_speed_kmh: avg_speed_kmh,
        point_count: point_count
      }
    }
  end

  # Build LineString from coordinates array
  def self.build_linestring(coordinates)
    return nil if coordinates.empty?

    points = coordinates.map { |coord| "#{coord[0]} #{coord[1]}" }.join(', ')
    "SRID=4326;LINESTRING(#{points})"
  end

  def self.summary_for(trip_logs)
    return default_summary if trip_logs.empty?

    # Walking, taxis, trains and ferries are not driving: only the segment count
    # takes them in.
    drives = trip_logs.select(&:driven?)
    total_distance = drives.sum(Units::Distance.new(0), &:distance)
    total_duration = drives.sum(&:duration)
    max_speed = drives.filter_map(&:max_speed).max || 0

    {
      total_trips: trip_logs.length,
      total_distance: total_distance,
      total_duration_seconds: total_duration,
      max_speed_mps: max_speed
    }
  end

  def self.default_summary
    { total_trips: 0, total_distance: Units::Distance.new(0), total_duration_seconds: 0, max_speed_mps: 0 }
  end

  # @param total_seconds [Integer, Float]
  # @return [String] e.g. "4h 51m"
  def self.format_duration(total_seconds)
    seconds = total_seconds.to_i
    hours = seconds / 3600
    minutes = (seconds % 3600) / 60
    "#{hours}h #{minutes}m"
  end

  private

  def end_time_after_start_time
    return unless start_time && end_time

    return unless end_time <= start_time

    errors.add(:end_time, 'must be after start time')
  end

  def set_default_name
    self.name = "Trip on #{start_time.strftime('%B %d, %Y at %I:%M %p')}"
  end
end
