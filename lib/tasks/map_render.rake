# frozen_string_literal: true

namespace :map_render do
  desc 'Write the route lines and the map area the map server needs (ops/map-render/*.geojson)'
  task routes: :environment do
    # Only reads. Said aloud because the local and live copies of the routes differ.
    config = ActiveRecord::Base.connection_db_config.configuration_hash
    puts "routes from #{config[:host] || 'localhost'}/#{config[:database]}, " \
         "last changed #{Route.maximum(:updated_at)&.to_date}"

    routes, broken = Renderer::Map::DownloadArea.partition_readable(Route.where.not(geom: nil).order(:id))
    broken.each do |route|
      warn "SKIPPED route #{route.id} (#{route.waypoint_start&.name} -> #{route.waypoint_end&.name}): " \
           'its saved line cannot be read. Recalculate it, then run this again to include it.'
    end

    # A point about every 100 m is plenty to tell which places a route passes.
    lines = routes.map do |route|
      points = route.geom.coordinates
      kept = points.each_with_object([points.first]) do |point, list|
        last = list.last
        apart = Renderer::Map::PageGeometry.haversine_km(last[1], last[0], point[1], point[0])
        list << point if apart >= 0.1
      end
      kept << points.last unless kept.last == points.last
      kept.map { |lon, lat, *| [lon.round(5), lat.round(5)] }
    end
    raise 'No route has a line to write' if lines.empty?

    path = Rails.root.join('ops/map-render/routes.geojson')
    File.write(path, { type: 'MultiLineString', coordinates: lines }.to_json)
    puts "#{lines.size} routes, #{lines.sum(&:size)} points: #{path} (#{File.size(path) / 1024} KB)"

    # The area is rewritten only when a route leaves it, because the server
    # downloads all the map data again whenever this file changes.
    downloader = Renderer::Map::DownloadArea.new(routes)
    path = Rails.root.join('ops/map-render/region.geojson')
    outside = path.exist? ? downloader.outside(path.read) : nil

    if outside && outside.empty?
      puts "map area kept: every route's page is inside it, so no new download (#{path})"
    else
      outside.to_a.each do |route|
        puts "route #{route.id} (#{route.waypoint_start&.name} -> #{route.waypoint_end&.name}) leaves the map area"
      end
      area = downloader.call
      path.write(area.geojson)
      puts "new map area #{area.square_km} km2, downloaded by the next setup run: #{path}"
    end
  end
end
