# frozen_string_literal: true

# Encodes [lat, lon] pairs the way Valhalla returns shapes (6 decimal digits), so tests
# can build a response without a real server. The reverse of Matching::Polyline.decode.
module PolylineEncoding
  def encode_polyline(points)
    last_lat = last_lon = 0
    points.map do |lat, lon|
      lat_i = (lat * 1_000_000).round
      lon_i = (lon * 1_000_000).round
      encoded = encode_polyline_value(lat_i - last_lat) + encode_polyline_value(lon_i - last_lon)
      last_lat = lat_i
      last_lon = lon_i
      encoded
    end.join
  end

  def encode_polyline_value(value)
    value = value.negative? ? ~(value << 1) : value << 1
    out = +''
    while value >= 0x20
      out << (((value & 0x1f) | 0x20) + 63).chr
      value >>= 5
    end
    out << (value + 63).chr
  end
end
