# frozen_string_literal: true

require "ffi"
require_relative "../../../bindings/vulkan/generated_structs"
require_relative "vulkan_context"
require_relative "gpu_allocator"
require_relative "gpu_buffer"

module Hayabusa
  module Graphics
    # Owns a 2D optimal-tiling VkImage, its device-local suballocation, and
    # its VkImageView in SHADER_READ_ONLY_OPTIMAL layout for shader sampling.
    class GpuTexture
      VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO = 14
      VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO = 15
      VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER = 45

      VK_FORMAT_R8G8B8A8_UNORM = 37
      VK_FORMAT_R8G8B8A8_SRGB = 43
      VK_FORMAT_B8G8R8A8_SRGB = 50

      VK_IMAGE_TYPE_2D = 1
      VK_IMAGE_VIEW_TYPE_2D = 1
      VK_IMAGE_TILING_OPTIMAL = 0
      VK_SHARING_MODE_EXCLUSIVE = 0
      VK_SAMPLE_COUNT_1_BIT = 0x1
      VK_COMPONENT_SWIZZLE_IDENTITY = 0
      VK_IMAGE_ASPECT_COLOR_BIT = 0x1
      VK_IMAGE_USAGE_TRANSFER_DST_BIT = 0x2
      VK_IMAGE_USAGE_SAMPLED_BIT = 0x4
      VK_IMAGE_LAYOUT_UNDEFINED = 0
      VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL = 5
      VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL = 7
      VK_QUEUE_FAMILY_IGNORED = 0xffff_ffff

      VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT = 0x1
      VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT = 0x80
      VK_PIPELINE_STAGE_TRANSFER_BIT = 0x1000
      VK_ACCESS_SHADER_READ_BIT = 0x20
      VK_ACCESS_TRANSFER_WRITE_BIT = 0x1000

      SOLID_WHITE_PIXELS = [255, 255, 255, 255].pack("C4").freeze

      attr_reader :handle, :image_view, :width, :height, :format, :gpu_bytes

      def self.solid_white(context, allocator, command_pool)
        new(context, allocator, command_pool, width: 1, height: 1, pixels: SOLID_WHITE_PIXELS)
      end

      def initialize(context, allocator, command_pool, width:, height:, pixels:, format: VK_FORMAT_R8G8B8A8_SRGB)
        validate_dimensions_and_pixels!(width, height, pixels)

        @context = context
        @device = context.device
        @allocator = allocator
        @width = width
        @height = height
        @format = format
        @handle = 0
        @image_view = 0
        @allocation = nil
        @gpu_bytes = 0
        @closed = false

        begin
          @handle = create_image(width, height, format)
          requirements = query_memory_requirements(@handle)
          @gpu_bytes = requirements[:size]
          @allocation = @allocator.allocate(
            size: requirements[:size],
            alignment: requirements[:alignment],
            memory_type_bits: requirements[:memoryTypeBits],
            required_flags: GpuAllocator::VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT,
            resource_kind: :optimal
          )
          bind_image_memory(@handle, @allocation.memory, @allocation.offset)
          upload_pixels(command_pool, pixels, initial_layout: VK_IMAGE_LAYOUT_UNDEFINED)
          @image_view = create_image_view(@handle, format)
        rescue StandardError
          close
          raise
        end
      end

      def closed?
        @closed
      end

      # Replaces texture contents in place, transitioning from SHADER_READ_ONLY_OPTIMAL
      # back to SHADER_READ_ONLY_OPTIMAL after the staging copy.
      def update_pixels(command_pool, pixels)
        raise VulkanError, "GpuTexture is closed" if @closed
        validate_dimensions_and_pixels!(@width, @height, pixels)

        upload_pixels(command_pool, pixels, initial_layout: VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL)
      end

      def close
        return if @closed

        first_error = nil
        device_alive = device_alive?
        begin
          if @image_view != 0 && device_alive
            begin
              @context.device_fn("vkDestroyImageView", [:pointer, :uint64, :pointer], :void)
                .call(@device, @image_view, FFI::Pointer::NULL)
            rescue StandardError => error
              first_error ||= error
            end
          end
          @image_view = 0

          if @handle != 0 && device_alive
            begin
              @context.device_fn("vkDestroyImage", [:pointer, :uint64, :pointer], :void)
                .call(@device, @handle, FFI::Pointer::NULL)
            rescue StandardError => error
              first_error ||= error
            end
          end
          @handle = 0

          if @allocation
            begin
              @allocator.free(@allocation)
            rescue StandardError => error
              first_error ||= error
            end
            @allocation = nil
          end
          @gpu_bytes = 0
        ensure
          @closed = true
        end

        raise first_error if first_error && $!.nil?
      end

      private

      def device_alive?
        !@context.closed? && @device && !@device.null?
      end

      def validate_dimensions_and_pixels!(width, height, pixels)
        unless width.is_a?(Integer) && width > 0 && height.is_a?(Integer) && height > 0
          raise ArgumentError, "width and height must be positive Integers"
        end

        expected = width * height * 4
        unless pixels.is_a?(String) && pixels.bytesize == expected
          actual = pixels.is_a?(String) ? pixels.bytesize : pixels.class
          raise ArgumentError, "pixels must be a String of #{expected} RGBA bytes (got #{actual})"
        end
      end

      def create_image(width, height, format)
        create_info = VulkanImageCreateInfo.new
        create_info[:sType] = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO
        create_info[:pNext] = FFI::Pointer::NULL
        create_info[:flags] = 0
        create_info[:imageType] = VK_IMAGE_TYPE_2D
        create_info[:format] = format
        create_info[:extent][:width] = width
        create_info[:extent][:height] = height
        create_info[:extent][:depth] = 1
        create_info[:mipLevels] = 1
        create_info[:arrayLayers] = 1
        create_info[:samples] = VK_SAMPLE_COUNT_1_BIT
        create_info[:tiling] = VK_IMAGE_TILING_OPTIMAL
        create_info[:usage] = VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_SAMPLED_BIT
        create_info[:sharingMode] = VK_SHARING_MODE_EXCLUSIVE
        create_info[:queueFamilyIndexCount] = 0
        create_info[:pQueueFamilyIndices] = FFI::Pointer::NULL
        create_info[:initialLayout] = VK_IMAGE_LAYOUT_UNDEFINED

        output = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateImage", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [create_info, output]
        result = fn.call(@device, create_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        @context.check_result!("vkCreateImage", result)

        handle = output.read_uint64
        raise VulkanError, "vkCreateImage returned VK_NULL_HANDLE" if handle.zero?

        handle
      end

      def query_memory_requirements(image)
        reqs = VulkanMemoryRequirements.new
        fn = @context.device_fn("vkGetImageMemoryRequirements", [:pointer, :uint64, :pointer], :void)
        keep_alive = [reqs]
        fn.call(@device, image, reqs)
        keep_alive.clear
        reqs
      end

      def bind_image_memory(image, memory, offset)
        fn = @context.device_fn("vkBindImageMemory", [:pointer, :uint64, :uint64, :uint64], :int32)
        @context.check_result!("vkBindImageMemory", fn.call(@device, image, memory, offset))
      end

      def create_image_view(image, format)
        create_info = VulkanImageViewCreateInfo.new
        create_info[:sType] = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO
        create_info[:pNext] = FFI::Pointer::NULL
        create_info[:flags] = 0
        create_info[:image] = image
        create_info[:viewType] = VK_IMAGE_VIEW_TYPE_2D
        create_info[:format] = format
        create_info[:components][:r] = VK_COMPONENT_SWIZZLE_IDENTITY
        create_info[:components][:g] = VK_COMPONENT_SWIZZLE_IDENTITY
        create_info[:components][:b] = VK_COMPONENT_SWIZZLE_IDENTITY
        create_info[:components][:a] = VK_COMPONENT_SWIZZLE_IDENTITY
        create_info[:subresourceRange][:aspectMask] = VK_IMAGE_ASPECT_COLOR_BIT
        create_info[:subresourceRange][:baseMipLevel] = 0
        create_info[:subresourceRange][:levelCount] = 1
        create_info[:subresourceRange][:baseArrayLayer] = 0
        create_info[:subresourceRange][:layerCount] = 1

        output = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateImageView", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [create_info, output]
        result = fn.call(@device, create_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        @context.check_result!("vkCreateImageView", result)

        view = output.read_uint64
        raise VulkanError, "vkCreateImageView returned VK_NULL_HANDLE" if view.zero?

        view
      end

      def upload_pixels(command_pool, pixels, initial_layout:)
        staging = nil
        in_flight_failure = false
        begin
          staging = GpuBuffer.new(
            @context,
            @allocator,
            size: pixels.bytesize,
            usage: GpuBuffer::VK_BUFFER_USAGE_TRANSFER_SRC_BIT,
            memory_flags: GpuBuffer::VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
              GpuBuffer::VK_MEMORY_PROPERTY_HOST_COHERENT_BIT
          )
          staging.write(pixels)

          copy_region = VulkanBufferImageCopy.new
          copy_region[:bufferOffset] = 0
          copy_region[:bufferRowLength] = 0
          copy_region[:bufferImageHeight] = 0
          copy_region[:imageSubresource][:aspectMask] = VK_IMAGE_ASPECT_COLOR_BIT
          copy_region[:imageSubresource][:mipLevel] = 0
          copy_region[:imageSubresource][:baseArrayLayer] = 0
          copy_region[:imageSubresource][:layerCount] = 1
          copy_region[:imageOffset][:x] = 0
          copy_region[:imageOffset][:y] = 0
          copy_region[:imageOffset][:z] = 0
          copy_region[:imageExtent][:width] = @width
          copy_region[:imageExtent][:height] = @height
          copy_region[:imageExtent][:depth] = 1

          barrier_fn = @context.device_fn(
            "vkCmdPipelineBarrier",
            [:pointer, :uint32, :uint32, :uint32, :uint32, :pointer, :uint32, :pointer, :uint32, :pointer],
            :void
          )
          copy_fn = @context.device_fn(
            "vkCmdCopyBufferToImage",
            [:pointer, :uint64, :uint64, :uint32, :uint32, :pointer],
            :void
          )

          GpuBuffer.submit_one_time(
            @context,
            command_pool,
            on_in_flight_failure: -> { in_flight_failure = true }
          ) do |cmd|
            if initial_layout == VK_IMAGE_LAYOUT_UNDEFINED
              record_image_barrier(
                barrier_fn,
                cmd,
                old_layout: VK_IMAGE_LAYOUT_UNDEFINED,
                new_layout: VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
                src_stage: VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
                dst_stage: VK_PIPELINE_STAGE_TRANSFER_BIT,
                src_access: 0,
                dst_access: VK_ACCESS_TRANSFER_WRITE_BIT
              )
            else
              record_image_barrier(
                barrier_fn,
                cmd,
                old_layout: VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
                new_layout: VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
                src_stage: VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT,
                dst_stage: VK_PIPELINE_STAGE_TRANSFER_BIT,
                src_access: VK_ACCESS_SHADER_READ_BIT,
                dst_access: VK_ACCESS_TRANSFER_WRITE_BIT
              )
            end

            keep_alive = [copy_region]
            copy_fn.call(cmd, staging.handle, @handle, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, copy_region)
            keep_alive.clear

            record_image_barrier(
              barrier_fn,
              cmd,
              old_layout: VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
              new_layout: VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
              src_stage: VK_PIPELINE_STAGE_TRANSFER_BIT,
              dst_stage: VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT,
              src_access: VK_ACCESS_TRANSFER_WRITE_BIT,
              dst_access: VK_ACCESS_SHADER_READ_BIT
            )
          end
        ensure
          # Avoid destroying staging memory if vkQueueSubmit succeeded but wait failed (e.g. DEVICE_LOST).
          staging&.close unless in_flight_failure
        end
      end

      def record_image_barrier(barrier_fn, cmd, old_layout:, new_layout:, src_stage:, dst_stage:, src_access:, dst_access:)
        barrier = VulkanImageMemoryBarrier.new
        barrier[:sType] = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER
        barrier[:pNext] = FFI::Pointer::NULL
        barrier[:srcAccessMask] = src_access
        barrier[:dstAccessMask] = dst_access
        barrier[:oldLayout] = old_layout
        barrier[:newLayout] = new_layout
        barrier[:srcQueueFamilyIndex] = VK_QUEUE_FAMILY_IGNORED
        barrier[:dstQueueFamilyIndex] = VK_QUEUE_FAMILY_IGNORED
        barrier[:image] = @handle
        barrier[:subresourceRange][:aspectMask] = VK_IMAGE_ASPECT_COLOR_BIT
        barrier[:subresourceRange][:baseMipLevel] = 0
        barrier[:subresourceRange][:levelCount] = 1
        barrier[:subresourceRange][:baseArrayLayer] = 0
        barrier[:subresourceRange][:layerCount] = 1

        keep_alive = [barrier]
        barrier_fn.call(
          cmd,
          src_stage,
          dst_stage,
          0,
          0,
          FFI::Pointer::NULL,
          0,
          FFI::Pointer::NULL,
          1,
          barrier
        )
        keep_alive.clear
      end
    end

    # Caches VkSampler handles by filter and address mode combination.
    class SamplerCache
      VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO = 31
      VK_BORDER_COLOR_FLOAT_OPAQUE_BLACK = 2
      VK_COMPARE_OP_ALWAYS = 7

      FILTERS = {
        nearest: 0,
        linear: 1
      }.freeze

      ADDRESS_MODES = {
        repeat: 0,
        clamp_to_edge: 2
      }.freeze

      def initialize(context)
        @context = context
        @device = context.device
        @samplers = {}
        @closed = false
      end

      def closed?
        @closed
      end

      def get(mag_filter: :linear, min_filter: :linear, address_mode: :clamp_to_edge)
        raise VulkanError, "SamplerCache is closed" if @closed

        mag = FILTERS.fetch(mag_filter) do
          raise ArgumentError, "unsupported mag_filter: #{mag_filter.inspect}"
        end
        min = FILTERS.fetch(min_filter) do
          raise ArgumentError, "unsupported min_filter: #{min_filter.inspect}"
        end
        addr = ADDRESS_MODES.fetch(address_mode) do
          raise ArgumentError, "unsupported address_mode: #{address_mode.inspect}"
        end

        key = [mag_filter, min_filter, address_mode]
        cached = @samplers[key]
        return cached if cached

        sampler = create_sampler(mag, min, addr)
        @samplers[key] = sampler
        sampler
      end

      def close
        return if @closed

        first_error = nil
        if !@context.closed? && @device && !@device.null? && !@samplers.empty?
          begin
            destroy_fn = @context.device_fn("vkDestroySampler", [:pointer, :uint64, :pointer], :void)
            @samplers.each_value do |sampler|
              next if sampler.nil? || sampler.zero?

              begin
                destroy_fn.call(@device, sampler, FFI::Pointer::NULL)
              rescue StandardError => error
                first_error ||= error
              end
            end
          rescue StandardError => error
            first_error ||= error
          end
        end

        @samplers.clear
        @closed = true

        raise first_error if first_error && $!.nil?
      end

      private

      def create_sampler(mag_filter, min_filter, address_mode)
        create_info = VulkanSamplerCreateInfo.new
        create_info[:sType] = VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO
        create_info[:pNext] = FFI::Pointer::NULL
        create_info[:flags] = 0
        create_info[:magFilter] = mag_filter
        create_info[:minFilter] = min_filter
        create_info[:mipmapMode] = min_filter
        create_info[:addressModeU] = address_mode
        create_info[:addressModeV] = address_mode
        create_info[:addressModeW] = address_mode
        create_info[:mipLodBias] = 0.0
        create_info[:anisotropyEnable] = 0
        create_info[:maxAnisotropy] = 1.0
        create_info[:compareEnable] = 0
        create_info[:compareOp] = VK_COMPARE_OP_ALWAYS
        create_info[:minLod] = 0.0
        create_info[:maxLod] = 0.0
        create_info[:borderColor] = VK_BORDER_COLOR_FLOAT_OPAQUE_BLACK
        create_info[:unnormalizedCoordinates] = 0

        output = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateSampler", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [create_info, output]
        result = fn.call(@device, create_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        @context.check_result!("vkCreateSampler", result)

        sampler = output.read_uint64
        raise VulkanError, "vkCreateSampler returned VK_NULL_HANDLE" if sampler.zero?

        sampler
      end
    end
  end
end
