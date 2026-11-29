# frozen_string_literal: true

module Renderer
  module Map
    # Where the title box goes on a map page: the first spot along the top, then
    # the bottom, that hides neither the route nor a stop.
    module TitlePlacement
      MARGIN = 10.0
      # Space around the route and stops that the box must stay out of; a
      # stop's badge sits up to 22 points from the place it marks.
      CLEARANCE = 24.0
      # The corners the north arrow, scale bar and map credit already use.
      NORTH_ARROW_WIDTH = 30.0
      SCALE_BAR_HEIGHT = 24.0
      CREDIT_HEIGHT = 14.0

      module_function

      # @param area anything with left/right/top/bottom, in page points
      # @param points [Array<[Float, Float]>] route and stops, in page points
      # @return [Hash] left/right/bottom/top of the box; when no spot is clear,
      #   the one hiding the fewest points, since every map needs its title
      def choose(area, width, height, points)
        # min_by keeps the first of equals, so the order above is the preference.
        candidates(area, width, height).min_by { |rect| points.count { |point| near?(rect, point) } }
      end

      def candidates(area, width, height)
        left = area.left + MARGIN
        right = area.right - MARGIN - width
        center = (area.left + area.right - width) / 2.0
        top = area.top - MARGIN - height

        [
          [left, top],
          [area.right - NORTH_ARROW_WIDTH - MARGIN - width, top],
          [center, top],
          [left, area.bottom + SCALE_BAR_HEIGHT],
          [right, area.bottom + CREDIT_HEIGHT]
        ].map { |x, y| { left: x, right: x + width, bottom: y, top: y + height } }
      end

      def near?(rect, point)
        x, y = point
        x.between?(rect[:left] - CLEARANCE, rect[:right] + CLEARANCE) &&
          y.between?(rect[:bottom] - CLEARANCE, rect[:top] + CLEARANCE)
      end
    end
  end
end
