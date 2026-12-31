# frozen_string_literal: true

require "ffi"
require_relative "../../../bindings/vulkan/generated_structs"
require_relative "vulkan_context"

module Hayabusa
  module Graphics
    # Owns the VkSwapchainKHR, image views, render pass, framebuffers, and
    # per-image render_finished binary semaphores (per Khronos reuse guidance).
    class VulkanSwapchain
      UINT32_MAX = 0xffff_ffff

      VK_FORMAT_B8G8R8A8_SRGB = 50
      VK_COLOR_SPACE_SRGB_NONLINEAR_KHR = 0
      VK_PRESENT_MODE_FIFO_KHR = 2
      VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT = 0x10
      VK_SHARING_MODE_EXCLUSIVE = 0
      VK_SHARING_MODE_CONCURRENT = 1
      VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR = 0x1
      VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR = 0x2
      VK_COMPOSITE_ALPHA_POST_MULTIPLIED_BIT_KHR = 0x4
      VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR = 0x8
      COMPOSITE_ALPHA_PRIORITY = [
        VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR,
        VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR,
        VK_COMPOSITE_ALPHA_POST_MULTIPLIED_BIT_KHR,
        VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR
      ].freeze

      VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR = 1000001000
      VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO = 15
      VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO = 38
      VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO = 37
      VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO = 9

      VK_IMAGE_VIEW_TYPE_2D = 1
      VK_COMPONENT_SWIZZLE_IDENTITY = 0
      VK_IMAGE_ASPECT_COLOR_BIT = 0x1
      VK_SAMPLE_COUNT_1_BIT = 0x1
      VK_ATTACHMENT_LOAD_OP_CLEAR = 1
      VK_ATTACHMENT_STORE_OP_STORE = 0
      VK_ATTACHMENT_LOAD_OP_DONT_CARE = 2
      VK_ATTACHMENT_STORE_OP_DONT_CARE = 1
      VK_IMAGE_LAYOUT_UNDEFINED = 0
      VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL = 2
      VK_IMAGE_LAYOUT_PRESENT_SRC_KHR = 1000001002
      VK_PIPELINE_BIND_POINT_GRAPHICS = 0
      VK_SUBPASS_EXTERNAL = 0xffff_ffff
      VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT = 0x400
      VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT = 0x100

      attr_reader :handle, :format, :color_space, :present_mode, :extent,
        :images, :image_views, :render_pass, :render_pass_generation, :framebuffers

      def self.choose_surface_format(formats)
        raise VulkanError, "surface reported no supported formats" if formats.empty?

        preferred = formats.find do |entry|
          entry[:format] == VK_FORMAT_B8G8R8A8_SRGB &&
            entry[:color_space] == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR
        end
        preferred || formats.first
      end

      def self.choose_present_mode(present_modes)
        raise VulkanError, "surface reported no supported present modes" if present_modes.empty?

        present_modes.include?(VK_PRESENT_MODE_FIFO_KHR) ? VK_PRESENT_MODE_FIFO_KHR : present_modes.first
      end

      def self.choose_extent(capabilities, pixel_width, pixel_height)
        current = capabilities[:currentExtent]
        if current[:width] != UINT32_MAX && current[:height] != UINT32_MAX
          return [current[:width], current[:height]]
        end

        min_extent = capabilities[:minImageExtent]
        max_extent = capabilities[:maxImageExtent]
        width = current[:width] == UINT32_MAX ? pixel_width : current[:width]
        height = current[:height] == UINT32_MAX ? pixel_height : current[:height]
        [
          width.clamp(min_extent[:width], max_extent[:width]),
          height.clamp(min_extent[:height], max_extent[:height])
        ]
      end

      def self.choose_image_count(capabilities)
        desired = capabilities[:minImageCount] + 1
        max_count = capabilities[:maxImageCount]
        return max_count if max_count > 0 && desired > max_count

        desired
      end

      def initialize(context, window)
        @context = context
        @window = window
        @handle = 0
        @format = nil
        @color_space = nil
        @present_mode = nil
        @extent = [0, 0]
        @images = []
        @image_views = []
        @render_pass = 0
        @render_pass_generation = 0
        @framebuffers = []
        @render_finished_semaphores = []
        @ready = false
        @closed = false

        width, height = @window.pixel_size
        build_swapchain(width, height)
      rescue StandardError
        close
        raise
      end

      def ready?
        @ready
      end

      def closed?
        @closed
      end

      def framebuffer(image_index)
        @framebuffers.fetch(image_index)
      end

      def render_finished_semaphore(image_index)
        @render_finished_semaphores.fetch(image_index)
      end

      def recreate(pixel_width, pixel_height)
        raise VulkanError, "VulkanSwapchain is closed" if @closed

        if @handle != 0
          @context.device_wait_idle
          destroy_swapchain_resources
        end
        build_swapchain(pixel_width, pixel_height)
        @ready
      end

      def close
        return if @closed

        first_error = nil
        if !@context.closed? && (@handle != 0 || @render_pass != 0)
          begin
            @context.device_wait_idle
          rescue StandardError => error
            first_error = error
          end
        end

        begin
          destroy_swapchain_resources
        rescue StandardError => error
          first_error ||= error
        ensure
          begin
            destroy_render_pass
          rescue StandardError => error
            first_error ||= error
          ensure
            @closed = true
          end
        end

        raise first_error if first_error && $!.nil?
      end

      private

      def build_swapchain(pixel_width, pixel_height)
        if pixel_width <= 0 || pixel_height <= 0
          @extent = [0, 0]
          @ready = false
          return
        end

        capabilities = query_surface_capabilities
        extent_width, extent_height = self.class.choose_extent(capabilities, pixel_width, pixel_height)
        if extent_width == 0 || extent_height == 0
          @extent = [0, 0]
          @ready = false
          return
        end

        surface_format = self.class.choose_surface_format(query_surface_formats)
        present_mode = self.class.choose_present_mode(query_present_modes)
        image_count = self.class.choose_image_count(capabilities)
        composite_alpha = choose_composite_alpha(capabilities[:supportedCompositeAlpha])

        if @render_pass == 0 || @format != surface_format[:format]
          destroy_render_pass
          @format = surface_format[:format]
          @render_pass = create_render_pass(@format)
          @render_pass_generation += 1
        end

        @color_space = surface_format[:color_space]
        @present_mode = present_mode
        @extent = [extent_width, extent_height]

        begin
          @handle = create_swapchain_handle(
            capabilities,
            image_count,
            @format,
            @color_space,
            extent_width,
            extent_height,
            present_mode,
            composite_alpha
          )
          @images = query_swapchain_images(@handle)
          @images.each { |image| @image_views << create_image_view(image, @format) }
          @images.length.times { @render_finished_semaphores << create_binary_semaphore }
          @image_views.each { |view| @framebuffers << create_framebuffer(view, extent_width, extent_height) }
          @ready = true
        rescue StandardError
          @extent = [0, 0]
          destroy_swapchain_resources
          raise
        end
      end

      def query_surface_capabilities
        fn = @context.instance_fn(
          "vkGetPhysicalDeviceSurfaceCapabilitiesKHR",
          [:pointer, :uint64, :pointer],
          :int32
        )
        capabilities = VulkanSurfaceCapabilitiesKHR.new
        result = fn.call(@context.physical_device, @context.surface, capabilities)
        @context.check_result!("vkGetPhysicalDeviceSurfaceCapabilitiesKHR", result)
        capabilities
      end

      def query_surface_formats
        fn = @context.instance_fn(
          "vkGetPhysicalDeviceSurfaceFormatsKHR",
          [:pointer, :uint64, :pointer, :pointer],
          :int32
        )
        count = FFI::MemoryPointer.new(:uint32)

        VulkanProbe::MAX_ENUMERATION_RETRIES.times do
          @context.check_result!(
            "vkGetPhysicalDeviceSurfaceFormatsKHR",
            fn.call(@context.physical_device, @context.surface, count, FFI::Pointer::NULL)
          )
          total = count.read_uint32
          return [] if total.zero?

          formats_mem = FFI::MemoryPointer.new(VulkanSurfaceFormatKHR, total)
          result = fn.call(@context.physical_device, @context.surface, count, formats_mem)
          next if result == VulkanProbe::VK_INCOMPLETE

          @context.check_result!("vkGetPhysicalDeviceSurfaceFormatsKHR", result)
          available = [count.read_uint32, total].min
          return Array.new(available) do |idx|
            entry = VulkanSurfaceFormatKHR.new(formats_mem + idx * VulkanSurfaceFormatKHR.size)
            { format: entry[:format], color_space: entry[:colorSpace] }
          end
        end

        raise VulkanError, "vkGetPhysicalDeviceSurfaceFormatsKHR repeatedly returned VK_INCOMPLETE"
      end

      def query_present_modes
        fn = @context.instance_fn(
          "vkGetPhysicalDeviceSurfacePresentModesKHR",
          [:pointer, :uint64, :pointer, :pointer],
          :int32
        )
        count = FFI::MemoryPointer.new(:uint32)

        VulkanProbe::MAX_ENUMERATION_RETRIES.times do
          @context.check_result!(
            "vkGetPhysicalDeviceSurfacePresentModesKHR",
            fn.call(@context.physical_device, @context.surface, count, FFI::Pointer::NULL)
          )
          total = count.read_uint32
          return [] if total.zero?

          modes_mem = FFI::MemoryPointer.new(:uint32, total)
          result = fn.call(@context.physical_device, @context.surface, count, modes_mem)
          next if result == VulkanProbe::VK_INCOMPLETE

          @context.check_result!("vkGetPhysicalDeviceSurfacePresentModesKHR", result)
          available = [count.read_uint32, total].min
          return modes_mem.read_array_of_uint32(available)
        end

        raise VulkanError, "vkGetPhysicalDeviceSurfacePresentModesKHR repeatedly returned VK_INCOMPLETE"
      end

      def choose_composite_alpha(supported_flags)
        flag = COMPOSITE_ALPHA_PRIORITY.find { |candidate| supported_flags & candidate != 0 }
        return flag if flag

        raise VulkanError, format("surface reported no supported compositeAlpha flags: 0x%x", supported_flags)
      end

      def create_swapchain_handle(capabilities, image_count, format, color_space, width, height, present_mode, composite_alpha)
        create_info = VulkanSwapchainCreateInfoKHR.new
        create_info[:sType] = VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR
        create_info[:pNext] = FFI::Pointer::NULL
        create_info[:flags] = 0
        create_info[:surface] = @context.surface
        create_info[:minImageCount] = image_count
        create_info[:imageFormat] = format
        create_info[:imageColorSpace] = color_space
        create_info[:imageExtent][:width] = width
        create_info[:imageExtent][:height] = height
        create_info[:imageArrayLayers] = 1
        create_info[:imageUsage] = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT

        queue_indices_buf = nil
        graphics_family = @context.graphics_queue_family
        present_family = @context.present_queue_family
        if graphics_family != present_family
          queue_indices_buf = FFI::MemoryPointer.new(:uint32, 2)
          queue_indices_buf.write_array_of_uint32([graphics_family, present_family])
          create_info[:imageSharingMode] = VK_SHARING_MODE_CONCURRENT
          create_info[:queueFamilyIndexCount] = 2
          create_info[:pQueueFamilyIndices] = queue_indices_buf
        else
          create_info[:imageSharingMode] = VK_SHARING_MODE_EXCLUSIVE
          create_info[:queueFamilyIndexCount] = 0
          create_info[:pQueueFamilyIndices] = FFI::Pointer::NULL
        end

        create_info[:preTransform] = capabilities[:currentTransform]
        create_info[:compositeAlpha] = composite_alpha
        create_info[:presentMode] = present_mode
        create_info[:clipped] = 1
        create_info[:oldSwapchain] = 0

        output = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateSwapchainKHR", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [queue_indices_buf, create_info]
        result = fn.call(@context.device, create_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        @context.check_result!("vkCreateSwapchainKHR", result)
        swapchain = output.read_uint64
        raise VulkanError, "vkCreateSwapchainKHR returned VK_NULL_HANDLE" if swapchain.zero?

        swapchain
      end

      def query_swapchain_images(swapchain)
        fn = @context.device_fn("vkGetSwapchainImagesKHR", [:pointer, :uint64, :pointer, :pointer], :int32)
        count = FFI::MemoryPointer.new(:uint32)

        VulkanProbe::MAX_ENUMERATION_RETRIES.times do
          @context.check_result!(
            "vkGetSwapchainImagesKHR",
            fn.call(@context.device, swapchain, count, FFI::Pointer::NULL)
          )
          total = count.read_uint32
          raise VulkanError, "vkGetSwapchainImagesKHR returned no images" if total.zero?

          images_mem = FFI::MemoryPointer.new(:uint64, total)
          result = fn.call(@context.device, swapchain, count, images_mem)
          next if result == VulkanProbe::VK_INCOMPLETE

          @context.check_result!("vkGetSwapchainImagesKHR", result)
          available = [count.read_uint32, total].min
          raise VulkanError, "vkGetSwapchainImagesKHR returned no images" if available.zero?

          return images_mem.read_array_of_uint64(available)
        end

        raise VulkanError, "vkGetSwapchainImagesKHR repeatedly returned VK_INCOMPLETE"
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
        result = fn.call(@context.device, create_info, FFI::Pointer::NULL, output)
        @context.check_result!("vkCreateImageView", result)
        output.read_uint64
      end

      def create_render_pass(format)
        attachment = VulkanAttachmentDescription.new
        attachment[:flags] = 0
        attachment[:format] = format
        attachment[:samples] = VK_SAMPLE_COUNT_1_BIT
        attachment[:loadOp] = VK_ATTACHMENT_LOAD_OP_CLEAR
        attachment[:storeOp] = VK_ATTACHMENT_STORE_OP_STORE
        attachment[:stencilLoadOp] = VK_ATTACHMENT_LOAD_OP_DONT_CARE
        attachment[:stencilStoreOp] = VK_ATTACHMENT_STORE_OP_DONT_CARE
        attachment[:initialLayout] = VK_IMAGE_LAYOUT_UNDEFINED
        attachment[:finalLayout] = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR

        color_ref = VulkanAttachmentReference.new
        color_ref[:attachment] = 0
        color_ref[:layout] = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL

        subpass = VulkanSubpassDescription.new
        subpass[:flags] = 0
        subpass[:pipelineBindPoint] = VK_PIPELINE_BIND_POINT_GRAPHICS
        subpass[:inputAttachmentCount] = 0
        subpass[:pInputAttachments] = FFI::Pointer::NULL
        subpass[:colorAttachmentCount] = 1
        subpass[:pColorAttachments] = color_ref
        subpass[:pResolveAttachments] = FFI::Pointer::NULL
        subpass[:pDepthStencilAttachment] = FFI::Pointer::NULL
        subpass[:preserveAttachmentCount] = 0
        subpass[:pPreserveAttachments] = FFI::Pointer::NULL

        dependency = VulkanSubpassDependency.new
        dependency[:srcSubpass] = VK_SUBPASS_EXTERNAL
        dependency[:dstSubpass] = 0
        dependency[:srcStageMask] = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT
        dependency[:dstStageMask] = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT
        dependency[:srcAccessMask] = 0
        dependency[:dstAccessMask] = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT
        dependency[:dependencyFlags] = 0

        create_info = VulkanRenderPassCreateInfo.new
        create_info[:sType] = VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO
        create_info[:pNext] = FFI::Pointer::NULL
        create_info[:flags] = 0
        create_info[:attachmentCount] = 1
        create_info[:pAttachments] = attachment
        create_info[:subpassCount] = 1
        create_info[:pSubpasses] = subpass
        create_info[:dependencyCount] = 1
        create_info[:pDependencies] = dependency

        output = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateRenderPass", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [attachment, color_ref, subpass, dependency, create_info]
        result = fn.call(@context.device, create_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        @context.check_result!("vkCreateRenderPass", result)
        output.read_uint64
      end

      def create_framebuffer(image_view, width, height)
        attachment_buf = FFI::MemoryPointer.new(:uint64, 1)
        attachment_buf.write_uint64(image_view)

        create_info = VulkanFramebufferCreateInfo.new
        create_info[:sType] = VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO
        create_info[:pNext] = FFI::Pointer::NULL
        create_info[:flags] = 0
        create_info[:renderPass] = @render_pass
        create_info[:attachmentCount] = 1
        create_info[:pAttachments] = attachment_buf
        create_info[:width] = width
        create_info[:height] = height
        create_info[:layers] = 1

        output = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateFramebuffer", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [attachment_buf, create_info]
        result = fn.call(@context.device, create_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        @context.check_result!("vkCreateFramebuffer", result)
        output.read_uint64
      end

      def create_binary_semaphore
        create_info = VulkanSemaphoreCreateInfo.new
        create_info[:sType] = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO
        create_info[:pNext] = FFI::Pointer::NULL
        create_info[:flags] = 0

        output = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateSemaphore", [:pointer, :pointer, :pointer, :pointer], :int32)
        result = fn.call(@context.device, create_info, FFI::Pointer::NULL, output)
        @context.check_result!("vkCreateSemaphore", result)
        output.read_uint64
      end

      # Destroy in reverse dependency order; skip calls if device is already closed.
      def destroy_swapchain_resources
        @ready = false
        device = @context.device
        if device.nil? || device.null?
          @framebuffers.clear
          @image_views.clear
          @render_finished_semaphores.clear
          @images.clear
          @handle = 0
          return
        end

        first_error = nil
        first_error = destroy_handles("vkDestroyFramebuffer", @framebuffers, first_error)
        first_error = destroy_handles("vkDestroyImageView", @image_views, first_error)
        first_error = destroy_handles("vkDestroySemaphore", @render_finished_semaphores, first_error)
        @images.clear

        if @handle != 0
          begin
            fn = @context.device_fn("vkDestroySwapchainKHR", [:pointer, :uint64, :pointer], :void)
            fn.call(device, @handle, FFI::Pointer::NULL)
          rescue StandardError => error
            first_error ||= error
          ensure
            @handle = 0
          end
        end

        raise first_error if first_error && $!.nil?
      end

      def destroy_render_pass
        return if @render_pass == 0

        device = @context.device
        begin
          if device && !device.null?
            fn = @context.device_fn("vkDestroyRenderPass", [:pointer, :uint64, :pointer], :void)
            fn.call(device, @render_pass, FFI::Pointer::NULL)
          end
        ensure
          @render_pass = 0
        end
      end

      def destroy_handles(fn_name, handles, first_error)
        return first_error if handles.empty?

        begin
          fn = @context.device_fn(fn_name, [:pointer, :uint64, :pointer], :void)
          device = @context.device
          handles.each do |handle|
            next unless handle && handle != 0

            begin
              fn.call(device, handle, FFI::Pointer::NULL)
            rescue StandardError => error
              first_error ||= error
            end
          end
        rescue StandardError => error
          first_error ||= error
        ensure
          handles.clear
        end
        first_error
      end
    end
  end
end
