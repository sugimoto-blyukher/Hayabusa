# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/dxruby"

class DXRubyImageTest < Minitest::Test
  def test_pixels_slice_and_copy_are_independent
    image = Image.new(2, 2, C_RED)
    image[1, 1] = [100, 1, 2, 3]
    assert_equal [100, 1, 2, 3], image[1, 1]
    assert image.compare(1, 1, [1, 2, 3])
    copy = image.slice(1, 1, 1, 1)
    copy.clear
    assert_equal [100, 1, 2, 3], image[1, 1]
    assert_equal C_DEFAULT, copy[0, 0]
    assert_equal image[0, 0], image.dup[0, 0]
    image.dispose
    assert image.disposed?
    assert_raises(RuntimeError) { image.width }
  end

  def test_png_memory_load_converts_rgba_to_argb
    png = Hayabusa::Assets::PngDecoder.encode_rgba(1, 1, [10, 20, 30, 40].pack("C4"))
    assert_equal [40, 10, 20, 30], Image.load_from_file_in_memory(png)[0, 0]
  end

  def test_tiles_color_key_and_clipped_fill
    image = Image.new(4, 2, C_BLUE)
    image.box_fill(-2, 0, 1, 1, C_GREEN)
    image.set_color_key([10, 0, 255, 0])
    left, right = image.slice_tiles(2, 1)
    assert_equal [0, 0, 255, 0], left[1, 1]
    assert_equal C_BLUE, right[0, 0]
    assert_raises(ArgumentError) { image.slice_tiles(5, 1) }
  end

  def test_png_file_crop
    require "tmpdir"
    Dir.mktmpdir do |dir|
      path = File.join(dir, "pixels.png")
      File.binwrite(path, Hayabusa::Assets::PngDecoder.encode_rgba(2, 1, [1, 2, 3, 4, 5, 6, 7, 8].pack("C*")))
      image = Image.load(path, 1, 0, 1, 1)
      assert_equal [8, 5, 6, 7], image[0, 0]
    end
  end

  def test_frozen_image_rejects_writes_before_pixels_change
    image = Image.new(1, 1, C_RED).freeze
    assert_raises(FrozenError) { image[0, 0] = C_WHITE }
    assert_raises(FrozenError) { image.set_color_key(C_RED) }
    assert_raises(FrozenError) { image.box_fill(0, 0, 0, 0, C_BLUE) }
    assert_equal C_RED, image[0, 0]
  end

  def test_flat_argb_data_and_clone
    image = Image.create_from_array(1, 2, C_RED + C_GREEN)
    copy = image.clone
    assert_equal 2, copy.height
    copy[0, 1] = C_BLUE
    assert_equal C_GREEN, image[0, 1]
    assert_equal C_BLUE, copy[0, 1]
  end
end
