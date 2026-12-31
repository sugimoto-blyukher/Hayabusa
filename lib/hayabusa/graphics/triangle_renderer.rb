# frozen_string_literal: true

require "ffi"
require_relative "../../../bindings/vulkan/generated_structs"
require_relative "vulkan_context"
require_relative "vulkan_swapchain"

module Hayabusa
  module Graphics
    # Phase 1 Vulkan 1.2 forward triangle renderer using a Timeline Semaphore
    # for frame-slot completion tracking and binary semaphores for swapchain sync.
    class TriangleRenderer
      DEFAULT_VERT_SHADER_PATH = File.expand_path("../../../shaders/triangle.vert.spv", __dir__)
      DEFAULT_FRAG_SHADER_PATH = File.expand_path("../../../shaders/triangle.frag.spv", __dir__)
      DEFAULT_CLEAR_COLOR = [0.08, 0.1, 0.14, 1.0].freeze
      SPIRV_MAGIC = 0x07230203

      VK_STRUCTURE_TYPE_PRESENT_INFO_KHR = 1000001001
      VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO = 43
      VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO = 16
      VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO = 18
      VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO = 19
      VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO = 20
      VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO = 22
      VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO = 23
      VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO = 24
      VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO = 26
      VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO = 27
      VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO = 30
      VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO = 28
      VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO = 39
      VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO = 40
      VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO = 42
      VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO = 9
      VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO = 1000207002
      VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO = 1000207003
      VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO = 1000207004
      VK_STRUCTURE_TYPE_SUBMIT_INFO = 4

      VK_SHADER_STAGE_VERTEX_BIT = 0x1
      VK_SHADER_STAGE_FRAGMENT_BIT = 0x10
      VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST = 3
      VK_POLYGON_MODE_FILL = 0
      VK_CULL_MODE_NONE = 0
      VK_FRONT_FACE_CLOCKWISE = 1
      VK_SAMPLE_COUNT_1_BIT = 0x1
      VK_COLOR_COMPONENT_RGBA = 0xf
      VK_DYNAMIC_STATE_VIEWPORT = 0
      VK_DYNAMIC_STATE_SCISSOR = 1
      VK_PIPELINE_BIND_POINT_GRAPHICS = 0
      VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT = 0x400
      VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT = 0x2
      VK_COMMAND_BUFFER_LEVEL_PRIMARY = 0
      VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT = 0x1
      VK_SUBPASS_CONTENTS_INLINE = 0
      VK_SEMAPHORE_TYPE_TIMELINE = 1

      attr_reader :frames_in_flight, :current_frame, :timeline_value, :resize_count, :swapchain

      def self.load_spirv(path)
        raise VulkanError, "SPIR-V shader not found: #{path}" unless File.file?(path)

        bytes = File.binread(path)
        if bytes.bytesize < 20 || bytes.bytesize % 4 != 0
          raise VulkanError,
            "SPIR-V shader size must be at least 20 bytes and a multiple of 4: #{path} (#{bytes.bytesize})"
        end

        magic = bytes.unpack1("V")
        unless magic == SPIRV_MAGIC
          raise VulkanError, format("Invalid SPIR-V magic in %s: 0x%08x", path, magic)
        end

        bytes
      end

      def initialize(
        context,
        window,
        frames_in_flight: 2,
        vert_shader_path: DEFAULT_VERT_SHADER_PATH,
        frag_shader_path: DEFAULT_FRAG_SHADER_PATH,
        clear_color: DEFAULT_CLEAR_COLOR,
        swapchain: nil
      )
        unless frames_in_flight.is_a?(Integer) && (frames_in_flight == 1 || frames_in_flight == 2)
          raise ArgumentError, "frames_in_flight must be 1 or 2"
        end
        unless clear_color.is_a?(Array) && clear_color.length == 4
          raise ArgumentError, "clear_color must be a 4-element RGBA Array"
        end

        @context = context
        @window = window
        @device = context.device
        @frames_in_flight = frames_in_flight
        @vert_shader_path = vert_shader_path
        @frag_shader_path = frag_shader_path
        @clear_color = clear_color.map(&:to_f).freeze
        @vert_spirv = self.class.load_spirv(@vert_shader_path)
        @frag_spirv = self.class.load_spirv(@frag_shader_path)

        @swapchain = nil
        @owns_swapchain = swapchain.nil?
        @command_pool = 0
        @command_buffers = []
        @image_available_semaphores = []
        @timeline_semaphore = 0
        @pipeline_layout = 0
        @pipeline = 0
        @pipeline_render_pass_generation = nil
        @slot_timeline_values = Array.new(@frames_in_flight, 0)
        @timeline_value = 0
        @current_frame = 0
        @resize_count = 0
        @framebuffer_resized = false
        @minimized = false
        @closed = false

        completed = false
        begin
          resolve_frame_functions
          @command_pool = create_command_pool
          @command_buffers = allocate_command_buffers
          @frames_in_flight.times { @image_available_semaphores << create_semaphore(timeline: false) }
          @timeline_semaphore = create_semaphore(timeline: true)
          @pipeline_layout = create_pipeline_layout
          @swapchain = swapchain || VulkanSwapchain.new(@context, @window)
          ensure_pipeline_for_swapchain
          allocate_frame_structs
          completed = true
        ensure
          close unless completed
        end
      end

      def closed?
        @closed
      end

      def notify_resized
        @framebuffer_resized = true
      end

      def notify_minimized
        @minimized = true
      end

      def notify_restored
        @minimized = false
        @framebuffer_resized = true
      end

      # Non-OUT_OF_DATE / non-SUBOPTIMAL errors leave frame sync state potentially
      # incomplete; callers must close/discard the renderer rather than retrying.
      def draw_frame
        raise VulkanError, "TriangleRenderer is closed" if @closed

        return :skipped if @minimized

        unless @swapchain.ready?
          width, height = @window.pixel_size
          return :skipped if width <= 0 || height <= 0

          @framebuffer_resized = false
          return :skipped unless recreate_swapchain(width, height)
        end

        if @framebuffer_resized
          width, height = @window.pixel_size
          return :skipped if width <= 0 || height <= 0

          @framebuffer_resized = false
          return :skipped unless recreate_swapchain(width, height)
        end

        slot = @current_frame
        wait_value = @slot_timeline_values[slot]
        if wait_value > 0
          @wait_semaphores_buf.write_uint64(@timeline_semaphore)
          @wait_values_buf.write_uint64(wait_value)
          @context.check_result!(
            "vkWaitSemaphores",
            @vk_wait_semaphores.call(@device, @semaphore_wait_info, VulkanContext::UINT64_MAX)
          )
        end

        image_available = @image_available_semaphores[slot]
        acquire_result = @vk_acquire_next_image.call(
          @device,
          @swapchain.handle,
          VulkanContext::UINT64_MAX,
          image_available,
          0,
          @image_index_buf
        )
        if acquire_result == VulkanContext::VK_ERROR_OUT_OF_DATE_KHR
          width, height = @window.pixel_size
          return recreate_swapchain(width, height) ? :recreated : :skipped
        end

        suboptimal = (acquire_result == VulkanContext::VK_SUBOPTIMAL_KHR)
        @context.check_result!("vkAcquireNextImageKHR", acquire_result) unless suboptimal
        image_index = @image_index_buf.read_uint32

        width, height = @swapchain.extent
        cmd = @command_buffers[slot]
        record_command_buffer(cmd, image_index, width, height)

        render_finished = @swapchain.render_finished_semaphore(image_index)
        next_value = @timeline_value + 1
        @submit_wait_semaphores_buf.write_uint64(image_available)
        @submit_signal_semaphores_buf.put_uint64(0, render_finished)
        @submit_signal_values_buf.put_uint64(8, next_value)
        @submit_command_buffers_buf.write_pointer(cmd)
        @context.check_result!(
          "vkQueueSubmit",
          @vk_queue_submit.call(@context.graphics_queue, 1, @submit_info, 0)
        )
        @timeline_value = next_value
        @slot_timeline_values[slot] = next_value

        @present_wait_semaphores_buf.write_uint64(render_finished)
        @present_swapchains_buf.write_uint64(@swapchain.handle)
        @present_image_indices_buf.write_uint32(image_index)
        present_result = @vk_queue_present.call(@context.present_queue, @present_info)
        present_out_of_date = (present_result == VulkanContext::VK_ERROR_OUT_OF_DATE_KHR)
        present_suboptimal = (present_result == VulkanContext::VK_SUBOPTIMAL_KHR)
        @context.check_result!("vkQueuePresentKHR", present_result) unless present_out_of_date || present_suboptimal

        if present_out_of_date || present_suboptimal || suboptimal || @framebuffer_resized
          @framebuffer_resized = false
          new_width, new_height = @window.pixel_size
          recreate_swapchain(new_width, new_height)
        end

        @current_frame = (slot + 1) % @frames_in_flight
        :rendered
      end

      def close
        return if @closed

        first_error = nil
        capture = lambda do |&block|
          block.call
        rescue StandardError => error
          first_error ||= error
        end

        begin
          if !@context.closed? && (@pipeline != 0 || @command_pool != 0)
            capture.call { @context.device_wait_idle }
          end
          capture.call { destroy_pipeline }
          capture.call do
            if @pipeline_layout != 0 && device_alive?
              @context.device_fn("vkDestroyPipelineLayout", [:pointer, :uint64, :pointer], :void)
                .call(@device, @pipeline_layout, FFI::Pointer::NULL)
            end
          ensure
            @pipeline_layout = 0
          end
          capture.call { @swapchain&.close if @owns_swapchain }
          capture.call { destroy_semaphores }
          capture.call do
            if @command_pool != 0 && device_alive?
              @context.device_fn("vkDestroyCommandPool", [:pointer, :uint64, :pointer], :void)
                .call(@device, @command_pool, FFI::Pointer::NULL)
            end
          ensure
            @command_pool = 0
          end
          @command_buffers.clear
        ensure
          @closed = true
        end

        raise first_error if first_error && $!.nil?
      end

      private

      def device_alive?
        !@context.closed? && @device && !@device.null?
      end

      def resolve_frame_functions
        @vk_wait_semaphores = @context.device_fn("vkWaitSemaphores", [:pointer, :pointer, :uint64], :int32)
        @vk_acquire_next_image = @context.device_fn(
          "vkAcquireNextImageKHR",
          [:pointer, :uint64, :uint64, :uint64, :uint64, :pointer],
          :int32
        )
        @vk_reset_command_buffer = @context.device_fn("vkResetCommandBuffer", [:pointer, :uint32], :int32)
        @vk_begin_command_buffer = @context.device_fn("vkBeginCommandBuffer", [:pointer, :pointer], :int32)
        @vk_cmd_begin_render_pass = @context.device_fn("vkCmdBeginRenderPass", [:pointer, :pointer, :uint32], :void)
        @vk_cmd_bind_pipeline = @context.device_fn("vkCmdBindPipeline", [:pointer, :uint32, :uint64], :void)
        @vk_cmd_set_viewport = @context.device_fn("vkCmdSetViewport", [:pointer, :uint32, :uint32, :pointer], :void)
        @vk_cmd_set_scissor = @context.device_fn("vkCmdSetScissor", [:pointer, :uint32, :uint32, :pointer], :void)
        @vk_cmd_draw = @context.device_fn("vkCmdDraw", [:pointer, :uint32, :uint32, :uint32, :uint32], :void)
        @vk_cmd_end_render_pass = @context.device_fn("vkCmdEndRenderPass", [:pointer], :void)
        @vk_end_command_buffer = @context.device_fn("vkEndCommandBuffer", [:pointer], :int32)
        @vk_queue_submit = @context.device_fn("vkQueueSubmit", [:pointer, :uint32, :pointer, :uint64], :int32)
        @vk_queue_present = @context.device_fn("vkQueuePresentKHR", [:pointer, :pointer], :int32)
      end

      def allocate_frame_structs
        @wait_semaphores_buf = FFI::MemoryPointer.new(:uint64, 1)
        @wait_values_buf = FFI::MemoryPointer.new(:uint64, 1)
        @semaphore_wait_info = VulkanSemaphoreWaitInfo.new
        @semaphore_wait_info[:sType] = VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO
        @semaphore_wait_info[:pNext] = FFI::Pointer::NULL
        @semaphore_wait_info[:flags] = 0
        @semaphore_wait_info[:semaphoreCount] = 1
        @semaphore_wait_info[:pSemaphores] = @wait_semaphores_buf
        @semaphore_wait_info[:pValues] = @wait_values_buf

        @image_index_buf = FFI::MemoryPointer.new(:uint32, 1)

        @command_buffer_begin_info = VulkanCommandBufferBeginInfo.new
        @command_buffer_begin_info[:sType] = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
        @command_buffer_begin_info[:pNext] = FFI::Pointer::NULL
        @command_buffer_begin_info[:flags] = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT
        @command_buffer_begin_info[:pInheritanceInfo] = FFI::Pointer::NULL

        @clear_value = FFI::MemoryPointer.new(:float, 4)
        @clear_value.write_array_of_float(@clear_color)

        @render_pass_begin_info = VulkanRenderPassBeginInfo.new
        @render_pass_begin_info[:sType] = VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO
        @render_pass_begin_info[:pNext] = FFI::Pointer::NULL
        @render_pass_begin_info[:renderArea][:offset][:x] = 0
        @render_pass_begin_info[:renderArea][:offset][:y] = 0
        @render_pass_begin_info[:clearValueCount] = 1
        @render_pass_begin_info[:pClearValues] = @clear_value
        @render_area_extent = @render_pass_begin_info[:renderArea][:extent]

        @viewport = VulkanViewport.new
        @viewport[:x] = 0.0
        @viewport[:y] = 0.0
        @viewport[:minDepth] = 0.0
        @viewport[:maxDepth] = 1.0

        @scissor = VulkanRect2D.new
        @scissor[:offset][:x] = 0
        @scissor[:offset][:y] = 0
        @scissor_extent = @scissor[:extent]

        @submit_wait_semaphores_buf = FFI::MemoryPointer.new(:uint64, 1)
        @submit_wait_stages_buf = FFI::MemoryPointer.new(:uint32, 1)
        @submit_wait_stages_buf.write_uint32(VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT)
        @submit_wait_values_buf = FFI::MemoryPointer.new(:uint64, 1)
        @submit_wait_values_buf.write_uint64(0)

        @submit_signal_semaphores_buf = FFI::MemoryPointer.new(:uint64, 2)
        @submit_signal_semaphores_buf.put_uint64(8, @timeline_semaphore)
        @submit_signal_values_buf = FFI::MemoryPointer.new(:uint64, 2)
        @submit_signal_values_buf.put_uint64(0, 0)

        @submit_command_buffers_buf = FFI::MemoryPointer.new(:pointer, 1)

        @timeline_submit_info = VulkanTimelineSemaphoreSubmitInfo.new
        @timeline_submit_info[:sType] = VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO
        @timeline_submit_info[:pNext] = FFI::Pointer::NULL
        @timeline_submit_info[:waitSemaphoreValueCount] = 1
        @timeline_submit_info[:pWaitSemaphoreValues] = @submit_wait_values_buf
        @timeline_submit_info[:signalSemaphoreValueCount] = 2
        @timeline_submit_info[:pSignalSemaphoreValues] = @submit_signal_values_buf

        @submit_info = VulkanSubmitInfo.new
        @submit_info[:sType] = VK_STRUCTURE_TYPE_SUBMIT_INFO
        @submit_info[:pNext] = @timeline_submit_info
        @submit_info[:waitSemaphoreCount] = 1
        @submit_info[:pWaitSemaphores] = @submit_wait_semaphores_buf
        @submit_info[:pWaitDstStageMask] = @submit_wait_stages_buf
        @submit_info[:commandBufferCount] = 1
        @submit_info[:pCommandBuffers] = @submit_command_buffers_buf
        @submit_info[:signalSemaphoreCount] = 2
        @submit_info[:pSignalSemaphores] = @submit_signal_semaphores_buf

        @present_wait_semaphores_buf = FFI::MemoryPointer.new(:uint64, 1)
        @present_swapchains_buf = FFI::MemoryPointer.new(:uint64, 1)
        @present_image_indices_buf = FFI::MemoryPointer.new(:uint32, 1)

        @present_info = VulkanPresentInfoKHR.new
        @present_info[:sType] = VK_STRUCTURE_TYPE_PRESENT_INFO_KHR
        @present_info[:pNext] = FFI::Pointer::NULL
        @present_info[:waitSemaphoreCount] = 1
        @present_info[:pWaitSemaphores] = @present_wait_semaphores_buf
        @present_info[:swapchainCount] = 1
        @present_info[:pSwapchains] = @present_swapchains_buf
        @present_info[:pImageIndices] = @present_image_indices_buf
        @present_info[:pResults] = FFI::Pointer::NULL
      end

      def record_command_buffer(cmd, image_index, width, height)
        @context.check_result!("vkResetCommandBuffer", @vk_reset_command_buffer.call(cmd, 0))
        @context.check_result!(
          "vkBeginCommandBuffer",
          @vk_begin_command_buffer.call(cmd, @command_buffer_begin_info)
        )

        @render_pass_begin_info[:renderPass] = @swapchain.render_pass
        @render_pass_begin_info[:framebuffer] = @swapchain.framebuffer(image_index)
        @render_area_extent[:width] = width
        @render_area_extent[:height] = height
        @vk_cmd_begin_render_pass.call(cmd, @render_pass_begin_info, VK_SUBPASS_CONTENTS_INLINE)
        @vk_cmd_bind_pipeline.call(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, @pipeline)

        @viewport[:width] = width.to_f
        @viewport[:height] = height.to_f
        @vk_cmd_set_viewport.call(cmd, 0, 1, @viewport)

        @scissor_extent[:width] = width
        @scissor_extent[:height] = height
        @vk_cmd_set_scissor.call(cmd, 0, 1, @scissor)

        @vk_cmd_draw.call(cmd, 3, 1, 0, 0)
        @vk_cmd_end_render_pass.call(cmd)
        @context.check_result!("vkEndCommandBuffer", @vk_end_command_buffer.call(cmd))
      end

      def recreate_swapchain(width, height)
        ready = @swapchain.recreate(width, height)
        @resize_count += 1 if ready
        ensure_pipeline_for_swapchain
        ready
      end

      def ensure_pipeline_for_swapchain
        return unless @swapchain.ready?

        generation = @swapchain.render_pass_generation
        return if @pipeline != 0 && @pipeline_render_pass_generation == generation

        destroy_pipeline
        @pipeline = create_graphics_pipeline(@swapchain.render_pass)
        @pipeline_render_pass_generation = generation
      end

      def create_command_pool
        create_info = VulkanCommandPoolCreateInfo.new
        create_info[:sType] = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO
        create_info[:pNext] = FFI::Pointer::NULL
        create_info[:flags] = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT
        create_info[:queueFamilyIndex] = @context.graphics_queue_family

        output = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateCommandPool", [:pointer, :pointer, :pointer, :pointer], :int32)
        @context.check_result!("vkCreateCommandPool", fn.call(@device, create_info, FFI::Pointer::NULL, output))
        output.read_uint64
      end

      def allocate_command_buffers
        alloc_info = VulkanCommandBufferAllocateInfo.new
        alloc_info[:sType] = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO
        alloc_info[:pNext] = FFI::Pointer::NULL
        alloc_info[:commandPool] = @command_pool
        alloc_info[:level] = VK_COMMAND_BUFFER_LEVEL_PRIMARY
        alloc_info[:commandBufferCount] = @frames_in_flight

        output = FFI::MemoryPointer.new(:pointer, @frames_in_flight)
        fn = @context.device_fn("vkAllocateCommandBuffers", [:pointer, :pointer, :pointer], :int32)
        @context.check_result!("vkAllocateCommandBuffers", fn.call(@device, alloc_info, output))
        Array.new(@frames_in_flight) { |idx| output.get_pointer(idx * FFI::Pointer.size) }
      end

      def create_semaphore(timeline:)
        type_info = nil
        create_info = VulkanSemaphoreCreateInfo.new
        create_info[:sType] = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO
        create_info[:flags] = 0

        if timeline
          type_info = VulkanSemaphoreTypeCreateInfo.new
          type_info[:sType] = VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO
          type_info[:pNext] = FFI::Pointer::NULL
          type_info[:semaphoreType] = VK_SEMAPHORE_TYPE_TIMELINE
          type_info[:initialValue] = 0
          create_info[:pNext] = type_info
        else
          create_info[:pNext] = FFI::Pointer::NULL
        end

        output = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateSemaphore", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [type_info, create_info]
        result = fn.call(@device, create_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        @context.check_result!("vkCreateSemaphore", result)
        output.read_uint64
      end

      def create_pipeline_layout
        create_info = VulkanPipelineLayoutCreateInfo.new
        create_info[:sType] = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO
        create_info[:pNext] = FFI::Pointer::NULL
        create_info[:flags] = 0
        create_info[:setLayoutCount] = 0
        create_info[:pSetLayouts] = FFI::Pointer::NULL
        create_info[:pushConstantRangeCount] = 0
        create_info[:pPushConstantRanges] = FFI::Pointer::NULL

        output = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreatePipelineLayout", [:pointer, :pointer, :pointer, :pointer], :int32)
        @context.check_result!("vkCreatePipelineLayout", fn.call(@device, create_info, FFI::Pointer::NULL, output))
        output.read_uint64
      end

      def create_shader_module(spirv_bytes)
        code_buf = FFI::MemoryPointer.new(:uint32, spirv_bytes.bytesize / 4)
        code_buf.put_bytes(0, spirv_bytes)

        create_info = VulkanShaderModuleCreateInfo.new
        create_info[:sType] = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO
        create_info[:pNext] = FFI::Pointer::NULL
        create_info[:flags] = 0
        create_info[:codeSize] = spirv_bytes.bytesize
        create_info[:pCode] = code_buf

        output = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateShaderModule", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [code_buf, create_info]
        result = fn.call(@device, create_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        @context.check_result!("vkCreateShaderModule", result)
        output.read_uint64
      end

      def create_graphics_pipeline(render_pass)
        vert_module = 0
        frag_module = 0
        begin
          vert_module = create_shader_module(@vert_spirv)
          frag_module = create_shader_module(@frag_spirv)

          entry_name = FFI::MemoryPointer.from_string("main")
          stages_mem = FFI::MemoryPointer.new(VulkanPipelineShaderStageCreateInfo, 2)
          vert_stage = VulkanPipelineShaderStageCreateInfo.new(stages_mem)
          vert_stage[:sType] = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO
          vert_stage[:pNext] = FFI::Pointer::NULL
          vert_stage[:flags] = 0
          vert_stage[:stage] = VK_SHADER_STAGE_VERTEX_BIT
          vert_stage[:module] = vert_module
          vert_stage[:pName] = entry_name
          vert_stage[:pSpecializationInfo] = FFI::Pointer::NULL

          frag_stage = VulkanPipelineShaderStageCreateInfo.new(stages_mem + VulkanPipelineShaderStageCreateInfo.size)
          frag_stage[:sType] = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO
          frag_stage[:pNext] = FFI::Pointer::NULL
          frag_stage[:flags] = 0
          frag_stage[:stage] = VK_SHADER_STAGE_FRAGMENT_BIT
          frag_stage[:module] = frag_module
          frag_stage[:pName] = entry_name
          frag_stage[:pSpecializationInfo] = FFI::Pointer::NULL

          vertex_input = VulkanPipelineVertexInputStateCreateInfo.new
          vertex_input[:sType] = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO
          vertex_input[:pNext] = FFI::Pointer::NULL
          vertex_input[:flags] = 0
          vertex_input[:vertexBindingDescriptionCount] = 0
          vertex_input[:pVertexBindingDescriptions] = FFI::Pointer::NULL
          vertex_input[:vertexAttributeDescriptionCount] = 0
          vertex_input[:pVertexAttributeDescriptions] = FFI::Pointer::NULL

          input_assembly = VulkanPipelineInputAssemblyStateCreateInfo.new
          input_assembly[:sType] = VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO
          input_assembly[:pNext] = FFI::Pointer::NULL
          input_assembly[:flags] = 0
          input_assembly[:topology] = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST
          input_assembly[:primitiveRestartEnable] = 0

          viewport_state = VulkanPipelineViewportStateCreateInfo.new
          viewport_state[:sType] = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO
          viewport_state[:pNext] = FFI::Pointer::NULL
          viewport_state[:flags] = 0
          viewport_state[:viewportCount] = 1
          viewport_state[:pViewports] = FFI::Pointer::NULL
          viewport_state[:scissorCount] = 1
          viewport_state[:pScissors] = FFI::Pointer::NULL

          rasterizer = VulkanPipelineRasterizationStateCreateInfo.new
          rasterizer[:sType] = VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO
          rasterizer[:pNext] = FFI::Pointer::NULL
          rasterizer[:flags] = 0
          rasterizer[:depthClampEnable] = 0
          rasterizer[:rasterizerDiscardEnable] = 0
          rasterizer[:polygonMode] = VK_POLYGON_MODE_FILL
          rasterizer[:cullMode] = VK_CULL_MODE_NONE
          rasterizer[:frontFace] = VK_FRONT_FACE_CLOCKWISE
          rasterizer[:depthBiasEnable] = 0
          rasterizer[:lineWidth] = 1.0

          multisample = VulkanPipelineMultisampleStateCreateInfo.new
          multisample[:sType] = VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO
          multisample[:pNext] = FFI::Pointer::NULL
          multisample[:flags] = 0
          multisample[:rasterizationSamples] = VK_SAMPLE_COUNT_1_BIT
          multisample[:sampleShadingEnable] = 0
          multisample[:minSampleShading] = 1.0
          multisample[:pSampleMask] = FFI::Pointer::NULL
          multisample[:alphaToCoverageEnable] = 0
          multisample[:alphaToOneEnable] = 0

          blend_attachment = VulkanPipelineColorBlendAttachmentState.new
          blend_attachment[:blendEnable] = 0
          blend_attachment[:colorWriteMask] = VK_COLOR_COMPONENT_RGBA

          color_blend = VulkanPipelineColorBlendStateCreateInfo.new
          color_blend[:sType] = VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO
          color_blend[:pNext] = FFI::Pointer::NULL
          color_blend[:flags] = 0
          color_blend[:logicOpEnable] = 0
          color_blend[:attachmentCount] = 1
          color_blend[:pAttachments] = blend_attachment

          dynamic_states_buf = FFI::MemoryPointer.new(:uint32, 2)
          dynamic_states_buf.write_array_of_uint32([VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR])
          dynamic_state = VulkanPipelineDynamicStateCreateInfo.new
          dynamic_state[:sType] = VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO
          dynamic_state[:pNext] = FFI::Pointer::NULL
          dynamic_state[:flags] = 0
          dynamic_state[:dynamicStateCount] = 2
          dynamic_state[:pDynamicStates] = dynamic_states_buf

          pipeline_info = VulkanGraphicsPipelineCreateInfo.new
          pipeline_info[:sType] = VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO
          pipeline_info[:pNext] = FFI::Pointer::NULL
          pipeline_info[:flags] = 0
          pipeline_info[:stageCount] = 2
          pipeline_info[:pStages] = stages_mem
          pipeline_info[:pVertexInputState] = vertex_input
          pipeline_info[:pInputAssemblyState] = input_assembly
          pipeline_info[:pTessellationState] = FFI::Pointer::NULL
          pipeline_info[:pViewportState] = viewport_state
          pipeline_info[:pRasterizationState] = rasterizer
          pipeline_info[:pMultisampleState] = multisample
          pipeline_info[:pDepthStencilState] = FFI::Pointer::NULL
          pipeline_info[:pColorBlendState] = color_blend
          pipeline_info[:pDynamicState] = dynamic_state
          pipeline_info[:layout] = @pipeline_layout
          pipeline_info[:renderPass] = render_pass
          pipeline_info[:subpass] = 0
          pipeline_info[:basePipelineHandle] = 0
          pipeline_info[:basePipelineIndex] = -1

          output = FFI::MemoryPointer.new(:uint64)
          fn = @context.device_fn(
            "vkCreateGraphicsPipelines",
            [:pointer, :uint64, :uint32, :pointer, :pointer, :pointer],
            :int32
          )
          keep_alive = [
            entry_name, stages_mem, vert_stage, frag_stage, vertex_input, input_assembly,
            viewport_state, rasterizer, multisample, blend_attachment, color_blend,
            dynamic_states_buf, dynamic_state, pipeline_info
          ]
          result = fn.call(@device, 0, 1, pipeline_info, FFI::Pointer::NULL, output)
          keep_alive.clear
          @context.check_result!("vkCreateGraphicsPipelines", result)
          output.read_uint64
        ensure
          destroy_shader_module(frag_module) if frag_module != 0
          destroy_shader_module(vert_module) if vert_module != 0
        end
      end

      def destroy_shader_module(shader_module)
        return unless device_alive?

        @context.device_fn("vkDestroyShaderModule", [:pointer, :uint64, :pointer], :void)
          .call(@device, shader_module, FFI::Pointer::NULL)
      end

      def destroy_pipeline
        return if @pipeline == 0

        begin
          if device_alive?
            @context.device_fn("vkDestroyPipeline", [:pointer, :uint64, :pointer], :void)
              .call(@device, @pipeline, FFI::Pointer::NULL)
          end
        ensure
          @pipeline = 0
          @pipeline_render_pass_generation = nil
        end
      end

      def destroy_semaphores
        first_error = nil
        begin
          if device_alive?
            fn = @context.device_fn("vkDestroySemaphore", [:pointer, :uint64, :pointer], :void)
            @image_available_semaphores.each do |sem|
              next unless sem && sem != 0

              begin
                fn.call(@device, sem, FFI::Pointer::NULL)
              rescue StandardError => error
                first_error ||= error
              end
            end
            if @timeline_semaphore != 0
              begin
                fn.call(@device, @timeline_semaphore, FFI::Pointer::NULL)
              rescue StandardError => error
                first_error ||= error
              end
            end
          end
        rescue StandardError => error
          first_error ||= error
        ensure
          @image_available_semaphores.clear
          @timeline_semaphore = 0
        end
        raise first_error if first_error && $!.nil?
      end
    end
  end
end
