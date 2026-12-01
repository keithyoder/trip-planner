# frozen_string_literal: true

# Stands in for OpenRouteService, so a test never calls the API.
module FakeOrsHelpers
  # Answers every request with the block's result and remembers the paths asked for.
  class Client
    attr_reader :paths

    def initialize(&answer)
      @answer = answer
      @paths = []
    end

    def post(path, body)
      @paths << path
      @answer.call(path, body)
    end
  end

  def with_ors(client)
    OpenRouteService.define_singleton_method(:new) { |*| client }
    yield
  ensure
    OpenRouteService.singleton_class.remove_method(:new)
  end
end
