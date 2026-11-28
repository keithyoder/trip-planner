# frozen_string_literal: true

module Renderer
  # One day's plan as a single document: the map page(s), then the facing text
  # page. The two renderers draw their own pages, so a whole book can be built
  # the same way, one day after another on the same Prawn document.
  class DayPlanPdf
    PAGE_SIZE = 'LETTER'
    MARGIN = 36

    def initialize(route, locale:)
      @route = route
      @locale = locale.to_s
    end

    # @return [String] the PDF's bytes
    # @raise [Renderer::Map::TileMosaicFetcher::FetchError] if the basemap can't be fetched
    def render
      pdf = Prawn::Document.new(page_size: PAGE_SIZE, margin: MARGIN, skip_page_creation: true)
      Renderer::Map::Pdf.new(@route, locale: @locale).draw(pdf, page_size: PAGE_SIZE)
      Renderer::Text::Pdf.new(@route, locale: @locale).draw(pdf, page_size: PAGE_SIZE)
      pdf.render
    end
  end
end
