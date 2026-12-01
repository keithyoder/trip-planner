# frozen_string_literal: true

# The summary card at the top of the route page: how far and how long the day
# is, and how the drive sits against daylight.
#
# Sun and driving times come from Follow::PlannedDay, so this page and the
# viewers' day page agree, including on days that change timezone.
class DaySummaryPresenter
  Part = Data.define(:key, :icon, :minutes)

  # Shown in this order; a part the day does not have is left out.
  PARTS = {
    driving: ['bi-car-front', :driving_duration],
    ferry: ['bi-water', :ferry_duration],
    hiking: ['bi-person-walking', :hiking_duration],
    transit: ['bi-train-front', :transit_duration],
    stopped: ['bi-pause-circle', :stopped_time]
  }.freeze

  # Room left at each end of the bar, in seconds.
  PADDING = 30 * 60

  # @return [Boolean] false until the route has been calculated and dated
  def self.available?(route)
    route.segments.present? && route.route_sequence&.start_time_sequence.present?
  end

  attr_reader :sequence

  # @param route [Route] one that is .available?
  def initialize(route)
    @sequence = route.route_sequence
    @sun = Follow::PlannedDay.new(route).sun
  end

  # @return [Follow::PlannedDay::Sun, nil] nil when an end of the route has no position
  attr_reader :sun

  def total_minutes = minutes(sequence.total_duration)

  def parts
    PARTS.filter_map do |key, (icon, method)|
      value = minutes(sequence.public_send(method))
      Part.new(key: key, icon: icon, minutes: value) if value.positive?
    end
  end

  # Where a stretch of the day falls on the bar, as CSS percentages.
  # Takes times or seconds from midnight, on the clock where the day starts.
  def span(from, to)
    left = percent(from)
    "left: #{left}%; width: #{(percent(to) - left).round(2)}%"
  end

  def mark(time) = "left: #{percent(time)}%"

  private

  def minutes(duration) = (duration.to_i / 60.0).round

  # The bar runs from dawn to dusk, stretched when the drive starts earlier or
  # ends later, rather than across all 24 hours.
  def window
    @window ||= begin
      first = [seconds(sun.dawn), sun.driving_from].min - PADDING
      last = [seconds(sun.dusk), sun.driving_to].max + PADDING
      first..last
    end
  end

  def percent(time)
    ((seconds(time) - window.begin) * 100.0 / (window.end - window.begin)).round(2)
  end

  # Numeric is tested first: Rails gives numbers an #hour method too.
  def seconds(time)
    time.is_a?(Numeric) ? time.to_f : (time.hour * 3600) + (time.min * 60) + time.sec
  end
end
