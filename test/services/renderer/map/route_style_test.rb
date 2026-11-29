# frozen_string_literal: true

require 'test_helper'

class RouteStyleTest < ActiveSupport::TestCase
  # Notes which parts of the route get drawn instead of drawing them.
  class Recorder
    include Renderer::Map::DrawingPrimitives

    attr_reader :drawn

    def initialize
      @drawn = []
    end

    def draw_route(*)
      @drawn << :band_and_line
    end

    def draw_surface_coded_centerline(*)
      @drawn << :line
    end
  end

  def draw_inset(route_style)
    recorder = Recorder.new
    result = Renderer::Map::TileMosaicFetcher::Result.new(route_style: route_style)
    recorder.draw_inset_route(nil, [], 0..1, result, nil)
    recorder.drawn
  end

  test 'highlights the route in close-up boxes on our atlas map' do
    assert_equal [:band_and_line], draw_inset(:highlighter)
  end

  test 'keeps only the thin line in close-up boxes on the pale map' do
    assert_equal [:line], draw_inset(:faint)
  end

  test 'clips drawing to the box, in page coordinates' do
    pdf = Prawn::Document.new(margin: 36)
    area = Struct.new(:left, :top, :width, :height).new(10, 110, 50, 100)
    inside = false

    Recorder.new.clip_to(pdf, area) { inside = true }

    assert inside
    assert_match '46.000 46.000 50.000 100.000 re W n', pdf.state.page.content.stream.filtered_stream
  end

  test 'draws a layer of names only where the basemap has one' do
    pdf = Class.new do
      attr_reader :images

      def image(path, **)
        (@images ||= []) << path
      end
    end.new
    area = Struct.new(:left, :top, :width, :height).new(0, 100, 100, 100)
    result = Renderer::Map::TileMosaicFetcher::Result

    Recorder.new.draw_basemap_labels(pdf, result.new(labels_path: nil), area)
    Recorder.new.draw_basemap_labels(pdf, result.new(labels_path: 'names.png'), area)

    assert_equal ['names.png'], pdf.images
  end

  test 'refuses a basemap that names no route style' do
    assert_raises(KeyError) { draw_inset(nil) }
  end
end
