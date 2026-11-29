# frozen_string_literal: true

require 'test_helper'

class SignalLegendTest < ActiveSupport::TestCase
  class Page
    include Renderer::Map::Decorations

    def initialize(statuses)
      @locale = 'pt'
      @signal_stretches = statuses.map { |status| NetworkCoverage::RouteSignal::Stretch.new(status: status) }
    end
  end

  def labels(*statuses)
    pdf = Prawn::Document.new
    Page.new(statuses).legend_entries(pdf).map(&:label)
  end

  test 'names only the colours on this route, best first' do
    assert_equal ['Sinal Claro 4G', 'Sem sinal'], labels(:no_signal, :signal, :no_signal)
    assert_equal ['Sem dados de cobertura'], labels(:no_data)
  end

  test 'every signal colour has a label in each language' do
    Renderer::Map::DrawingPrimitives::SIGNAL_PAINTS.each_key do |status|
      %w[en es pt].each { |locale| assert I18n.exists?("day_plan.signal.#{status}", locale.to_sym) }
    end
  end
end
