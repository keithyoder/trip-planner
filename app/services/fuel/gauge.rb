# frozen_string_literal: true

module Fuel
  # The numbers behind the live view's fuel gauge. The car reports no fuel level,
  # so what is left is counted down from the last full tank using the Pi's
  # estimate of what has been burned since. All of it is derived on each read:
  # late telemetry and edited fill-ups are picked up without anything to repair.
  class Gauge
    # Pajero TR4.
    TANK_LITRES = 70.0

    # "Now" is the last stretch driven, not the last minutes: a time window reads
    # absurdly while idling.
    RECENT_METRES = 10_000
    # The range comes from a longer stretch, or one long descent would promise
    # hundreds of kilometres that are not in the tank.
    RANGE_METRES = 200_000
    MIN_RANGE_METRES = 30_000
    LOOKBACK = 14.days

    # Below this the GPS is drifting around a parked car, and across a longer
    # silence the straight line between two logs says nothing about the road.
    MOVING_METRES_PER_SECOND = 1
    MAX_STEP = 2.minutes
    # A step faster than this is a bad GPS fix, not driving: single ones have been
    # thousands of kilometres long.
    MAX_METRES_PER_SECOND = 70
    LIVE_WITHIN = 2.minutes

    # The metres driven up to each of the Pi's GPS logs between two times, and the
    # fuel each one reports.
    STEPS_SQL = <<~SQL.freeze
      WITH points AS (
        SELECT timestamp,
               (data->>'gps_latitude')::float AS lat, (data->>'gps_longitude')::float AS lon,
               (data->>'gps_speed')::float AS speed,
               (data->>'obd_fuel_used_ml')::float AS fuel_ml,
               LAG(timestamp) OVER w AS last_timestamp,
               LAG((data->>'gps_latitude')::float) OVER w AS last_lat,
               LAG((data->>'gps_longitude')::float) OVER w AS last_lon
        FROM telemetry_logs
        WHERE timestamp BETWEEN ? AND ? AND #{TelemetryLog::PI_DEVICE_SQL}
          AND data->>'gps_latitude' IS NOT NULL AND data->>'gps_longitude' IS NOT NULL
        WINDOW w AS (ORDER BY timestamp)
      ), hops AS (
        SELECT timestamp, fuel_ml, speed,
               EXTRACT(EPOCH FROM timestamp - last_timestamp) AS seconds,
               ST_DistanceSphere(ST_MakePoint(lon, lat), ST_MakePoint(last_lon, last_lat)) AS hop
        FROM points
      ), steps AS (
        SELECT timestamp, fuel_ml,
               CASE WHEN speed > #{MOVING_METRES_PER_SECOND}
                     AND seconds <= #{MAX_STEP.to_i}
                     AND hop <= seconds * #{MAX_METRES_PER_SECOND}
                    THEN hop ELSE 0 END AS metres
        FROM hops
      )
    SQL

    Reading = Data.define(:litres, :range_km, :recent_l_per_100km, :km_since_fill, :as_of) do
      def fraction
        litres && (litres / TANK_LITRES)
      end

      def live?(now = Time.current)
        as_of.present? && as_of >= now - LIVE_WITHIN
      end
    end

    def initialize(at: Time.current)
      @at = at
    end

    def reading
      litres = litres_left
      Reading.new(litres: litres,
                  range_km: litres && range_km(litres),
                  recent_l_per_100km: consumption_over(RECENT_METRES, at_least: 1_000),
                  km_since_fill: km_since_fill,
                  as_of: TelemetryLog.from_pi.where(timestamp: ..@at).maximum(:timestamp))
    end

    private

    # Full at the last full tank, then down by what was burned and up by each
    # partial fill since. nil until a full tank has been logged.
    def litres_left
      return unless (full = fill_ups.where(full_tank: true).first)

      level = TANK_LITRES
      since = full.filled_at
      fill_ups.where('filled_at > ?', since).reverse_order.each do |fill|
        level = refilled(level - burned(since...fill.filled_at), fill)
        since = fill.filled_at
      end
      [level - burned(since..@at), 0].max
    end

    def refilled(level, fill)
      [[level, 0].max + fill.litres.to_f, TANK_LITRES].min
    end

    def fill_ups
      FillUp.where(filled_at: ..@at).recent
    end

    def burned(period)
      TelemetryLog.total_fuel_used(period).value.to_f
    end

    def range_km(litres)
      consumption = consumption_over(RANGE_METRES, at_least: MIN_RANGE_METRES) || planned_consumption
      consumption && (litres / consumption * 100)
    end

    def planned_consumption
      Landing::CurrentTrip.find&.fuel_consumption_l_per_100km&.to_f
    end

    def km_since_fill
      fill = fill_ups.first
      return unless fill

      select_row('SELECT SUM(metres) FROM steps', fill.filled_at).first.to_f / 1000.0
    end

    # L/100km over the last `target` metres driven, idling included. Only logs with
    # a fuel reading count, for the distance too: kilometres driven while the OBD
    # reader was silent would otherwise look free.
    def consumption_over(target, at_least:)
      millilitres, metres = select_row(<<~SQL.squish, @at - LOOKBACK, target)
        SELECT SUM(fuel_ml), SUM(metres)
        FROM (SELECT fuel_ml, metres, SUM(metres) OVER (ORDER BY timestamp DESC) - metres AS ahead
              FROM steps WHERE fuel_ml IS NOT NULL) AS back
        WHERE ahead < ?
      SQL
      return if metres.to_f < at_least || !millilitres.to_f.positive?

      # mL per metre is L per km.
      millilitres.to_f / metres * 100
    end

    # Runs a query over "steps" (see STEPS_SQL).
    def select_row(query, from, *binds)
      sql = TelemetryLog.sanitize_sql_array(["#{STEPS_SQL} #{query}".squish, from, @at, *binds])
      TelemetryLog.connection.select_rows(sql).first
    end
  end
end
