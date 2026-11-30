# frozen_string_literal: true

module RoutesHelper
  def route_card_class(route)
    case route&.status
    when 'in_progress' then 'border-success'
    when 'skipped' then 'opacity-75'
    end
  end

  # The route map's coloured line, with each surface already named in the
  # reader's language for its legend and tooltips.
  def surface_segments_json(route)
    route.surface_segments.map do |segment|
      { surface_type: segment.surface_type, category: segment.category,
        label: Routes::SurfaceProfile.surface_name(segment.surface_type), points: segment.points }
    end.to_json
  end

  def elevation_chart(route)
    elevations = route.elevations
    y_min = [0, elevations.map { |e| e.elevation.round(0) }.min || 0].min
    elevation_data = elevations.map do |e|
      [e.distance.to_f.round(1), e.elevation.round(0)]
    end

    line_chart(
      elevation_data,
      id: 'elevation-chart',
      points: false,
      library: {
        scales: {
          x: {
            title: { display: true, text: t('units.distance_abbr') }
          },
          y: {
            min: y_min,
            title: { display: true, text: t('units.elevation_abbr') }
          }
        }
      }
    )
  end
end
