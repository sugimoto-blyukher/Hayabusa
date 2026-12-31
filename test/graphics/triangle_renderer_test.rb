# frozen_string_literal: true

require "ffi"
require "minitest/autorun"
require "tempfile"
require_relative "../../lib/hayabusa/graphics/triangle_renderer"

class TriangleRendererTest < Minitest::Test
  Renderer = Hayabusa::Graphics::TriangleRenderer
  Context = Hayabusa::Graphics::VulkanContext

  class FakeWindow
    attr_accessor :size

    def initialize(width = 640, height = 480)
      @size = [width, height]
    end

    def pixel_size
      @size
    end
  end

  class FakeSwapchain
    attr_reader :handle, :render_pass, :render_pass_generation, :extent, :recreate_calls, :closed

    def initialize(width: 640, height: 480, ready: true)
      @handle = 100
      @render_pass = 200
      @render_pass_generation = 1
      @extent = [width, height]
      @ready = ready
      @recreate_calls = []
      @closed = false
    end

    def ready?
      @ready
    end

    def framebuffer(index)
      300 + index
    end

    def render_finished_semaphore(index)
      400 + index
    end

    def recreate(width, height)
      @recreate_calls << [width, height]
      if width <= 0 || height <= 0
        @extent = [0, 0]
        @ready = false
      else
        @extent = [width, height]
        @ready = true
      end
      @ready
    end

    def close
      @closed = true
    end
  end

  class FakeContext
    attr_reader :device, :graphics_queue, :present_queue, :graphics_queue_family,
      :waited_values, :submitted_signals, :acquire_results, :present_results,
      :wait_results, :submits, :presents, :destroyed, :on_present

    def initialize
      @device = FFI::MemoryPointer.new(:uint8, 8)
      @graphics_queue = FFI::MemoryPointer.new(:uint8, 8)
      @present_queue = FFI::MemoryPointer.new(:uint8, 8)
      @graphics_queue_family = 0
      @next_handle = 1000
      @next_cmd = 0
      @cmd_buffers = Array.new(4) { FFI::MemoryPointer.new(:uint8, 8) }
      @waited_values = []
      @submitted_signals = []
      @acquire_results = []
      @present_results = []
      @wait_results = []
      @submits = 0
      @presents = 0
      @destroyed = []
      @on_present = nil
      @closed = false
      @fns = build_fns
    end

    attr_writer :on_present

    def closed?
      @closed
    end

    def device_wait_idle; end

    def check_result!(operation, result)
      Context.check_result!(operation, result)
    end

    def device_fn(name, _args, _ret)
      @fns.fetch(name)
    end

    private

    def alloc_handle
      @next_handle += 1
    end

    def build_fns
      noop = ->(*_args) {}
      ok = ->(*_args) { Context::VK_SUCCESS }
      create_obj = lambda do |*_args, output|
        output.write_uint64(alloc_handle)
        Context::VK_SUCCESS
      end

      {
        "vkCreateCommandPool" => create_obj,
        "vkDestroyCommandPool" => ->(*_args) { @destroyed << :command_pool },
        "vkAllocateCommandBuffers" => lambda do |_dev, alloc_info, output|
          alloc_info[:commandBufferCount].times do |idx|
            output.put_pointer(idx * FFI::Pointer.size, @cmd_buffers[@next_cmd])
            @next_cmd += 1
          end
          Context::VK_SUCCESS
        end,
        "vkCreateSemaphore" => create_obj,
        "vkDestroySemaphore" => ->(*_args) { @destroyed << :semaphore },
        "vkCreatePipelineLayout" => create_obj,
        "vkDestroyPipelineLayout" => ->(*_args) { @destroyed << :pipeline_layout },
        "vkCreateShaderModule" => create_obj,
        "vkDestroyShaderModule" => noop,
        "vkCreateGraphicsPipelines" => ->(_dev, _cache, _count, _infos, _alloc, output) { output.write_uint64(alloc_handle); Context::VK_SUCCESS },
        "vkDestroyPipeline" => ->(*_args) { @destroyed << :pipeline },
        "vkWaitSemaphores" => lambda do |_dev, wait_info, _timeout|
          @waited_values << wait_info[:pValues].read_uint64
          @wait_results.shift || Context::VK_SUCCESS
        end,
        "vkAcquireNextImageKHR" => lambda do |_dev, _swapchain, _timeout, _sem, _fence, index_ptr|
          result = @acquire_results.shift || Context::VK_SUCCESS
          index_ptr.write_uint32(0)
          result
        end,
        "vkResetCommandBuffer" => ok,
        "vkBeginCommandBuffer" => ok,
        "vkCmdBeginRenderPass" => noop,
        "vkCmdBindPipeline" => noop,
        "vkCmdSetViewport" => noop,
        "vkCmdSetScissor" => noop,
        "vkCmdDraw" => noop,
        "vkCmdEndRenderPass" => noop,
        "vkEndCommandBuffer" => ok,
        "vkQueueSubmit" => lambda do |_queue, _count, submit_info, _fence|
          @submits += 1
          tl_info = Hayabusa::Graphics::VulkanTimelineSemaphoreSubmitInfo.new(submit_info[:pNext])
          @submitted_signals << tl_info[:pSignalSemaphoreValues].read_array_of_uint64(2)
          Context::VK_SUCCESS
        end,
        "vkQueuePresentKHR" => lambda do |_queue, _present_info|
          @presents += 1
          @on_present&.call
          @present_results.shift || Context::VK_SUCCESS
        end
      }
    end
  end

  def with_tempfile_bytes(bytes)
    file = Tempfile.new(["shader", ".spv"], binmode: true)
    file.write(bytes)
    file.flush
    yield file.path
  ensure
    file&.close!
  end

  def test_load_spirv_validates_existence_alignment_and_magic
    valid_bytes = Renderer.load_spirv(Renderer::DEFAULT_VERT_SHADER_PATH)
    assert_equal Renderer::SPIRV_MAGIC, valid_bytes.unpack1("V")

    assert_raises(Hayabusa::Graphics::VulkanError) do
      Renderer.load_spirv("/nonexistent/missing.spv")
    end
    with_tempfile_bytes("") do |path|
      assert_raises(Hayabusa::Graphics::VulkanError) { Renderer.load_spirv(path) }
    end
    with_tempfile_bytes([Renderer::SPIRV_MAGIC, 0, 0, 0].pack("V*")) do |path|
      assert_raises(Hayabusa::Graphics::VulkanError) { Renderer.load_spirv(path) }
    end
    with_tempfile_bytes([Renderer::SPIRV_MAGIC, 0, 0, 0, 0].pack("V*") + "\x01") do |path|
      assert_raises(Hayabusa::Graphics::VulkanError) { Renderer.load_spirv(path) }
    end
    with_tempfile_bytes([0xdeadbeef, 0, 0, 0, 0].pack("V*")) do |path|
      assert_raises(Hayabusa::Graphics::VulkanError) { Renderer.load_spirv(path) }
    end
  end

  def test_frames_in_flight_accepts_one_or_two_and_rejects_others
    [0, -1, 3, 1.5, "2"].each do |invalid|
      assert_raises(ArgumentError) do
        Renderer.new(FakeContext.new, FakeWindow.new, frames_in_flight: invalid, swapchain: FakeSwapchain.new)
      end
    end

    [1, 2].each do |valid|
      renderer = Renderer.new(FakeContext.new, FakeWindow.new, frames_in_flight: valid, swapchain: FakeSwapchain.new)
      assert_equal valid, renderer.frames_in_flight
      renderer.close
    end
  end

  def test_check_result_raises_device_lost_error
    assert_equal Context::VK_SUCCESS, Context.check_result!("op", Context::VK_SUCCESS)
    assert_raises(Hayabusa::Graphics::VulkanDeviceLostError) do
      Context.check_result!("vkQueueSubmit", Context::VK_ERROR_DEVICE_LOST)
    end
    assert_raises(Hayabusa::Graphics::VulkanError) do
      Context.check_result!("vkQueueSubmit", -1)
    end
  end

  def test_timeline_semaphore_waits_per_slot_in_flight
    context = FakeContext.new
    renderer = Renderer.new(context, FakeWindow.new, frames_in_flight: 2, swapchain: FakeSwapchain.new)

    assert_equal :rendered, renderer.draw_frame # slot 0 -> timeline 1
    assert_equal :rendered, renderer.draw_frame # slot 1 -> timeline 2
    assert_empty context.waited_values

    assert_equal :rendered, renderer.draw_frame # slot 0 waits for 1 -> timeline 3
    assert_equal :rendered, renderer.draw_frame # slot 1 waits for 2 -> timeline 4
    assert_equal [1, 2], context.waited_values
    assert_equal [[0, 1], [0, 2], [0, 3], [0, 4]], context.submitted_signals
  ensure
    renderer&.close
  end

  def test_out_of_date_and_suboptimal_trigger_recreation
    context = FakeContext.new
    window = FakeWindow.new(800, 600)
    swapchain = FakeSwapchain.new(width: 640, height: 480)
    renderer = Renderer.new(context, window, swapchain: swapchain)

    context.acquire_results << Context::VK_ERROR_OUT_OF_DATE_KHR
    assert_equal :recreated, renderer.draw_frame
    assert_equal 0, context.submits
    assert_equal [[800, 600]], swapchain.recreate_calls

    window.size = [1024, 768]
    context.acquire_results << Context::VK_SUBOPTIMAL_KHR
    assert_equal :rendered, renderer.draw_frame
    assert_equal 1, context.submits
    assert_equal 1, context.presents
    assert_equal [[800, 600], [1024, 768]], swapchain.recreate_calls
  ensure
    renderer&.close
  end

  def test_minimized_zero_size_skips_and_restores
    context = FakeContext.new
    window = FakeWindow.new(0, 0)
    swapchain = FakeSwapchain.new(width: 0, height: 0, ready: false)
    renderer = Renderer.new(context, window, swapchain: swapchain)

    assert_equal :skipped, renderer.draw_frame
    assert_equal 0, context.submits

    window.size = [640, 480]
    renderer.notify_restored
    assert_equal :rendered, renderer.draw_frame
    assert_equal 1, context.submits
    assert_equal [[640, 480]], swapchain.recreate_calls
  ensure
    renderer&.close
  end

  def test_device_lost_during_acquire_and_wait_raises_fatal_error
    context = FakeContext.new
    renderer = Renderer.new(context, FakeWindow.new, frames_in_flight: 1, swapchain: FakeSwapchain.new)

    context.acquire_results << Context::VK_ERROR_DEVICE_LOST
    assert_raises(Hayabusa::Graphics::VulkanDeviceLostError) { renderer.draw_frame }

    context.acquire_results << Context::VK_SUCCESS
    assert_equal :rendered, renderer.draw_frame

    context.wait_results << Context::VK_ERROR_DEVICE_LOST
    assert_raises(Hayabusa::Graphics::VulkanDeviceLostError) { renderer.draw_frame }
  ensure
    renderer&.close
  end

  def test_present_device_lost_is_not_swallowed_when_suboptimal_or_resized
    context = FakeContext.new
    renderer = Renderer.new(context, FakeWindow.new, frames_in_flight: 1, swapchain: FakeSwapchain.new)

    context.acquire_results << Context::VK_SUBOPTIMAL_KHR
    context.present_results << Context::VK_ERROR_DEVICE_LOST
    assert_raises(Hayabusa::Graphics::VulkanDeviceLostError) { renderer.draw_frame }
  ensure
    renderer&.close
  end

  def test_present_device_lost_is_not_swallowed_when_resized_during_present
    context = FakeContext.new
    renderer = Renderer.new(context, FakeWindow.new, frames_in_flight: 1, swapchain: FakeSwapchain.new)

    context.on_present = -> { renderer.notify_resized }
    context.present_results << Context::VK_ERROR_DEVICE_LOST
    assert_raises(Hayabusa::Graphics::VulkanDeviceLostError) { renderer.draw_frame }
  ensure
    renderer&.close
  end

  def test_out_of_date_while_minimized_returns_skipped
    context = FakeContext.new
    window = FakeWindow.new(0, 0)
    swapchain = FakeSwapchain.new(width: 640, height: 480)
    renderer = Renderer.new(context, window, swapchain: swapchain)

    context.acquire_results << Context::VK_ERROR_OUT_OF_DATE_KHR
    assert_equal :skipped, renderer.draw_frame
    assert_equal [[0, 0]], swapchain.recreate_calls
  ensure
    renderer&.close
  end

  def test_minimized_skips_even_with_positive_pixel_size_until_restored
    context = FakeContext.new
    window = FakeWindow.new(640, 480)
    swapchain = FakeSwapchain.new(width: 640, height: 480, ready: true)
    renderer = Renderer.new(context, window, swapchain: swapchain)

    renderer.notify_minimized
    assert_equal :skipped, renderer.draw_frame
    assert_equal :skipped, renderer.draw_frame
    assert_equal 0, context.submits
    assert_empty swapchain.recreate_calls

    renderer.notify_restored
    assert_equal :rendered, renderer.draw_frame
    assert_equal 1, context.submits
    assert_equal [[640, 480]], swapchain.recreate_calls
  ensure
    renderer&.close
  end

  def test_close_does_not_close_injected_swapchain
    context = FakeContext.new
    swapchain = FakeSwapchain.new
    renderer = Renderer.new(context, FakeWindow.new, frames_in_flight: 2, swapchain: swapchain)

    renderer.close
    assert renderer.closed?
    refute swapchain.closed
  end

  def test_close_continues_destroying_remaining_resources_if_swapchain_close_raises
    context = FakeContext.new
    swapchain = FakeSwapchain.new
    swapchain.define_singleton_method(:close) { raise Hayabusa::Graphics::VulkanError, "swapchain close boom" }
    renderer = Renderer.new(context, FakeWindow.new, frames_in_flight: 2, swapchain: swapchain)
    renderer.instance_variable_set(:@owns_swapchain, true)

    error = assert_raises(Hayabusa::Graphics::VulkanError) { renderer.close }
    assert_match(/swapchain close boom/, error.message)
    assert renderer.closed?
    assert_equal %i[pipeline pipeline_layout semaphore semaphore semaphore command_pool], context.destroyed
  end
end
