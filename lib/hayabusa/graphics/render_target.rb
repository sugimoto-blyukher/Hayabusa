# frozen_string_literal: true

require "ffi"
require_relative "../../../bindings/vulkan/generated_structs"
require_relative "vulkan_context"
require_relative "gpu_allocator"

module Hayabusa
  module Graphics
    # Offscreen color (+ optional depth) render target whose color image ends
    # in SHADER_READ_ONLY_OPTIMAL for zero-copy ImGui preview and RenderTarget reuse.
    class OffscreenRenderTarget
      VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO = 14
      VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO = 15
      VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO = 38
      VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO = 37

      VK_FORMAT_B8G8R8A8_SRGB = 50
      VK_FORMAT_D32_SFLOAT = 126
      VK_FORMAT_D24_UNORM_S8_UINT = 129
      VK_FORMAT_D16_UNORM = 124
      DEPTH_FORMAT_CANDIDATES = [
        VK_FORMAT_D32_SFLOAT,
        VK_FORMAT_D24_UNORM_S8_UINT,
        VK_FORMAT_D16_UNORM
      ].freeze

      VK_FORMAT_PROPERTIES_SIZE = 12
      VK_FORMAT_PROPERTIES_OPTIMAL_TILING_FEATURES_OFFSET = 4
      VK_FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT_BIT = 0x200

      VK_IMAGE_TYPE_2D = 1
      VK_IMAGE_VIEW_TYPE_2D = 1
      VK_IMAGE_TILING_OPTIMAL = 0
      VK_SHARING_MODE_EXCLUSIVE = 0
      VK_SAMPLE_COUNT_1_BIT = 0x1
      VK_COMPONENT_SWIZZLE_IDENTITY = 0
      VK_IMAGE_ASPECT_COLOR_BIT = 0x1
      VK_IMAGE_ASPECT_DEPTH_BIT = 0x2

      VK_IMAGE_USAGE_TRANSFER_SRC_BIT = 0x1
      VK_IMAGE_USAGE_SAMPLED_BIT = 0x4
      VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT = 0x10
      VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT = 0x20

      VK_ATTACHMENT_LOAD_OP_CLEAR = 1
      VK_ATTACHMENT_LOAD_OP_DONT_CARE = 2
      VK_ATTACHMENT_STORE_OP_STORE = 0
      VK_ATTACHMENT_STORE_OP_DONT_CARE = 1

      VK_IMAGE_LAYOUT_UNDEFINED = 0
      VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL = 2
      VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL = 3
      VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL = 5

      VK_PIPELINE_BIND_POINT_GRAPHICS = 0
      VK_SUBPASS_EXTERNAL = 0xffff_ffff
      VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT = 0x80
      VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT = 0x100
      VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT = 0x200
      VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT = 0x400
      VK_PIPELINE_STAGE_TRANSFER_BIT = 0x1000
      VK_ACCESS_SHADER_READ_BIT = 0x20
      VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT = 0x100
      VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT = 0x400
      VK_ACCESS_TRANSFER_READ_BIT = 0x800

      Attachments = Struct.new(
        :width,
        :height,
        :color_image,
        :color_allocation,
        :color_image_view,
        :depth_image,
        :depth_allocation,
        :depth_image_view,
        :framebuffer,
        keyword_init: true
      )

      @render_pass_id_mutex = Mutex.new
      @next_render_pass_id = 0

      def self.next_render_pass_id
        @render_pass_id_mutex.synchronize { @next_render_pass_id += 1 }
      end

      attr_reader :width, :height, :color_image, :color_image_view, :depth_image_view,
        :render_pass, :render_pass_id, :framebuffer, :color_format, :depth_format

      def self.choose_depth_format(context, candidates: DEPTH_FORMAT_CANDIDATES)
        fn = context.instance_fn("vkGetPhysicalDeviceFormatProperties", [:pointer, :uint32, :pointer], :void)
        props = FFI::MemoryPointer.new(:char, VK_FORMAT_PROPERTIES_SIZE)

        candidates.each do |format|
          fn.call(context.physical_device, format, props)
          optimal_features = props.get_uint32(VK_FORMAT_PROPERTIES_OPTIMAL_TILING_FEATURES_OFFSET)
          return format if (optimal_features & VK_FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT_BIT) != 0
        end

        raise VulkanError, "no supported depth attachment format found (tried #{candidates.inspect})"
      end

      def initialize(context, allocator, width:, height:, color_format: VK_FORMAT_B8G8R8A8_SRGB, with_depth: true)
        validate_dimensions!(width, height)

        @context = context
        @device = context.device
        @allocator = allocator
        @color_format = color_format
        @with_depth = !!with_depth
        @depth_format = nil
        @width = 0
        @height = 0
        @color_image = 0
        @color_allocation = nil
        @color_image_view = 0
        @depth_image = 0
        @depth_allocation = nil
        @depth_image_view = 0
        @render_pass = 0
        @render_pass_id = 0
        @framebuffer = 0
        @closed = false

        begin
          @depth_format = self.class.choose_depth_format(@context) if @with_depth
          @render_pass = create_render_pass
          @render_pass_id = self.class.next_render_pass_id
          assign_attachments(build_attachments(width, height))
        rescue StandardError
          close
          raise
        end
      end

      def with_depth?
        @with_depth
      end

      def closed?
        @closed
      end

      def extent
        [@width, @height]
      end

      # Callers must ensure previously submitted GPU work referencing the old
      # attachments has completed before calling recreate.
      def recreate(new_width, new_height)
        raise VulkanError, "OffscreenRenderTarget is closed" if @closed
        validate_dimensions!(new_width, new_height)
        return extent if new_width == @width && new_height == @height

        # Build replacements before releasing old attachments so failures keep the target valid.
        new_attachments = build_attachments(new_width, new_height)
        old_attachments = current_attachments
        assign_attachments(new_attachments)
        destroy_attachments(old_attachments)
        extent
      end

      def close
        return if @closed

        first_error = nil
        begin
          begin
            old_attachments = current_attachments
            assign_attachments(nil)
            destroy_attachments(old_attachments)
          rescue StandardError => error
            first_error ||= error
          end

          if @render_pass != 0 && device_alive?
            begin
              @context.device_fn("vkDestroyRenderPass", [:pointer, :uint64, :pointer], :void)
                .call(@device, @render_pass, FFI::Pointer::NULL)
            rescue StandardError => error
              first_error ||= error
            end
          end
          @render_pass = 0
          @render_pass_id = 0
        ensure
          @closed = true
        end

        raise first_error if first_error && $!.nil?
      end

      private

      def device_alive?
        !@context.closed? && @device && !@device.null?
      end

      def validate_dimensions!(width, height)
        unless width.is_a?(Integer) && width > 0 && height.is_a?(Integer) && height > 0
          raise ArgumentError, "width and height must be positive Integers"
        end
      end

      def current_attachments
        Attachments.new(
          width: @width,
          height: @height,
          color_image: @color_image,
          color_allocation: @color_allocation,
          color_image_view: @color_image_view,
          depth_image: @depth_image,
          depth_allocation: @depth_allocation,
          depth_image_view: @depth_image_view,
          framebuffer: @framebuffer
        )
      end

      def assign_attachments(attachments)
        if attachments
          @width = attachments.width
          @height = attachments.height
          @color_image = attachments.color_image
          @color_allocation = attachments.color_allocation
          @color_image_view = attachments.color_image_view
          @depth_image = attachments.depth_image
          @depth_allocation = attachments.depth_allocation
          @depth_image_view = attachments.depth_image_view
          @framebuffer = attachments.framebuffer
        else
          @width = 0
          @height = 0
          @color_image = 0
          @color_allocation = nil
          @color_image_view = 0
          @depth_image = 0
          @depth_allocation = nil
          @depth_image_view = 0
          @framebuffer = 0
        end
      end

      def build_attachments(width, height)
        attachments = Attachments.new(
          width: 0,
          height: 0,
          color_image: 0,
          color_allocation: nil,
          color_image_view: 0,
          depth_image: 0,
          depth_allocation: nil,
          depth_image_view: 0,
          framebuffer: 0
        )

        color_usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT |
          VK_IMAGE_USAGE_SAMPLED_BIT |
          VK_IMAGE_USAGE_TRANSFER_SRC_BIT
        attachments.color_image, attachments.color_allocation = create_image_2d(
          width,
          height,
          @color_format,
          color_usage
        )
        attachments.color_image_view = create_image_view_2d(
          attachments.color_image,
          @color_format,
          VK_IMAGE_ASPECT_COLOR_BIT
        )

        views = [attachments.color_image_view]
        if @with_depth
          attachments.depth_image, attachments.depth_allocation = create_image_2d(
            width,
            height,
            @depth_format,
            VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT
          )
          attachments.depth_image_view = create_image_view_2d(
            attachments.depth_image,
            @depth_format,
            VK_IMAGE_ASPECT_DEPTH_BIT
          )
          views << attachments.depth_image_view
        end

        attachments.framebuffer = create_framebuffer(views, width, height)
        attachments.width = width
        attachments.height = height
        attachments
      rescue StandardError
        destroy_attachments(attachments)
        raise
      end

      def create_image_2d(width, height, format, usage)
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
        create_info[:usage] = usage
        create_info[:sharingMode] = VK_SHARING_MODE_EXCLUSIVE
        create_info[:queueFamilyIndexCount] = 0
        create_info[:pQueueFamilyIndices] = FFI::Pointer::NULL
        create_info[:initialLayout] = VK_IMAGE_LAYOUT_UNDEFINED

        output = FFI::MemoryPointer.new(:uint64)
        create_fn = @context.device_fn("vkCreateImage", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [create_info, output]
        result = create_fn.call(@device, create_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        @context.check_result!("vkCreateImage", result)

        image = output.read_uint64
        raise VulkanError, "vkCreateImage returned VK_NULL_HANDLE" if image.zero?

        allocation = nil
        begin
          reqs = VulkanMemoryRequirements.new
          reqs_fn = @context.device_fn("vkGetImageMemoryRequirements", [:pointer, :uint64, :pointer], :void)
          keep_alive = [reqs]
          reqs_fn.call(@device, image, reqs)
          keep_alive.clear

          allocation = @allocator.allocate(
            size: reqs[:size],
            alignment: reqs[:alignment],
            memory_type_bits: reqs[:memoryTypeBits],
            required_flags: GpuAllocator::VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT,
            resource_kind: :optimal
          )

          bind_fn = @context.device_fn("vkBindImageMemory", [:pointer, :uint64, :uint64, :uint64], :int32)
          @context.check_result!("vkBindImageMemory", bind_fn.call(@device, image, allocation.memory, allocation.offset))
        rescue StandardError
          @context.device_fn("vkDestroyImage", [:pointer, :uint64, :pointer], :void)
            .call(@device, image, FFI::Pointer::NULL)
          @allocator.free(allocation) if allocation
          raise
        end

        [image, allocation]
      end

      def create_image_view_2d(image, format, aspect_mask)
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
        create_info[:subresourceRange][:aspectMask] = aspect_mask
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

      def create_render_pass
        attachment_count = @with_depth ? 2 : 1
        attachments_mem = FFI::MemoryPointer.new(VulkanAttachmentDescription, attachment_count)
        attachments = []

        color = VulkanAttachmentDescription.new(attachments_mem)
        color[:flags] = 0
        color[:format] = @color_format
        color[:samples] = VK_SAMPLE_COUNT_1_BIT
        color[:loadOp] = VK_ATTACHMENT_LOAD_OP_CLEAR
        color[:storeOp] = VK_ATTACHMENT_STORE_OP_STORE
        color[:stencilLoadOp] = VK_ATTACHMENT_LOAD_OP_DONT_CARE
        color[:stencilStoreOp] = VK_ATTACHMENT_STORE_OP_DONT_CARE
        color[:initialLayout] = VK_IMAGE_LAYOUT_UNDEFINED
        color[:finalLayout] = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
        attachments << color

        color_ref = VulkanAttachmentReference.new
        color_ref[:attachment] = 0
        color_ref[:layout] = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL

        depth_ref = nil
        if @with_depth
          depth = VulkanAttachmentDescription.new(attachments_mem + VulkanAttachmentDescription.size)
          depth[:flags] = 0
          depth[:format] = @depth_format
          depth[:samples] = VK_SAMPLE_COUNT_1_BIT
          depth[:loadOp] = VK_ATTACHMENT_LOAD_OP_CLEAR
          depth[:storeOp] = VK_ATTACHMENT_STORE_OP_DONT_CARE
          depth[:stencilLoadOp] = VK_ATTACHMENT_LOAD_OP_DONT_CARE
          depth[:stencilStoreOp] = VK_ATTACHMENT_STORE_OP_DONT_CARE
          depth[:initialLayout] = VK_IMAGE_LAYOUT_UNDEFINED
          depth[:finalLayout] = VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL
          attachments << depth

          depth_ref = VulkanAttachmentReference.new
          depth_ref[:attachment] = 1
          depth_ref[:layout] = VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL
        end

        subpass = VulkanSubpassDescription.new
        subpass[:flags] = 0
        subpass[:pipelineBindPoint] = VK_PIPELINE_BIND_POINT_GRAPHICS
        subpass[:inputAttachmentCount] = 0
        subpass[:pInputAttachments] = FFI::Pointer::NULL
        subpass[:colorAttachmentCount] = 1
        subpass[:pColorAttachments] = color_ref
        subpass[:pResolveAttachments] = FFI::Pointer::NULL
        subpass[:pDepthStencilAttachment] = depth_ref || FFI::Pointer::NULL
        subpass[:preserveAttachmentCount] = 0
        subpass[:pPreserveAttachments] = FFI::Pointer::NULL

        deps_mem = FFI::MemoryPointer.new(VulkanSubpassDependency, 2)
        dep_in = VulkanSubpassDependency.new(deps_mem)
        dep_in[:srcSubpass] = VK_SUBPASS_EXTERNAL
        dep_in[:dstSubpass] = 0
        dep_in[:srcStageMask] = VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT |
          VK_PIPELINE_STAGE_TRANSFER_BIT |
          VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT |
          (@with_depth ? (VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT |
            VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT) : 0)
        dep_in[:dstStageMask] = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT |
          (@with_depth ? (VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT |
            VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT) : 0)
        dep_in[:srcAccessMask] = VK_ACCESS_SHADER_READ_BIT |
          VK_ACCESS_TRANSFER_READ_BIT |
          VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT |
          (@with_depth ? VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT : 0)
        dep_in[:dstAccessMask] = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT |
          (@with_depth ? VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT : 0)
        dep_in[:dependencyFlags] = 0

        dep_out = VulkanSubpassDependency.new(deps_mem + VulkanSubpassDependency.size)
        dep_out[:srcSubpass] = 0
        dep_out[:dstSubpass] = VK_SUBPASS_EXTERNAL
        dep_out[:srcStageMask] = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT
        dep_out[:dstStageMask] = VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT
        dep_out[:srcAccessMask] = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT
        dep_out[:dstAccessMask] = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_TRANSFER_READ_BIT
        dep_out[:dependencyFlags] = 0

        create_info = VulkanRenderPassCreateInfo.new
        create_info[:sType] = VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO
        create_info[:pNext] = FFI::Pointer::NULL
        create_info[:flags] = 0
        create_info[:attachmentCount] = attachment_count
        create_info[:pAttachments] = attachments_mem
        create_info[:subpassCount] = 1
        create_info[:pSubpasses] = subpass
        create_info[:dependencyCount] = 2
        create_info[:pDependencies] = deps_mem

        output = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateRenderPass", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [attachments_mem, attachments, color_ref, depth_ref, subpass, deps_mem, dep_in, dep_out, create_info, output]
        result = fn.call(@device, create_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        @context.check_result!("vkCreateRenderPass", result)

        rp = output.read_uint64
        raise VulkanError, "vkCreateRenderPass returned VK_NULL_HANDLE" if rp.zero?

        rp
      end

      def create_framebuffer(image_views, width, height)
        attachments_buf = FFI::MemoryPointer.new(:uint64, image_views.length)
        attachments_buf.write_array_of_uint64(image_views)

        create_info = VulkanFramebufferCreateInfo.new
        create_info[:sType] = VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO
        create_info[:pNext] = FFI::Pointer::NULL
        create_info[:flags] = 0
        create_info[:renderPass] = @render_pass
        create_info[:attachmentCount] = image_views.length
        create_info[:pAttachments] = attachments_buf
        create_info[:width] = width
        create_info[:height] = height
        create_info[:layers] = 1

        output = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateFramebuffer", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [attachments_buf, create_info, output]
        result = fn.call(@device, create_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        @context.check_result!("vkCreateFramebuffer", result)

        fb = output.read_uint64
        raise VulkanError, "vkCreateFramebuffer returned VK_NULL_HANDLE" if fb.zero?

        fb
      end

      def destroy_attachments(attachments)
        first_error = nil
        device_alive = device_alive?
        capture = lambda do |&block|
          block.call
        rescue StandardError => error
          first_error ||= error
        end

        if attachments.framebuffer != 0 && device_alive
          capture.call do
            @context.device_fn("vkDestroyFramebuffer", [:pointer, :uint64, :pointer], :void)
              .call(@device, attachments.framebuffer, FFI::Pointer::NULL)
          end
        end

        [attachments.color_image_view, attachments.depth_image_view].each do |view|
          next unless view != 0 && device_alive

          capture.call do
            @context.device_fn("vkDestroyImageView", [:pointer, :uint64, :pointer], :void)
              .call(@device, view, FFI::Pointer::NULL)
          end
        end

        [attachments.color_image, attachments.depth_image].each do |image|
          next unless image != 0 && device_alive

          capture.call do
            @context.device_fn("vkDestroyImage", [:pointer, :uint64, :pointer], :void)
              .call(@device, image, FFI::Pointer::NULL)
          end
        end

        [attachments.color_allocation, attachments.depth_allocation].each do |allocation|
          next unless allocation

          capture.call { @allocator.free(allocation) }
        end

        raise first_error if first_error && $!.nil?
      end
    end
  end
end
