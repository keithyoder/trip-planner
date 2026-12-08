# frozen_string_literal: true

# Snapping a trip's GPS line to the road network (OSM ways) with a map matcher. The raw
# line stays the record of what the GPS said; the matched line is stored beside it.
module Matching
  # Anything that stops a trip being matched: the matcher is unreachable or refuses the
  # request, or its answer is not trustworthy. Raised, never swallowed, so a trip is
  # either matched or reported as not.
  class Error < StandardError; end
end
