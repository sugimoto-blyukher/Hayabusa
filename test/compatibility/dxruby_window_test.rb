# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/dxruby"

class DXRubyWindowTest < Minitest::Test
  def setup
    renderer = Object.new
    @texture = Object.new
    @texture.define_singleton_method(:close) {}
    texture = @texture
    renderer.define_singleton_method(:close) {}
    renderer.define_singleton_method(:defer_release_after_last_submit) { |&release| release.call }
    renderer.define_singleton_method(:create_texture) { |**| texture }
    frames = @frames = []
    renderer.define_singleton_method(:render_frame) do |queue, **offset|
      frames << queue.build_2d_batches(**offset)
    end
    window = Object.new
    window.define_singleton_method(:poll_events) {}
    window.define_singleton_method(:close) {}
    Window.instance_variable_set(:@window, window)
    Window.instance_variable_set(:@closed, false)
    Window.instance_variable_set(:@renderer, renderer)
    Window.instance_variable_set(:@queue, Hayabusa::Renderer::RenderQueue.new)
    Window.instance_variable_set(:@commands, [])
    Window.instance_variable_set(:@disposals, [])
    Window.instance_variable_set(:@textures, {})
    Window.instance_variable_set(:@decided, 0)
    Window.instance_variable_set(:@frame_count, 0)
    %i[started frame_start fps_start].each do |key|
      Window.instance_variable_set("@#{key}", Process.clock_gettime(Process::CLOCK_MONOTONIC))
    end
  end

  def teardown
    Window.before_call.clear
    Window.after_call.clear
    Window.close
  end

  def test_equal_depth_primitives_keep_their_order_around_a_sprite
    Window.loop do
      Window.draw_box_fill(3, 4, 1, 2, [0, 255, 0, 0])
      Window.draw(10, 10, Image.new(1, 1))
      Window.draw_pixel(7, 8, C_BLUE)
      Window.close
    end

    batches = @frames.first
    assert_equal [nil, @texture, nil], batches[:batches].map { |batch| batch[:texture] }
    vertices = batches[:vertices_bytes].unpack("e*").each_slice(8).to_a
    assert_equal [1, 2], vertices.first.take(2)
    assert_equal [4, 5], vertices[2].take(2)
    assert_equal [1, 0, 0, 1], vertices.first.last(4)
    assert_equal [8, 9], vertices[10].take(2)
  end

  def test_manual_input_update_and_draw_reservations
    order = []
    Window.before_call[:first] = -> { order << :before }
    Window.after_call[:last] = -> { order << :after }
    refute Input.update
    time = Window.running_time
    Window.draw_pixel(1, 2, C_RED)
    Window.decide
    Window.draw_pixel(5, 6, C_GREEN)
    Window.discard
    Window.update
    assert_equal %i[before after], order
    assert_equal time, Window.running_time
    assert_equal 2, @frames.first[:triangle_count]
  end

  def test_tile_wrapping_and_morph_subdivision
    image = Image.new(4, 4)
    Window.draw_tile(nil, nil, [[0]], [[image]], -1, 0, 1, 1)
    Window.draw_morph(0, 0, 8, 0, 12, 8, 0, 8, image, dividex: 2, dividey: 2)
    Window.update
    vertices = @frames.first[:vertices_bytes].unpack("e*").each_slice(8).to_a
    assert_equal [-3, 0], vertices.first.take(2)
    assert_equal [1, 0], vertices[4].take(2)
    assert_equal [5, 4, 0.5, 0.5], vertices[10].take(4)
    assert_equal 12, @frames.first[:triangle_count]
  end

  def test_shared_tiles_use_sheet_uvs_until_edited
    require "tmpdir"
    Dir.mktmpdir do |dir|
      path = File.join(dir, "tiles.png")
      Image.new(4, 2, C_RED).save(path)
      a, b = Image.load_tiles(path, 2, 1)
      Window.draw(0, 0, a)
      Window.draw(2, 0, b)
      Window.update
      vertices = @frames.first[:vertices_bytes].unpack("e*").each_slice(8).to_a
      assert_equal [0.5, 0], vertices[4][2, 2]
      assert_equal 1, @frames.first[:batches].length
      b.fill(C_BLUE)
      Window.draw(2, 0, b)
      Window.update
      assert_equal [0, 0], @frames.last[:vertices_bytes].unpack("e*")[2, 2]
      assert_equal C_RED, a[0, 0]
    end
  end

  def test_failed_delayed_disposal_still_releases_other_images_and_renderer
    image = Image.new(1, 1)
    closed = false
    Window.instance_variable_get(:@renderer).define_singleton_method(:close) { closed = true }
    Image.new(1, 1).freeze.delayed_dispose
    image.delayed_dispose
    assert_raises(FrozenError) { Window.close }
    assert image.disposed?
    assert closed
    refute Window.created?
  end

  def test_close_in_manual_after_call_stops_before_presentation
    Window.after_call[:stop] = -> { Window.close }
    Window.update
    assert Window.closed?
    assert_empty @frames
  end
end
