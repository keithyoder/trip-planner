# frozen_string_literal: true

module Matching
  # Decodes the compact encoded polyline format Valhalla returns its shapes in.
  module Polyline
    # Valhalla uses 6 decimal digits, where most libraries default to 5.
    PRECISION = 6
    FACTOR = 10.0**PRECISION

    # @param encoded [String]
    # @return [Array<Array(Float, Float)>] [lat, lon] pairs
    def self.decode(encoded)
      lat = lon = 0
      deltas(encoded).each_slice(2).map do |lat_delta, lon_delta|
        lat += lat_delta
        lon += lon_delta
        [lat / FACTOR, lon / FACTOR]
      end
    end

    def self.deltas(encoded)
      values = []
      index = 0
      while index < encoded.length
        value, index = next_value(encoded, index)
        values << value
      end
      values
    end

    # One signed delta, and the index after it.
    def self.next_value(encoded, index)
      shift = 0
      result = 0
      loop do
        byte = encoded[index].ord - 63
        index += 1
        result |= (byte & 0x1f) << shift
        shift += 5
        break if byte < 0x20
      end
      [result.odd? ? ~(result >> 1) : result >> 1, index]
    end
    private_class_method :deltas, :next_value
  end
end
