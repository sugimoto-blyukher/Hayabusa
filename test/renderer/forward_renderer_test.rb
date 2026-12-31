# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/hayabusa/renderer/forward_renderer"

class ForwardRendererTest < Minitest::Test
  Renderer = Hayabusa::Renderer::ForwardRenderer

  def test_validate_frames_in_flight_accepts_one_or_two
    assert_nil Renderer.validate_frames_in_flight!(1)
    assert_nil Renderer.validate_frames_in_flight!(2)
    assert_raises(ArgumentError) { Renderer.validate_frames_in_flight!(0) }
    assert_raises(ArgumentError) { Renderer.validate_frames_in_flight!(3) }
    assert_raises(ArgumentError) { Renderer.validate_frames_in_flight!("2") }
  end

  def test_pipeline_cache_key_distinguishes_state_dimensions
    base = Renderer.pipeline_cache_key(:mesh3d, 10, 1, true, true, :opaque)
    assert_equal [:mesh3d, 10, 1, true, true, :opaque], base
    refute_equal base, Renderer.pipeline_cache_key(:sprite2d, 10, 1, true, true, :opaque)
    refute_equal base, Renderer.pipeline_cache_key(:mesh3d, 11, 1, true, true, :opaque)
    refute_equal base, Renderer.pipeline_cache_key(:mesh3d, 10, 2, true, true, :opaque)
    refute_equal base, Renderer.pipeline_cache_key(:mesh3d, 10, 1, true, false, :opaque)
    refute_equal base, Renderer.pipeline_cache_key(:mesh3d, 10, 1, true, true, :alpha)

    assert_raises(ArgumentError) { Renderer.pipeline_cache_key(:unknown, 10, 1, true, true, :opaque) }
    assert_raises(ArgumentError) { Renderer.pipeline_cache_key(:mesh3d, 10, 1, true, true, :multiply) }
  end

  def test_blend_state_for_matches_supported_modes
    opaque = Renderer.blend_state_for(:opaque)
    assert_equal 0, opaque[:blend_enable]

    alpha = Renderer.blend_state_for(:alpha)
    assert_equal 1, alpha[:blend_enable]
    assert_equal Renderer::VK_BLEND_FACTOR_SRC_ALPHA, alpha[:src_color]
    assert_equal Renderer::VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA, alpha[:dst_color]
    assert_equal Renderer::VK_BLEND_OP_ADD, alpha[:color_op]

    add = Renderer.blend_state_for(:add)
    assert_equal Renderer::VK_BLEND_FACTOR_SRC_ALPHA, add[:src_color]
    assert_equal Renderer::VK_BLEND_FACTOR_ONE, add[:dst_color]
    assert_equal Renderer::VK_BLEND_OP_ADD, add[:color_op]

    sub = Renderer.blend_state_for(:sub)
    assert_equal Renderer::VK_BLEND_FACTOR_SRC_ALPHA, sub[:src_color]
    assert_equal Renderer::VK_BLEND_FACTOR_ONE, sub[:dst_color]
    assert_equal Renderer::VK_BLEND_OP_REVERSE_SUBTRACT, sub[:color_op]

    assert_raises(ArgumentError) { Renderer.blend_state_for(:invalid) }
  end

  def test_deferred_release_queue_reaps_by_timeline_value_and_flushes_on_close
    queue = Renderer::DeferredReleaseQueue.new
    released = []

    queue.push(2) { released << :second }
    queue.push(1) { released << :first }
    queue.push(5) { released << :fifth }
    assert_equal 3, queue.size

    queue.reap(0)
    assert_empty released

    queue.reap(2)
    assert_equal %i[second first], released
    assert_equal 1, queue.size

    queue.flush_all
    assert_equal %i[second first fifth], released
    assert_equal 0, queue.size
  end

  def test_deferred_release_queue_runs_remaining_callbacks_after_error
    queue = Renderer::DeferredReleaseQueue.new
    released = []

    queue.push(1) { raise "cleanup boom" }
    queue.push(1) { released << :still_ran }

    assert_raises(RuntimeError) { queue.reap(1) }
    assert_equal [:still_ran], released
    assert_equal 0, queue.size
  end

  def test_effective_blend_mode_promotes_translucent_opaque_material_to_alpha
    translucent_opaque = Hayabusa::Renderer::Material.new(color: [1.0, 1.0, 1.0, 0.5], blend_mode: :opaque)
    solid_opaque = Hayabusa::Renderer::Material.new(color: [1.0, 1.0, 1.0, 1.0], blend_mode: :opaque)
    additive = Hayabusa::Renderer::Material.new(color: [1.0, 1.0, 1.0, 0.5], blend_mode: :add)

    assert_equal :alpha, Renderer.effective_blend_mode(translucent_opaque, transparent_pass: true)
    assert_equal :opaque, Renderer.effective_blend_mode(solid_opaque, transparent_pass: false)
    assert_equal :add, Renderer.effective_blend_mode(additive, transparent_pass: true)
  end

  def test_defer_release_executes_immediately_when_closed
    renderer = Renderer.allocate
    renderer.instance_variable_set(:@closed, true)
    renderer.instance_variable_set(:@deferred_releases, Renderer::DeferredReleaseQueue.new)
    executed = false

    renderer.defer_release(99) { executed = true }

    assert executed
    assert_equal 0, renderer.instance_variable_get(:@deferred_releases).size
  end
end
