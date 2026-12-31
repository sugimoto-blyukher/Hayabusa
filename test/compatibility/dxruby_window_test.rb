# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/dxruby"

class DXRubyWindowTest < Minitest::Test
  def test_equal_depth_primitives_keep_their_order_around_a_sprite
    renderer = Object.new
    texture = Object.new
    texture.define_singleton_method(:close) {}
    renderer.define_singleton_method(:close) {}
    renderer.define_singleton_method(:defer_release_after_last_submit) { |&release| release.call }
    renderer.define_singleton_method(:create_texture) { |**| texture }
    batches = nil
    renderer.define_singleton_method(:render_frame) do |queue, **offset|
      batches = queue.build_2d_batches(**offset)
    end
    window = Object.new
    window.define_singleton_method(:poll_events) {}
    Window.instance_variable_set(:@renderer, renderer)
    Window.__send__(:run_frames, window, false) do
      Window.draw_box_fill(3, 4, 1, 2, [0, 255, 0, 0])
      Window.draw(10, 10, Image.new(1, 1))
      Window.draw_pixel(7, 8, C_BLUE)
      Window.close
    end

    assert_equal [nil, texture, nil], batches[:batches].map { |batch| batch[:texture] }
    vertices = batches[:vertices_bytes].unpack("e*").each_slice(8).to_a
    assert_equal [1, 2], vertices.first.take(2)
    assert_equal [4, 5], vertices[2].take(2)
    assert_equal [1, 0, 0, 1], vertices.first.last(4)
    assert_equal [8, 9], vertices[10].take(2)
  ensure
    Window.__send__(:shutdown)
  end
end
