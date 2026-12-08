# frozen_string_literal: true

# Minitest 6 no longer ships minitest/mock, so class methods are swapped by hand.
module ClassMethodStubbing
  # Replaces a class method (with a lambda) for the block and always puts the
  # original back, even if the block raises.
  def with_class_method(klass, name, replacement)
    original = klass.method(name)
    klass.define_singleton_method(name, &replacement)
    yield
  ensure
    klass.define_singleton_method(name, original)
  end
end
