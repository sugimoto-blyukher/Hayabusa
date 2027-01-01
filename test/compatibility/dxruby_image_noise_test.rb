# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/dxruby"

class DXRubyImageNoiseTest < Minitest::Test
  def test_seed_repeat_and_range
    Image.perlin_seed(42)
    first = Image.perlin_noise(1.25, -2.5, 3.75, 8, 16, 32)
    assert_in_delta first, Image.perlin_noise(9.25, -2.5, 3.75, 8, 16, 32), 1e-12
    Image.perlin_seed(42)
    assert_equal first, Image.perlin_noise(1.25, -2.5, 3.75, 8, 16, 32)
    Image.perlin_seed(43)
    refute_equal first, Image.perlin_noise(1.25, -2.5, 3.75, 8, 16, 32)
    assert_operator first, :>=, 0
    assert_operator first, :<=, 1
  end

  def test_octaves_match_custom_layers
    Image.perlin_seed(0)
    octave = Image.octave_perlin_noise(0.25, 0.5, 0.75, 3, 0.5)
    custom = Image.custom_perlin_noise(0.25, 0.5, 0.75, [[1, 1], [2, 0.5], [4, 0.25]])
    assert_in_delta octave, custom, 1e-12
    assert_raises(ArgumentError) { Image.perlin_noise(0, 0, 0, 0) }
  end
end
