# frozen_string_literal: true

require "ffi"
require "minitest/autorun"
require_relative "../../lib/hayabusa/graphics/gpu_texture"
require_relative "../../lib/hayabusa/graphics/render_target"

class RenderTargetTest < Minitest::Test
  Buffer = Hayabusa::Graphics::GpuBuffer
  Texture = Hayabusa::Graphics::GpuTexture
  SamplerCache = Hayabusa::Graphics::SamplerCache
  RenderTarget = Hayabusa::Graphics::OffscreenRenderTarget
  Allocator = Hayabusa::Graphics::GpuAllocator

  class FakeContext
    attr_reader :device, :physical_device, :calls
    attr_accessor :fail_create_image

    def initialize(optimal_features_by_format: {})
      @device = FFI::MemoryPointer.new(:char, 8)
      @physical_device = FFI::MemoryPointer.new(:char, 8)
      @optimal_features = optimal_features_by_format
      @next_handle = 10
      @calls = []
      @fail_create_image = false
    end

    def closed?
      false
    end

    def check_result!(operation, result)
      Hayabusa::Graphics::VulkanContext.check_result!(operation, result)
    end

    def instance_fn(name, _args, _ret)
      raise "unexpected instance_fn: #{name}" unless name == "vkGetPhysicalDeviceFormatProperties"

      lambda do |_phys, format, props_buf|
        features = @optimal_features.fetch(format, 0)
        props_buf.put_uint32(RenderTarget::VK_FORMAT_PROPERTIES_OPTIMAL_TILING_FEATURES_OFFSET, features)
      end
    end

    def device_fn(name, _args, _ret)
      case name
      when "vkCreateBuffer", "vkCreateImage", "vkCreateImageView", "vkCreateRenderPass", "vkCreateFramebuffer", "vkCreateSampler"
        lambda do |_dev, _info, _alloc, out_ptr|
          return -2 if name == "vkCreateImage" && @fail_create_image

          handle = @next_handle
          @next_handle += 1
          @calls << [name, handle]
          out_ptr.write_uint64(handle)
          0
        end
      when "vkGetBufferMemoryRequirements", "vkGetImageMemoryRequirements"
        lambda do |_dev, _handle, reqs|
          reqs[:size] = 256
          reqs[:alignment] = 64
          reqs[:memoryTypeBits] = 0b11
        end
      when "vkBindBufferMemory", "vkBindImageMemory"
        lambda { |_dev, _handle, _mem, _offset| 0 }
      when "vkDestroyBuffer", "vkDestroyImage", "vkDestroyImageView", "vkDestroyRenderPass", "vkDestroyFramebuffer", "vkDestroySampler"
        lambda do |_dev, handle, _alloc|
          @calls << [name, handle]
        end
      else
        raise "unexpected device_fn: #{name}"
      end
    end
  end

  class FakeAllocation
    attr_reader :memory, :offset, :host_visible

    def initialize(host_visible:)
      @memory = 1
      @offset = 0
      @host_visible = host_visible
    end

    def host_visible?
      @host_visible
    end

    def mapped_ptr
      nil
    end
  end

  class FakeAllocator
    attr_reader :freed

    def initialize(host_visible: false)
      @host_visible = host_visible
      @freed = []
    end

    def allocate(size:, alignment:, memory_type_bits:, required_flags:, preferred_flags: 0, resource_kind: :linear)
      FakeAllocation.new(host_visible: @host_visible)
    end

    def free(allocation)
      @freed << allocation
    end
  end

  def test_choose_depth_format_uses_priority_order_and_fails_when_unsupported
    depth_bit = RenderTarget::VK_FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT_BIT

    ctx_d32 = FakeContext.new(optimal_features_by_format: {
      RenderTarget::VK_FORMAT_D32_SFLOAT => depth_bit,
      RenderTarget::VK_FORMAT_D24_UNORM_S8_UINT => depth_bit
    })
    assert_equal RenderTarget::VK_FORMAT_D32_SFLOAT, RenderTarget.choose_depth_format(ctx_d32)

    ctx_d24 = FakeContext.new(optimal_features_by_format: {
      RenderTarget::VK_FORMAT_D24_UNORM_S8_UINT => depth_bit,
      RenderTarget::VK_FORMAT_D16_UNORM => depth_bit
    })
    assert_equal RenderTarget::VK_FORMAT_D24_UNORM_S8_UINT, RenderTarget.choose_depth_format(ctx_d24)

    ctx_none = FakeContext.new(optimal_features_by_format: {})
    assert_raises(Hayabusa::Graphics::VulkanError) { RenderTarget.choose_depth_format(ctx_none) }
  end

  def test_gpu_buffer_validates_arguments_and_closes_in_order
    ctx = FakeContext.new
    allocator = FakeAllocator.new(host_visible: false)

    assert_raises(ArgumentError) do
      Buffer.new(ctx, allocator, size: 0, usage: Buffer::VK_BUFFER_USAGE_VERTEX_BUFFER_BIT, memory_flags: Allocator::VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)
    end

    buf = Buffer.new(
      ctx,
      allocator,
      size: 16,
      usage: Buffer::VK_BUFFER_USAGE_VERTEX_BUFFER_BIT,
      memory_flags: Allocator::VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT
    )

    assert_raises(Hayabusa::Graphics::VulkanError) { buf.write("abcd") }
    assert_raises(ArgumentError) { buf.upload_via_staging(1, "abcd") }

    handle = buf.handle
    ctx.calls.clear
    buf.close
    buf.close
    assert buf.closed?
    assert_equal [["vkDestroyBuffer", handle]], ctx.calls
    assert_equal 1, allocator.freed.length
  end

  def test_gpu_texture_validates_dimensions_and_pixel_byte_count
    ctx = FakeContext.new
    allocator = FakeAllocator.new

    assert_raises(ArgumentError) { Texture.new(ctx, allocator, 1, width: 0, height: 1, pixels: "") }
    assert_raises(ArgumentError) { Texture.new(ctx, allocator, 1, width: 2, height: 2, pixels: "\x00" * 15) }
    assert_empty ctx.calls
  end

  def test_sampler_cache_reuses_entries_and_validates_options
    ctx = FakeContext.new
    cache = SamplerCache.new(ctx)

    s1 = cache.get(mag_filter: :linear, min_filter: :linear, address_mode: :clamp_to_edge)
    s2 = cache.get(mag_filter: :linear, min_filter: :linear, address_mode: :clamp_to_edge)
    s3 = cache.get(mag_filter: :nearest, min_filter: :nearest, address_mode: :repeat)

    assert_equal s1, s2
    refute_equal s1, s3
    assert_raises(ArgumentError) { cache.get(mag_filter: :cubic) }
    assert_raises(ArgumentError) { cache.get(address_mode: :mirror) }

    ctx.calls.clear
    cache.close
    cache.close
    assert_equal 2, ctx.calls.count { |name, _| name == "vkDestroySampler" }
  end

  def test_render_target_validates_size_and_destroys_in_reverse_order
    depth_bit = RenderTarget::VK_FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT_BIT
    ctx = FakeContext.new(optimal_features_by_format: { RenderTarget::VK_FORMAT_D32_SFLOAT => depth_bit })
    allocator = FakeAllocator.new

    assert_raises(ArgumentError) { RenderTarget.new(ctx, allocator, width: 0, height: 100) }
    target = RenderTarget.new(ctx, allocator, width: 320, height: 240, with_depth: true)
    assert_equal [320, 240], target.extent
    assert target.with_depth?
    assert_raises(ArgumentError) { target.recreate(-1, 240) }

    ctx.calls.clear
    target.close
    target.close
    assert target.closed?

    destroyed = ctx.calls.map(&:first)
    assert_equal [
      "vkDestroyFramebuffer",
      "vkDestroyImageView",
      "vkDestroyImageView",
      "vkDestroyImage",
      "vkDestroyImage",
      "vkDestroyRenderPass"
    ], destroyed
    assert_equal 2, allocator.freed.length
  end

  def test_render_target_assigns_monotonic_render_pass_ids
    depth_bit = RenderTarget::VK_FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT_BIT
    ctx = FakeContext.new(optimal_features_by_format: { RenderTarget::VK_FORMAT_D32_SFLOAT => depth_bit })
    allocator = FakeAllocator.new

    first = RenderTarget.new(ctx, allocator, width: 64, height: 64, with_depth: false)
    second = RenderTarget.new(ctx, allocator, width: 64, height: 64, with_depth: true)

    assert_operator first.render_pass_id, :>, 0
    assert_operator second.render_pass_id, :>, first.render_pass_id

    first.close
    second.close
    assert_equal 0, first.render_pass_id
    assert_equal 0, second.render_pass_id
  end

  def test_render_target_recreate_preserves_old_state_on_failure
    depth_bit = RenderTarget::VK_FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT_BIT
    ctx = FakeContext.new(optimal_features_by_format: { RenderTarget::VK_FORMAT_D32_SFLOAT => depth_bit })
    allocator = FakeAllocator.new

    target = RenderTarget.new(ctx, allocator, width: 128, height: 96, with_depth: true)
    old_color = target.color_image
    old_fb = target.framebuffer
    old_extent = target.extent

    ctx.fail_create_image = true
    assert_raises(Hayabusa::Graphics::VulkanError) { target.recreate(256, 192) }

    assert_equal old_extent, target.extent
    assert_equal old_color, target.color_image
    assert_equal old_fb, target.framebuffer

    target.close
  end
end
