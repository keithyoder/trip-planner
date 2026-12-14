# frozen_string_literal: true

namespace :trip_logs do # rubocop:disable Metrics/BlockLength
  desc "Detect and save today's trips"
  task detect_today: :environment do
    detector = TripDetector.new
    today = Time.find_zone(TelemetryLog.current_timezone).now

    trips = detector.detect_and_save_trips(
      start_date: today.beginning_of_day,
      end_date: today.end_of_day,
      use_cache: false
    )

    puts "Processed #{trips.length} trips for today (duplicates skipped)"
    trips.each do |trip|
      puts "  - #{trip.name}: #{trip.distance_km} km, #{trip.duration_minutes} min"
    end
  end

  desc 'Detect and save trips for a date range (safe to re-run)'
  task :detect_range, %i[start_date end_date] => :environment do |_t, args|
    timezone = TelemetryLog.current_timezone

    start_date = Time.find_zone(timezone).parse(args[:start_date] || 1.day.ago.to_s)
    end_date = Time.find_zone(timezone).parse(args[:end_date] || Time.zone.now.to_s)

    detector = TripDetector.new
    trips = detector.detect_and_save_trips(
      start_date: start_date,
      end_date: end_date,
      use_cache: false
    )

    puts "Processed #{trips.length} trips from #{start_date} to #{end_date}"
    puts '(Duplicates automatically skipped)'
    trips.each do |trip|
      puts "  - #{trip.name}: #{trip.distance_km} km, #{trip.duration_minutes} min"
    end
  end

  desc 'Snap a day\'s trips to the road network (default: yesterday). VALHALLA_URL says where; ' \
       'pass force to match trips that already have a match'
  task :match, %i[date force] => :environment do |_t, args|
    date = args[:date] ? Date.parse(args[:date]) : Time.find_zone(TelemetryLog.current_timezone).today - 1
    trips = Time.use_zone(TelemetryLog.timezone_on(date)) { TripLog.on_roads.on_date(date).order(:start_time).to_a }
    abort "No trips on #{date}" if trips.empty?

    matcher = Matching::TripMatcher.new
    failures = trips.count do |trip|
      result = matcher.call(trip, force: args[:force].present?)
      puts "trip #{trip.id}: #{result.status}"
      if result.status == :matched
        puts "  #{result.points_sent} points in #{result.requests} requests; " \
             "offset #{result.offset_metres.round(1)} m, worst point #{result.max_offset_metres.round(1)} m"
        puts "  kept as recorded: #{result.held_out_points} at the ends, " \
             "#{result.unmatched_points} where the match did not fit"
      end
      false
    rescue Matching::Error => e
      Rails.logger.error("Map matching failed for trip log #{trip.id}: #{e.message}")
      warn "trip #{trip.id}: FAILED - #{e.message}"
      true
    end

    abort "#{failures} of #{trips.size} trips could not be matched" if failures.positive?
  end

  desc 'Give a day\'s trips the per-vertex times the detector now saves (default: yesterday)'
  task :backfill_point_times, %i[date] => :environment do |_t, args|
    date = args[:date] ? Date.parse(args[:date]) : Time.find_zone(TelemetryLog.current_timezone).today - 1
    trips = Time.use_zone(TelemetryLog.timezone_on(date)) { TripLog.on_date(date).order(:start_time).to_a }
    abort "No trips on #{date}" if trips.empty?

    failures = trips.count do |trip|
      puts "trip #{trip.id}: #{TripLogs::PointTimes.backfill!(trip) ? 'times saved' : 'already had times'}"
      false
    rescue TripLogs::PointTimes::Error => e
      Rails.logger.error("Point times failed for trip log #{trip.id}: #{e.message}")
      warn "trip #{trip.id}: FAILED - #{e.message}"
      true
    end

    abort "#{failures} of #{trips.size} trips could not be given times" if failures.positive?
  end
end
