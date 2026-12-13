# frozen_string_literal: true

# == Schema Information
#
# Table name: telemetry_logs
#
#  id         :bigint           not null, primary key
#  mongo_id   :string           not null
#  timestamp  :datetime         not null
#  data       :jsonb            not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#
class TelemetryLog < ApplicationRecord # rubocop:disable Metrics/ClassLength
  validates :mongo_id, presence: true, uniqueness: true
  validates :timestamp, presence: true

  def from_phone?
    data['device'].present? && data['device'] != 'pi'
  end

  # The Pi reports device "pi" (rows from before the field existed have none). Every
  # other value is a phone, whose device is the person's name, so "from a phone" is
  # defined as "not the Pi" and keeps working as phones are renamed or added.
  PI_DEVICE_SQL = "(data->>'device' IS NULL OR data->>'device' = 'pi')"

  # Scopes
  scope :from_pi, -> { where(PI_DEVICE_SQL) }
  scope :from_phone, -> { where.not(PI_DEVICE_SQL) }
  scope :recent, -> { order(timestamp: :desc) }

  # The GPS log closest to a spot, among those in a time window: which log a place on a
  # saved trip came from. A TripLog keeps only its line, not the logs behind it. Flat
  # distance (longitude scaled by latitude), which is plenty over a few hundred metres.
  def self.nearest_to(lat, lon, within:)
    distance = sanitize_sql_for_order([Arel.sql(
      "power((data->>'gps_latitude')::float - ?, 2) + " \
      "power(((data->>'gps_longitude')::float - ?) * cos(radians(?)), 2)"
    ), lat, lon, lat])
    between(within.begin, within.end).with_gps.order(distance).first
  end
  scope :with_gps, -> { where("data->>'gps_latitude' IS NOT NULL AND data->>'gps_longitude' IS NOT NULL") }
  scope :today, -> { where('timestamp >= ?', Time.zone.now.beginning_of_day) }
  scope :between, ->(start_time, end_time) { where(timestamp: start_time..end_time) }

  # Query by data fields
  scope :with_field, ->(field, value) { where("data->>'#{field}' = ?", value.to_s) }
  scope :field_greater_than, ->(field, value) { where("(data->>'#{field}')::float > ?", value) }
  scope :field_less_than, ->(field, value) { where("(data->>'#{field}')::float < ?", value) }

  # rubocop:disable Metrics/BlockLength -- one long SQL query, clearer whole than split up
  scope :with_elevation_segments, lambda { |min_change_meters: 10, min_duration_seconds: 30|
    from(<<-SQL.squish)
      (
        WITH smoothed_data AS (
          SELECT
            telemetry_logs.*,
            -- Get pressure from 3 seconds ago for smoothing
            FIRST_VALUE((data->>'bmp581_pressure')::numeric) OVER (
              ORDER BY timestamp
              RANGE BETWEEN interval '3 seconds' PRECEDING AND CURRENT ROW
            ) as pressure_3sec_ago,
            FIRST_VALUE(timestamp) OVER (
              ORDER BY timestamp
              RANGE BETWEEN interval '3 seconds' PRECEDING AND CURRENT ROW
            ) as timestamp_3sec_ago,
            AVG((data->>'gps_speed')::numeric) OVER (
              ORDER BY timestamp
              RANGE BETWEEN interval '3 seconds' PRECEDING AND CURRENT ROW
            ) as avg_speed_3sec
          FROM telemetry_logs
        ),
        with_calcs AS (
          SELECT
            *,
            CASE
              WHEN pressure_3sec_ago IS NOT NULL
                AND pressure_3sec_ago > 0
                AND (data->>'bmp581_pressure')::numeric > 0
                AND timestamp != timestamp_3sec_ago
              THEN 44330.0 * (POWER(
                pressure_3sec_ago / (data->>'bmp581_pressure')::numeric,
                0.1903
              ) - 1)
              ELSE NULL
            END as baro_altitude_change_m,
            CASE
              WHEN EXTRACT(EPOCH FROM (timestamp - timestamp_3sec_ago)) > 0
                AND pressure_3sec_ago IS NOT NULL
                AND pressure_3sec_ago > 0
                AND timestamp != timestamp_3sec_ago
              THEN (44330.0 * (POWER(
                pressure_3sec_ago / (data->>'bmp581_pressure')::numeric,
                0.1903
              ) - 1)) / EXTRACT(EPOCH FROM (timestamp - timestamp_3sec_ago))
              ELSE NULL
            END as baro_vertical_speed_mps
          FROM smoothed_data
        ),
        with_direction AS (
          SELECT
            *,
            -- Determine if climbing, descending, or flat
            CASE
              WHEN baro_vertical_speed_mps > 0.1 THEN 'climbing'
              WHEN baro_vertical_speed_mps < -0.1 THEN 'descending'
              ELSE 'flat'
            END as elevation_direction,
            -- Detect direction changes to create segment boundaries
            CASE
              WHEN LAG(
                CASE
                  WHEN baro_vertical_speed_mps > 0.1 THEN 'climbing'
                  WHEN baro_vertical_speed_mps < -0.1 THEN 'descending'
                  ELSE 'flat'
                END
              ) OVER (ORDER BY timestamp) !=
                CASE
                  WHEN baro_vertical_speed_mps > 0.1 THEN 'climbing'
                  WHEN baro_vertical_speed_mps < -0.1 THEN 'descending'
                  ELSE 'flat'
                END
              THEN 1 ELSE 0
            END as direction_change
          FROM with_calcs
        ),
        with_segments AS (
          SELECT
            *,
            -- Create segment IDs by summing direction changes
            SUM(direction_change) OVER (ORDER BY timestamp) as segment_id
          FROM with_direction
        ),
        segment_stats AS (
          SELECT
            segment_id,
            MIN(timestamp) as segment_start,
            MAX(timestamp) as segment_end,
            elevation_direction,
            COUNT(*) as point_count,
            SUM(baro_altitude_change_m) as total_elevation_change,
            EXTRACT(EPOCH FROM (MAX(timestamp) - MIN(timestamp))) as duration_seconds,
            AVG(avg_speed_3sec) as avg_speed,
            MIN((data->>'bmp581_pressure')::numeric) as min_pressure,
            MAX((data->>'bmp581_pressure')::numeric) as max_pressure,
            -- Calculate approximate distance traveled
            AVG(avg_speed_3sec) * EXTRACT(EPOCH FROM (MAX(timestamp) - MIN(timestamp))) as distance_meters
          FROM with_segments
          WHERE elevation_direction IN ('climbing', 'descending')
          GROUP BY segment_id, elevation_direction
          HAVING
            ABS(SUM(baro_altitude_change_m)) >= #{min_change_meters}
            AND EXTRACT(EPOCH FROM (MAX(timestamp) - MIN(timestamp))) >= #{min_duration_seconds}
        )
        SELECT
          with_segments.*,
          segment_stats.segment_start,
          segment_stats.segment_end,
          segment_stats.total_elevation_change,
          segment_stats.duration_seconds,
          segment_stats.avg_speed,
          segment_stats.distance_meters,
          segment_stats.point_count,
          -- Calculate average grade for the segment
          CASE
            WHEN segment_stats.distance_meters > 0
            THEN (segment_stats.total_elevation_change / segment_stats.distance_meters) * 100
            ELSE NULL
          END as segment_avg_grade
        FROM with_segments
        INNER JOIN segment_stats ON with_segments.segment_id = segment_stats.segment_id
      ) AS telemetry_logs
    SQL
  }
  # rubocop:enable Metrics/BlockLength

  # Helper scope to get just the segment summaries
  # rubocop:disable Metrics/BlockLength -- one long SQL query, clearer whole than split up
  scope :elevation_segment_summaries, lambda { |min_change_meters: 10, min_duration_seconds: 30|
    from(<<-SQL.squish)
    (
      WITH smoothed_data AS (
        SELECT
          telemetry_logs.*,
          FIRST_VALUE((data->>'bmp581_pressure')::numeric) OVER (
            ORDER BY timestamp
            RANGE BETWEEN interval '3 seconds' PRECEDING AND CURRENT ROW
          ) as pressure_3sec_ago,
          FIRST_VALUE(timestamp) OVER (
            ORDER BY timestamp
            RANGE BETWEEN interval '3 seconds' PRECEDING AND CURRENT ROW
          ) as timestamp_3sec_ago,
          AVG((data->>'gps_speed')::numeric) OVER (
            ORDER BY timestamp
            RANGE BETWEEN interval '3 seconds' PRECEDING AND CURRENT ROW
          ) as avg_speed_3sec
        FROM telemetry_logs
      ),
      with_calcs AS (
        SELECT
          *,
          CASE
            WHEN pressure_3sec_ago IS NOT NULL
              AND pressure_3sec_ago > 0
              AND (data->>'bmp581_pressure')::numeric > 0
              AND timestamp != timestamp_3sec_ago
            THEN 44330.0 * (POWER(
              pressure_3sec_ago / (data->>'bmp581_pressure')::numeric,
              0.1903
            ) - 1)
            ELSE NULL
          END as baro_altitude_change_m,
          CASE
            WHEN EXTRACT(EPOCH FROM (timestamp - timestamp_3sec_ago)) > 0
              AND pressure_3sec_ago IS NOT NULL
              AND pressure_3sec_ago > 0
              AND timestamp != timestamp_3sec_ago
            THEN (44330.0 * (POWER(
              pressure_3sec_ago / (data->>'bmp581_pressure')::numeric,
              0.1903
            ) - 1)) / EXTRACT(EPOCH FROM (timestamp - timestamp_3sec_ago))
            ELSE NULL
          END as baro_vertical_speed_mps
        FROM smoothed_data
      ),
      with_direction AS (
        SELECT
          *,
          CASE
            WHEN baro_vertical_speed_mps > 0.1 THEN 'climbing'
            WHEN baro_vertical_speed_mps < -0.1 THEN 'descending'
            ELSE 'flat'
          END as elevation_direction,
          CASE
            WHEN LAG(
              CASE
                WHEN baro_vertical_speed_mps > 0.1 THEN 'climbing'
                WHEN baro_vertical_speed_mps < -0.1 THEN 'descending'
                ELSE 'flat'
              END
            ) OVER (ORDER BY timestamp) !=
              CASE
                WHEN baro_vertical_speed_mps > 0.1 THEN 'climbing'
                WHEN baro_vertical_speed_mps < -0.1 THEN 'descending'
                ELSE 'flat'
              END
            THEN 1 ELSE 0
          END as direction_change
        FROM with_calcs
      ),
      with_segments AS (
        SELECT
          *,
          SUM(direction_change) OVER (ORDER BY timestamp) as segment_id
        FROM with_direction
      )
      SELECT
        segment_id,
        MIN(id) as start_log_id,
        MAX(id) as end_log_id,
        MIN(timestamp) as segment_start,
        MAX(timestamp) as segment_end,
        MIN(elevation_direction) as elevation_direction,
        COUNT(*) as point_count,
        ROUND(SUM(baro_altitude_change_m)::numeric, 2) as total_elevation_change,
        ROUND(EXTRACT(EPOCH FROM (MAX(timestamp) - MIN(timestamp)))::numeric, 1) as duration_seconds,
        ROUND(AVG(avg_speed_3sec)::numeric, 2) as avg_speed_mps,
        ROUND((AVG(avg_speed_3sec) * EXTRACT(EPOCH FROM (MAX(timestamp) - MIN(timestamp))))::numeric, 2) as distance_meters,
        ROUND(
          CASE
            WHEN AVG(avg_speed_3sec) * EXTRACT(EPOCH FROM (MAX(timestamp) - MIN(timestamp))) > 0
            THEN (SUM(baro_altitude_change_m) / (AVG(avg_speed_3sec) * EXTRACT(EPOCH FROM (MAX(timestamp) - MIN(timestamp))))) * 100
            ELSE NULL
          END::numeric, 2
        ) as avg_grade_percent,
        MIN((data->>'gps_latitude')::numeric) as start_lat,
        MIN((data->>'gps_longitude')::numeric) as start_lon,
        MAX((data->>'gps_latitude')::numeric) as end_lat,
        MAX((data->>'gps_longitude')::numeric) as end_lon
      FROM with_segments
      WHERE elevation_direction IN ('climbing', 'descending')
      GROUP BY segment_id, elevation_direction
      HAVING
        ABS(SUM(baro_altitude_change_m)) >= #{min_change_meters}
        AND EXTRACT(EPOCH FROM (MAX(timestamp) - MIN(timestamp))) >= #{min_duration_seconds}
      ORDER BY segment_start
    ) AS telemetry_logs
    SQL
  }
  # rubocop:enable Metrics/BlockLength

  # Convenience methods for common fields
  def temperature
    data['temperature']&.to_f
  end

  def humidity
    data['humidity']&.to_f
  end

  def pressure
    data['pressure']&.to_f
  end

  def get_field(field)
    data[field]
  end

  # Stats methods
  def self.avg_field(field)
    average("(data->>'#{field}')::float")
  end

  def self.max_field(field)
    maximum("(data->>'#{field}')::float")
  end

  def self.min_field(field)
    minimum("(data->>'#{field}')::float")
  end

  def coordinates
    return nil unless gps_data?

    {
      latitude: data['gps_latitude']&.to_f,
      longitude: data['gps_longitude']&.to_f,
      altitude: data['gps_altitude']&.to_f,
      timestamp: timestamp
    }
  end

  # How far back an engine reading still counts. A parked Pi records every 30 s.
  ENGINE_WINDOW = 60.seconds

  # Tells "stopped with the engine running" from "parked". Asked of the Pi's recent
  # logs, since the latest log may be a phone's, which knows nothing of the engine.
  def self.engine_running?(at:)
    from_pi.where(timestamp: (at - ENGINE_WINDOW)..at).where("(data->>'obd_rpm')::float > 0").exists?
  end

  # All the fuel burned in a stretch of time, idling included: a day's total is
  # what left the tank, not only what was burned between a drive's first and last
  # point. Each record's figure covers the time since the one before it.
  #
  # @param period [Range<Time>]
  # @return [Units::Volume]
  def self.total_fuel_used(period)
    total_ml = where(timestamp: period).sum(Arel.sql("(data->>'obd_fuel_used_ml')::float"))

    Units::Volume.new(total_ml.to_f / 1000.0, units: :liters)
  end

  def gps_data?
    data['gps_latitude'].present? && data['gps_longitude'].present?
  end

  def self.current_location
    log = with_gps.recent.first
    log&.coordinates
  end

  def self.current_timezone
    Rails.cache.fetch('telemetry_log/current_timezone', expires_in: 1.minute) { timezone_for(current_location) }
  end

  # The zone of a {latitude:, longitude:} location, or the app zone when there is no
  # location or no boundary with a timezone contains it.
  def self.timezone_for(location)
    default = Rails.application.config.time_zone
    return default unless location

    Boundary.timezone_at(location[:longitude], location[:latitude]) || default
  end
  private_class_method :timezone_for

  # The zone we were in at `time`, from the GPS log nearest to it on either side.
  # Days are bucketed by this, not by UTC: an evening in Recife (UTC-3) belongs to
  # that calendar day even though it is already tomorrow in UTC. Looked up per time
  # rather than using the current zone, so a past day stays right after we have
  # crossed into another zone. Past answers never change, so they are cached.
  def self.timezone_at(time)
    return current_timezone if time > 1.hour.ago

    Rails.cache.fetch("telemetry_log/timezone_at/#{time.to_i / 3600}", expires_in: 1.day) do
      timezone_for(nearest_gps_log(time)&.coordinates)
    end
  end

  # The zone for a calendar day, taken at its UTC noon: zones here differ by a few
  # hours at most, so wherever we were around midday decides the day.
  def self.timezone_on(date)
    timezone_at(Time.utc(date.year, date.month, date.day, 12))
  end

  def self.nearest_gps_log(time)
    before = with_gps.where(timestamp: ..time).order(timestamp: :desc).first
    after = with_gps.where('timestamp > ?', time).order(:timestamp).first
    [before, after].compact.min_by { |log| (log.timestamp - time).abs }
  end
  private_class_method :nearest_gps_log
end
