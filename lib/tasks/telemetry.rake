# frozen_string_literal: true

namespace :telemetry do
  desc 'Start telemetry sync consumer from RabbitMQ'
  task sync: :environment do
    puts 'Starting TelemetrySyncService...'
    puts 'Press Ctrl+C to stop'

    TelemetrySyncService.start
  end

  desc "Set aside unbelievable GPS positions in a day's stored logs and rebuild its trips " \
       '(default: today). DRY_RUN=1 only reports. Restart telemetry-sync afterwards'
  task :reject_bad_gps, %i[date] => :environment do |_t, args|
    date = args[:date] ? Date.parse(args[:date]) : Time.find_zone(TelemetryLog.current_timezone).today
    result = Telemetry::GpsCleanup.new(date).call(dry_run: ENV['DRY_RUN'].present?)

    puts "#{date}: #{result.logs} positions rejected#{' (dry run, nothing changed)' if ENV['DRY_RUN']}"
    result.removed_trips.each { |trip| puts "  removed trip #{trip.id}: #{trip.name}, #{trip.distance_km} km" }
    result.trips.each { |trip| puts "  saved trip #{trip.id}: #{trip.name}, #{trip.distance_km} km" }
  end
end
