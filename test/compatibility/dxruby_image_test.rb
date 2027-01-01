# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/dxruby"

class DXRubyImageTest < Minitest::Test
  def test_hls_wraps_hue_preserves_alpha_and_leaves_source_untouched
    image = Image.new(1, 1, [80, 255, 0, 0])
    assert_equal [80, 0, 255, 0], image.change_hls(120, 0, 0)[0, 0]
    assert_equal [80, 0, 0, 255], image.change_hls(-120, 0, 0)[0, 0]
    assert_equal [80, 128, 128, 128], image.change_hls(0, 0, -100)[0, 0]
    assert_equal [80, 255, 255, 255], image.change_hls(0, 100, 0)[0, 0]
    assert_equal [80, 0, 0, 0], image.change_hls(0, -100, 0)[0, 0]
    assert_equal [80, 255, 0, 0], image[0, 0]
    gray = Image.new(1, 1, [64, 64, 64])
    assert_equal gray[0, 0], gray.change_hls(360, 0, 0)[0, 0]
  end

  def test_circle_outline_and_clipped_fill
    image = Image.new(7, 7)
    image.circle(3, 3, 3, C_GREEN)
    assert_equal C_GREEN, image[0, 3]
    assert_equal C_DEFAULT, image[3, 3]
    image.circle_fill(0, 0, 2, C_RED)
    assert_equal C_RED, image[1, 1]
    assert_equal C_DEFAULT, image[2, 2]
    image.circle_fill(3, 3, 0, C_BLUE)
    assert_equal C_BLUE, image[3, 3]
  end

  def test_large_line_is_clipped_before_rasterization
    image = Image.new(3, 3)
    image.line(-1_000_000_000, -1_000_000_000, 1_000_000_000, 1_000_000_000, C_RED)
    assert_equal C_RED, image[2, 2]
    assert_equal C_DEFAULT, image[1, 0]
  end

  def test_clipped_primitives_and_degenerate_triangles
    image = Image.new(4, 4)
    image.line(-2, 1, 2, 1, C_RED)
    assert_equal C_RED, image[0, 1]
    assert_equal C_DEFAULT, image[3, 1]
    image.box(0, 0, 3, 3, C_BLUE)
    assert_equal C_BLUE, image[3, 3]
    image.triangle_fill(0, 0, 3, 0, 0, 3, C_GREEN)
    assert_equal C_GREEN, image[1, 1]
    assert_equal C_BLUE, image[3, 3]
    image.triangle_fill(1, 2, 2, 2, 3, 2, C_RED)
    assert_equal C_RED, image[2, 2]
  end

  def test_alpha_draw_clips_and_blends
    background = Image.new(2, 1, C_BLUE)
    source = Image.new(2, 1, [128, 255, 0, 0])
    background.draw(-1, 0, source)
    assert_equal [255, 128, 0, 127], background[0, 0]
    assert_equal C_BLUE, background[1, 0]
    assert_raises(ArgumentError) { background.draw(0, 0, background) }
    background.clear
    background.draw(0, 0, source)
    assert_equal source[0, 0], background[0, 0]
  end

  def test_save_and_reload_png
    require "tmpdir"
    Dir.mktmpdir do |dir|
      path = File.join(dir, "test.png")
      image = Image.new(1, 1, [128, 12, 34, 56])
      image.save(path)
      assert_equal image[0, 0], Image.load(path)[0, 0]
    end
  end

  def test_flush_preserves_transparent_pixels_and_original_alpha_for_rgb
    image = Image.create_from_array(2, 1, [0, 5, 6, 7, 100, 1, 2, 3])
    assert_equal [0, 5, 6, 7], image.flush([9, 8, 7])[0, 0]
    assert_equal [100, 9, 8, 7], image.flush([9, 8, 7])[1, 0]
    assert_equal [200, 9, 8, 7], image.flush([200, 9, 8, 7])[1, 0]
    assert_equal [100, 1, 2, 3], image[1, 0]
  end

  def test_copy_rect_clips_source_and_destination
    source = Image.create_from_array(2, 1, C_RED + C_BLUE)
    target = Image.new(2, 1, C_BLACK)
    target.copy_rect(-1, 0, source)
    assert_equal C_BLUE, target[0, 0]
    assert_equal C_BLACK, target[1, 0]
    assert_raises(ArgumentError) { target.copy_rect(0, 0, target) }
    assert_raises(FrozenError) { target.freeze.copy_rect(0, 0, source) }
  end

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
