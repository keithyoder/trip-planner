# frozen_string_literal: true

module NetworkCoverage
  # Judges each piece of road by how much of the stretch around it is covered,
  # not only by what is under the piece itself. Patchy coverage drops calls and
  # data about as surely as none at all, so it counts as no signal, holes and
  # covered bits alike. For NetworkCoverage::RouteSignal.
  #
  # == Usage
  #
  #   NetworkCoverage::SignalSmoother.new(samples).statuses
  #   # => [:signal, :no_signal, ...], one fewer than the samples
  class SignalSmoother
    # Road counts as having signal only where at least this share is covered.
    MIN_COVERED_SHARE = 0.85
    # Length of the surrounding stretch, centred on the piece being judged.
    WINDOW_KM = 1.0

    # @param samples [Array<Array(Float, Float, Symbol)>] lon, lat and status of
    #   each point along the road, in order. A point's status holds up to the next.
    def initialize(samples)
      @pieces = samples.each_cons(2).map { |from, to| [from[2], distance_km(from, to)] }
      # Running totals at each sample: road so far, road with data, road covered.
      @at = running_total { true }
      @known = running_total { |status| status != :no_data }
      @covered = running_total { |status| status == :signal }
    end

    # @return [Array<Symbol>] a status for each piece of road between two samples
    def statuses
      @pieces.each_index.map { |i| status_of(i) }
    end

    private

    # Road with no data stays that way and is left out of its neighbours' shares:
    # counting it either way would be a guess.
    def status_of(index)
      status = @pieces[index].first
      return status if status == :no_data

      middle = (@at[index] + @at[index + 1]) / 2
      known = km_around(@known, middle)
      # Only a route with no length at all has nothing to take a share of.
      return status if known.zero?

      # The tolerance keeps exactly the minimum share from failing on rounding.
      km_around(@covered, middle) / known >= MIN_COVERED_SHARE - 1e-9 ? :signal : :no_signal
    end

    def running_total
      @pieces.each_with_object([0.0]) do |(status, km), totals|
        totals << (totals.last + (yield(status) ? km : 0))
      end
    end

    # @return [Float] how much of a running total falls in the window around a
    #   distance from the start of the road
    def km_around(totals, middle)
      total_up_to(totals, middle + (WINDOW_KM / 2)) - total_up_to(totals, middle - (WINDOW_KM / 2))
    end

    # The window's edges rarely land on a sample, so the piece they cut counts
    # only in part.
    def total_up_to(totals, distance)
      return totals.first if distance <= 0

      after = @at.bsearch_index { |at| at > distance }
      return totals.last unless after

      from, to = @at.values_at(after - 1, after)
      low, high = totals.values_at(after - 1, after)
      low + ((high - low) * (distance - from) / (to - from))
    end

    def distance_km((lon1, lat1), (lon2, lat2))
      Renderer::Map::PageGeometry.haversine_km(lat1, lon1, lat2, lon2)
    end
  end
end
