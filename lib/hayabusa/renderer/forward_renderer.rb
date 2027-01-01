# frozen_string_literal: true

require "ffi"
require_relative "../../../bindings/vulkan/generated_structs"
require_relative "../graphics/vulkan_context"
require_relative "../graphics/vulkan_swapchain"
require_relative "../graphics/triangle_renderer"
require_relative "../graphics/gpu_allocator"
require_relative "../graphics/gpu_buffer"
require_relative "../graphics/gpu_texture"
require_relative "../graphics/render_target"
require_relative "../math"
require_relative "camera3d"
require_relative "light"
require_relative "material"
require_relative "mesh_data"
require_relative "render_queue"
require_relative "gpu_mesh"

module Hayabusa
  module Renderer
    # Vulkan 1.2 Forward Renderer supporting mixed 3D (opaque + depth-sorted
    # transparent) and batched 2D rendering, zero-copy offscreen targets, and
    # optional 2D-only mode without depth/3D resource allocation.
    class ForwardRenderer
      DEFAULT_MESH3D_VERT_PATH = File.expand_path("../../../shaders/mesh3d.vert.spv", __dir__)
      DEFAULT_MESH3D_FRAG_PATH = File.expand_path("../../../shaders/mesh3d.frag.spv", __dir__)
      DEFAULT_SPRITE2D_VERT_PATH = File.expand_path("../../../shaders/sprite2d.vert.spv", __dir__)
      DEFAULT_SPRITE2D_FRAG_PATH = File.expand_path("../../../shaders/sprite2d.frag.spv", __dir__)
      DEFAULT_CLEAR_COLOR = [0.08, 0.1, 0.14, 1.0].freeze

      INITIAL_2D_VERTEX_BUFFER_BYTES = 64 * 1024
      INITIAL_2D_INDEX_BUFFER_BYTES = 16 * 1024
      DESCRIPTOR_POOL_MAX_SETS = 512
      DESCRIPTOR_POOL_SAMPLER_COUNT = 512
      DESCRIPTOR_POOL_UBO_COUNT = 512

      VK_ERROR_FRAGMENTED_POOL = -12
      VK_ERROR_OUT_OF_POOL_MEMORY = -1000069000

      VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO = 38
      VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO = 37
      VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO = 43
      VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO = 16
      VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO = 18
      VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO = 19
      VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO = 20
      VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO = 22
      VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO = 23
      VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO = 24
      VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO = 25
      VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO = 26
      VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO = 27
      VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO = 30
      VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO = 28
      VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO = 32
      VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO = 33
      VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO = 34
      VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET = 35
      VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO = 39
      VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO = 40
      VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO = 42
      VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO = 9
      VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO = 1000207002
      VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO = 1000207003
      VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO = 1000207004
      VK_STRUCTURE_TYPE_SUBMIT_INFO = 4
      VK_STRUCTURE_TYPE_PRESENT_INFO_KHR = 1000001001
      VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO = 14
      VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO = 15

      VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER = 1
      VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER = 6
      VK_SHADER_STAGE_VERTEX_BIT = 0x1
      VK_SHADER_STAGE_FRAGMENT_BIT = 0x10

      VK_FORMAT_R32G32_SFLOAT = 103
      VK_FORMAT_R32G32B32_SFLOAT = 106
      VK_FORMAT_R32G32B32A32_SFLOAT = 109
      VK_VERTEX_INPUT_RATE_VERTEX = 0
      VK_INDEX_TYPE_UINT32 = 1

      VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST = 3
      VK_POLYGON_MODE_FILL = 0
      VK_CULL_MODE_NONE = 0
      VK_CULL_MODE_BACK_BIT = 2
      VK_FRONT_FACE_COUNTER_CLOCKWISE = 0
      VK_FRONT_FACE_CLOCKWISE = 1
      VK_SAMPLE_COUNT_1_BIT = 0x1
      VK_COLOR_COMPONENT_RGBA = 0xf
      VK_DYNAMIC_STATE_VIEWPORT = 0
      VK_DYNAMIC_STATE_SCISSOR = 1
      VK_COMPARE_OP_LESS_OR_EQUAL = 3

      VK_BLEND_FACTOR_ZERO = 0
      VK_BLEND_FACTOR_ONE = 1
      VK_BLEND_FACTOR_SRC_ALPHA = 6
      VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA = 7
      VK_BLEND_OP_ADD = 0
      VK_BLEND_OP_REVERSE_SUBTRACT = 2

      VK_IMAGE_TYPE_2D = 1
      VK_IMAGE_VIEW_TYPE_2D = 1
      VK_IMAGE_TILING_OPTIMAL = 0
      VK_SHARING_MODE_EXCLUSIVE = 0
      VK_COMPONENT_SWIZZLE_IDENTITY = 0
      VK_IMAGE_ASPECT_DEPTH_BIT = 0x2
      VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT = 0x20
      VK_ATTACHMENT_LOAD_OP_CLEAR = 1
      VK_ATTACHMENT_LOAD_OP_DONT_CARE = 2
      VK_ATTACHMENT_STORE_OP_STORE = 0
      VK_ATTACHMENT_STORE_OP_DONT_CARE = 1
      VK_IMAGE_LAYOUT_UNDEFINED = 0
      VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL = 2
      VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL = 3
      VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL = 5
      VK_IMAGE_LAYOUT_PRESENT_SRC_KHR = 1000001002

      VK_PIPELINE_BIND_POINT_GRAPHICS = 0
      VK_SUBPASS_EXTERNAL = 0xffff_ffff
      VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT = 0x100
      VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT = 0x200
      VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT = 0x400
      VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT = 0x100
      VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT = 0x400
      VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT = 0x2
      VK_COMMAND_BUFFER_LEVEL_PRIMARY = 0
      VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT = 0x1
      VK_SUBPASS_CONTENTS_INLINE = 0
      VK_SEMAPHORE_TYPE_TIMELINE = 1

      BLEND_STATES = {
        opaque: {
          blend_enable: 0,
          src_color: VK_BLEND_FACTOR_ONE,
          dst_color: VK_BLEND_FACTOR_ZERO,
          color_op: VK_BLEND_OP_ADD,
          src_alpha: VK_BLEND_FACTOR_ONE,
          dst_alpha: VK_BLEND_FACTOR_ZERO,
          alpha_op: VK_BLEND_OP_ADD
        }.freeze,
        alpha: {
          blend_enable: 1,
          src_color: VK_BLEND_FACTOR_SRC_ALPHA,
          dst_color: VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
          color_op: VK_BLEND_OP_ADD,
          src_alpha: VK_BLEND_FACTOR_ONE,
          dst_alpha: VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
          alpha_op: VK_BLEND_OP_ADD
        }.freeze,
        add: {
          blend_enable: 1,
          src_color: VK_BLEND_FACTOR_SRC_ALPHA,
          dst_color: VK_BLEND_FACTOR_ONE,
          color_op: VK_BLEND_OP_ADD,
          src_alpha: VK_BLEND_FACTOR_ONE,
          dst_alpha: VK_BLEND_FACTOR_ONE,
          alpha_op: VK_BLEND_OP_ADD
        }.freeze,
        sub: {
          blend_enable: 1,
          src_color: VK_BLEND_FACTOR_SRC_ALPHA,
          dst_color: VK_BLEND_FACTOR_ONE,
          color_op: VK_BLEND_OP_REVERSE_SUBTRACT,
          src_alpha: VK_BLEND_FACTOR_ONE,
          dst_alpha: VK_BLEND_FACTOR_ONE,
          alpha_op: VK_BLEND_OP_ADD
        }.freeze
      }.freeze

      # Tracks cleanup callbacks paired with timeline semaphore completion values.
      class DeferredReleaseQueue
        def initialize
          @entries = []
        end

        def push(timeline_value, &block)
          raise ArgumentError, "block is required" unless block

          @entries << [timeline_value, block]
          self
        end

        def size
          @entries.length
        end

        def reap(completed_value)
          ready, pending = @entries.partition { |value, _| value <= completed_value }
          @entries = pending
          run_entries(ready)
        end

        def flush_all
          entries = @entries
          @entries = []
          run_entries(entries)
        end

        private

        def run_entries(entries)
          first_error = nil
          entries.each do |_, callback|
            begin
              callback.call
            rescue StandardError => error
              first_error ||= error
            end
          end
          raise first_error if first_error && $!.nil?
        end
      end

      FrameSlot = Struct.new(
        :command_buffer,
        :image_available_semaphore,
        :descriptor_pools,
        :active_pool_index,
        :vertex_buffer_2d,
        :index_buffer_2d,
        :scene_ubo_buffer,
        :timeline_value,
        keyword_init: true
      )

      attr_reader :allocator, :command_pool, :sampler_cache, :white_texture,
        :frames_in_flight, :resize_count, :swapchain, :depth_format, :timeline_value

      def self.validate_frames_in_flight!(frames_in_flight)
        unless frames_in_flight.is_a?(Integer) && (frames_in_flight == 1 || frames_in_flight == 2)
          raise ArgumentError, "frames_in_flight must be 1 or 2"
        end
      end

      def self.pipeline_cache_key(pass_kind, render_pass, render_pass_id, depth_test, depth_write, blend_mode)
        unless pass_kind == :mesh3d || pass_kind == :sprite2d
          raise ArgumentError, "invalid pass_kind: #{pass_kind.inspect}"
        end
        unless Material::VALID_BLEND_MODES.include?(blend_mode)
          raise ArgumentError, "invalid blend_mode: #{blend_mode.inspect}"
        end

        [pass_kind, render_pass, render_pass_id, !!depth_test, !!depth_write, blend_mode]
      end

      def self.blend_state_for(blend_mode)
        BLEND_STATES.fetch(blend_mode) do
          raise ArgumentError, "invalid blend_mode: #{blend_mode.inspect}"
        end
      end

      def self.effective_blend_mode(material, transparent_pass:)
        return material.effective_blend_mode if material.respond_to?(:effective_blend_mode)

        if transparent_pass && material.blend_mode == :opaque && material.color[3].to_f < 1.0
          :alpha
        else
          material.blend_mode
        end
      end

      def initialize(
        context,
        window,
        frames_in_flight: 2,
        enable_3d: true,
        clear_color: DEFAULT_CLEAR_COLOR
      )
        self.class.validate_frames_in_flight!(frames_in_flight)
        unless clear_color.is_a?(Array) && clear_color.length == 4
          raise ArgumentError, "clear_color must be a 4-element RGBA Array"
        end

        @context = context
        @window = window
        @device = context.device
        @frames_in_flight = frames_in_flight
        @depth_enabled = !!enable_3d
        @clear_color = clear_color.map(&:to_f).freeze

        @sprite2d_vert_spirv = Graphics::TriangleRenderer.load_spirv(DEFAULT_SPRITE2D_VERT_PATH)
        @sprite2d_frag_spirv = Graphics::TriangleRenderer.load_spirv(DEFAULT_SPRITE2D_FRAG_PATH)
        if @depth_enabled
          @mesh3d_vert_spirv = Graphics::TriangleRenderer.load_spirv(DEFAULT_MESH3D_VERT_PATH)
          @mesh3d_frag_spirv = Graphics::TriangleRenderer.load_spirv(DEFAULT_MESH3D_FRAG_PATH)
        end

        @allocator = nil
        @sampler_cache = nil
        @command_pool = 0
        @white_texture = nil
        @timeline_semaphore = 0
        @descriptor_layout_2d = 0
        @pipeline_layout_2d = 0
        @descriptor_layout_3d = 0
        @pipeline_layout_3d = 0
        @slots = []
        @swapchain = nil
        @depth_format = nil
        @swapchain_render_pass = 0
        @swapchain_render_pass_id = 0
        @swapchain_render_pass_format = nil
        @swapchain_color_render_pass = 0
        @swapchain_color_render_pass_id = 0
        @swapchain_color_render_pass_generation = nil
        @swapchain_depth_image = 0
        @swapchain_depth_allocation = nil
        @swapchain_depth_view = 0
        @swapchain_framebuffers = []
        @depth_targets_ready = false
        @pipelines = {}
        @deferred_releases = DeferredReleaseQueue.new

        @timeline_value = 0
        @current_slot = 0
        @resize_count = 0
        @framebuffer_resized = false
        @minimized = false
        @closed = false

        @frame_draw_calls = 0
        @frame_triangles = 0
        @frame_pipeline_binds = 0
        @frame_descriptor_updates = 0
        @frame_upload_bytes = 0
        @reset_stats_on_next_pass = false

        begin
          resolve_device_functions
          @allocator = Graphics::GpuAllocator.new(@context)
          @sampler_cache = Graphics::SamplerCache.new(@context)
          @command_pool = create_command_pool
          @white_texture = Graphics::GpuTexture.solid_white(@context, @allocator, @command_pool)
          @timeline_semaphore = create_semaphore(timeline: true)

          @descriptor_layout_2d = create_descriptor_set_layout_2d
          @pipeline_layout_2d = create_pipeline_layout(@descriptor_layout_2d, 64)
          if @depth_enabled
            @descriptor_layout_3d = create_descriptor_set_layout_3d
            @pipeline_layout_3d = create_pipeline_layout(@descriptor_layout_3d, Material::PUSH_CONSTANT_BYTE_SIZE)
          end

          command_buffers = allocate_command_buffers
          @frames_in_flight.times do |idx|
            # Push the slot before populating fields so close releases partial allocations on failure.
            slot = FrameSlot.new(
              command_buffer: command_buffers[idx],
              image_available_semaphore: 0,
              descriptor_pools: [],
              active_pool_index: 0,
              vertex_buffer_2d: nil,
              index_buffer_2d: nil,
              scene_ubo_buffer: nil,
              timeline_value: 0
            )
            @slots << slot
            slot.image_available_semaphore = create_semaphore(timeline: false)
            slot.descriptor_pools << create_descriptor_pool
            slot.vertex_buffer_2d = create_host_buffer(
              INITIAL_2D_VERTEX_BUFFER_BYTES,
              Graphics::GpuBuffer::VK_BUFFER_USAGE_VERTEX_BUFFER_BIT
            )
            slot.index_buffer_2d = create_host_buffer(
              INITIAL_2D_INDEX_BUFFER_BYTES,
              Graphics::GpuBuffer::VK_BUFFER_USAGE_INDEX_BUFFER_BIT
            )
            if @depth_enabled
              slot.scene_ubo_buffer = create_host_buffer(
                SceneLighting::UBO_BYTE_SIZE,
                Graphics::GpuBuffer::VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT
              )
            end
          end

          @swapchain = Graphics::VulkanSwapchain.new(@context, @window)
          if @depth_enabled
            @depth_format = Graphics::OffscreenRenderTarget.choose_depth_format(@context)
            if @swapchain.ready?
              build_swapchain_depth_targets
              @depth_targets_ready = true
            end
          else
            @swapchain_color_render_pass = @swapchain.render_pass
            @swapchain_color_render_pass_generation = @swapchain.render_pass_generation
            @swapchain_color_render_pass_id = if @swapchain_color_render_pass == 0
                                                0
                                              else
                                                Graphics::OffscreenRenderTarget.next_render_pass_id
                                              end
          end

          allocate_reusable_structs
        rescue StandardError
          close
          raise
        end
      end

      def closed?
        @closed
      end

      def depth_enabled?
        @depth_enabled
      end

      def clear_color=(color)
        raise Graphics::VulkanError, "ForwardRenderer is closed" if @closed
        raise ArgumentError, "expected RGBA color" unless color.is_a?(Array) && color.length == 4

        @clear_color = color.map(&:to_f).freeze
        @clear_values_buf.put_array_of_float(0, @clear_color)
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

      def create_mesh(mesh_data)
        raise Graphics::VulkanError, "ForwardRenderer is closed" if @closed

        GpuMesh.new(@context, @allocator, @command_pool, mesh_data)
      end

      def create_texture(width:, height:, pixels:, format: Graphics::GpuTexture::VK_FORMAT_R8G8B8A8_SRGB)
        raise Graphics::VulkanError, "ForwardRenderer is closed" if @closed

        Graphics::GpuTexture.new(
          @context,
          @allocator,
          @command_pool,
          width: width,
          height: height,
          pixels: pixels,
          format: format
        )
      end

      def create_offscreen_target(width:, height:, with_depth: @depth_enabled)
        raise Graphics::VulkanError, "ForwardRenderer is closed" if @closed

        Graphics::OffscreenRenderTarget.new(
          @context,
          @allocator,
          width: width,
          height: height,
          with_depth: with_depth
        )
      end

      def defer_release(timeline_value, &block)
        raise ArgumentError, "block is required" unless block
        if @closed
          block.call
          return self
        end

        @deferred_releases.push(timeline_value, &block)
        self
      end

      def defer_release_after_last_submit(&block)
        defer_release(@timeline_value, &block)
      end

      def destroy_pipelines_for_render_pass(render_pass, render_pass_id = nil)
        targets = []
        @pipelines.delete_if do |key, pipeline|
          if key[1] == render_pass && (render_pass_id.nil? || key[2] == render_pass_id)
            targets << pipeline
            true
          else
            false
          end
        end
        destroy_pipeline_handles(targets)
      end

      def release_offscreen_target(target)
        return if target.nil? || target.closed?

        render_pass = target.render_pass
        render_pass_id = target.respond_to?(:render_pass_id) ? target.render_pass_id : nil
        defer_release_after_last_submit do
          first_error = nil
          begin
            destroy_pipelines_for_render_pass(render_pass, render_pass_id) if render_pass && render_pass != 0
          rescue StandardError => error
            first_error ||= error
          end
          begin
            target.close
          rescue StandardError => error
            first_error ||= error
          end
          raise first_error if first_error && $!.nil?
        end
      end

      def completed_timeline_value
        return @timeline_value if @closed || @timeline_semaphore == 0 || !device_alive?

        value_ptr = FFI::MemoryPointer.new(:uint64, 1)
        result = @vk_get_semaphore_counter_value.call(@device, @timeline_semaphore, value_ptr)
        @context.check_result!("vkGetSemaphoreCounterValue", result)
        value_ptr.read_uint64
      end

      def reap_deferred(completed = completed_timeline_value)
        @deferred_releases.reap(completed)
      end

      def stats
        alloc_stats = @allocator ? @allocator.stats : { allocated_bytes: 0, used_bytes: 0 }
        {
          draw_calls: @frame_draw_calls,
          triangles: @frame_triangles,
          pipeline_binds: @frame_pipeline_binds,
          descriptor_updates: @frame_descriptor_updates,
          upload_bytes: @frame_upload_bytes,
          gpu_allocated_bytes: alloc_stats[:allocated_bytes],
          gpu_used_bytes: alloc_stats[:used_bytes],
          resize_count: @resize_count
        }
      end

      # Renders the queue into an OffscreenRenderTarget ending in SHADER_READ_ONLY_OPTIMAL
      # for zero-copy sampling in a subsequent 2D or ImGui pass on the same queue.
      def render_to_target(offscreen_target, queue, camera: nil, ambient_light: nil, directional_light: nil, ox: 0.0, oy: 0.0)
        raise Graphics::VulkanError, "ForwardRenderer is closed" if @closed
        if offscreen_target.nil? || offscreen_target.closed? || offscreen_target.framebuffer == 0
          raise Graphics::VulkanError, "offscreen target is closed or invalid"
        end
        validate_3d_requirements!(queue, camera)

        reset_frame_stats_if_needed
        slot = acquire_next_slot
        width, height = offscreen_target.extent
        record_forward_pass(
          slot: slot,
          render_pass: offscreen_target.render_pass,
          render_pass_id: offscreen_target.render_pass_id,
          framebuffer: offscreen_target.framebuffer,
          width: width,
          height: height,
          has_depth: offscreen_target.with_depth?,
          queue: queue,
          camera: camera,
          ambient_light: ambient_light,
          directional_light: directional_light,
          ox: ox,
          oy: oy
        )

        next_value = @timeline_value + 1
        @submit_cmd_bufs.write_pointer(slot.command_buffer)
        @offscreen_signal_values.write_uint64(next_value)
        @offscreen_signal_sems.write_uint64(@timeline_semaphore)
        result = @vk_queue_submit.call(@context.graphics_queue, 1, @offscreen_submit_info, 0)
        @context.check_result!("vkQueueSubmit", result)

        @timeline_value = next_value
        slot.timeline_value = next_value
        advance_slot
        :rendered
      end

      def render_frame(queue, camera: nil, ambient_light: nil, directional_light: nil, ox: 0.0, oy: 0.0)
        raise Graphics::VulkanError, "ForwardRenderer is closed" if @closed
        if @minimized
          @reset_stats_on_next_pass = true
          return :skipped
        end

        if !@swapchain.ready? || (@depth_enabled && !@depth_targets_ready) || @framebuffer_resized
          width, height = @window.pixel_size
          if width <= 0 || height <= 0
            @reset_stats_on_next_pass = true
            return :skipped
          end

          @framebuffer_resized = false
          unless recreate_swapchain(width, height)
            @reset_stats_on_next_pass = true
            return :skipped
          end
        end

        validate_3d_requirements!(queue, camera)
        reset_frame_stats_if_needed

        slot = acquire_next_slot
        acquired = false
        submitted = false
        begin
          if slot.image_available_semaphore == 0
            slot.image_available_semaphore = create_semaphore(timeline: false)
          end
          image_available = slot.image_available_semaphore
          acquire_result = @vk_acquire_next_image.call(
            @device,
            @swapchain.handle,
            Graphics::VulkanContext::UINT64_MAX,
            image_available,
            0,
            @image_index_buf
          )
          if acquire_result == Graphics::VulkanContext::VK_ERROR_OUT_OF_DATE_KHR
            @framebuffer_resized = false
            @reset_stats_on_next_pass = true
            width, height = @window.pixel_size
            return recreate_swapchain(width, height) ? :recreated : :skipped
          end

          suboptimal = (acquire_result == Graphics::VulkanContext::VK_SUBOPTIMAL_KHR)
          @context.check_result!("vkAcquireNextImageKHR", acquire_result) unless suboptimal
          acquired = true
          image_index = @image_index_buf.read_uint32

          width, height = @swapchain.extent
          render_pass = @depth_enabled ? @swapchain_render_pass : @swapchain.render_pass
          render_pass_id = @depth_enabled ? @swapchain_render_pass_id : @swapchain_color_render_pass_id
          framebuffer = @depth_enabled ? @swapchain_framebuffers.fetch(image_index) : @swapchain.framebuffer(image_index)

          record_forward_pass(
            slot: slot,
            render_pass: render_pass,
            render_pass_id: render_pass_id,
            framebuffer: framebuffer,
            width: width,
            height: height,
            has_depth: @depth_enabled,
            queue: queue,
            camera: camera,
            ambient_light: ambient_light,
            directional_light: directional_light,
            ox: ox,
            oy: oy
          )

          render_finished = @swapchain.render_finished_semaphore(image_index)
          next_value = @timeline_value + 1
          @submit_wait_sems.write_uint64(image_available)
          @submit_signal_sems.put_uint64(0, render_finished)
          @submit_signal_values.put_uint64(8, next_value)
          @submit_cmd_bufs.write_pointer(slot.command_buffer)

          result = @vk_queue_submit.call(@context.graphics_queue, 1, @swapchain_submit_info, 0)
          @context.check_result!("vkQueueSubmit", result)
          submitted = true
          @timeline_value = next_value
          slot.timeline_value = next_value

          @present_wait_sems.write_uint64(render_finished)
          @present_swapchains.write_uint64(@swapchain.handle)
          @present_image_indices.write_uint32(image_index)
          present_result = @vk_queue_present.call(@context.present_queue, @present_info)
          present_out_of_date = (present_result == Graphics::VulkanContext::VK_ERROR_OUT_OF_DATE_KHR)
          present_suboptimal = (present_result == Graphics::VulkanContext::VK_SUBOPTIMAL_KHR)
          unless present_out_of_date || present_suboptimal
            @context.check_result!("vkQueuePresentKHR", present_result)
          end

          if present_out_of_date || present_suboptimal || suboptimal || @framebuffer_resized
            @framebuffer_resized = false
            new_width, new_height = @window.pixel_size
            recreate_swapchain(new_width, new_height)
          end

          advance_slot
          @reset_stats_on_next_pass = true
          :rendered
        ensure
          if acquired && !submitted
            replace_image_available_semaphore(slot)
            @framebuffer_resized = true
            @reset_stats_on_next_pass = true
          end
        end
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
          if device_alive? && (@command_pool != 0 || @swapchain)
            capture.call { @context.device_wait_idle }
          end

          capture.call { @deferred_releases.flush_all }
          capture.call { destroy_all_pipelines }
          capture.call { destroy_handle("vkDestroyPipelineLayout", @pipeline_layout_3d) }
          @pipeline_layout_3d = 0
          capture.call { destroy_handle("vkDestroyPipelineLayout", @pipeline_layout_2d) }
          @pipeline_layout_2d = 0
          capture.call { destroy_handle("vkDestroyDescriptorSetLayout", @descriptor_layout_3d) }
          @descriptor_layout_3d = 0
          capture.call { destroy_handle("vkDestroyDescriptorSetLayout", @descriptor_layout_2d) }
          @descriptor_layout_2d = 0

          @slots.each do |slot|
            slot.descriptor_pools.each do |pool|
              capture.call { destroy_handle("vkDestroyDescriptorPool", pool) }
            end
            slot.descriptor_pools.clear
            capture.call { slot.vertex_buffer_2d&.close }
            capture.call { slot.index_buffer_2d&.close }
            capture.call { slot.scene_ubo_buffer&.close }
            capture.call { destroy_handle("vkDestroySemaphore", slot.image_available_semaphore) }
          end
          @slots.clear

          capture.call { destroy_swapchain_depth_targets }
          capture.call { destroy_swapchain_render_pass }
          capture.call { @swapchain&.close }
          @swapchain = nil

          capture.call { destroy_handle("vkDestroySemaphore", @timeline_semaphore) }
          @timeline_semaphore = 0

          capture.call { @white_texture&.close }
          @white_texture = nil
          capture.call { @sampler_cache&.close }
          @sampler_cache = nil

          capture.call { destroy_handle("vkDestroyCommandPool", @command_pool) }
          @command_pool = 0
          capture.call { @allocator&.close }
          @allocator = nil
        ensure
          @closed = true
        end

        raise first_error if first_error && $!.nil?
      end

      private

      def device_alive?
        !@context.closed? && @device && !@device.null?
      end

      def destroy_handle(fn_name, handle)
        return if handle.nil? || handle == 0 || !device_alive?

        @context.device_fn(fn_name, [:pointer, :uint64, :pointer], :void)
          .call(@device, handle, FFI::Pointer::NULL)
      end

      def reset_frame_stats_if_needed
        return unless @reset_stats_on_next_pass

        @frame_draw_calls = 0
        @frame_triangles = 0
        @frame_pipeline_binds = 0
        @frame_descriptor_updates = 0
        @frame_upload_bytes = 0
        @reset_stats_on_next_pass = false
      end

      def validate_3d_requirements!(queue, camera)
        return unless queue.has_3d?
        raise Graphics::VulkanError, "3D rendering is disabled (enable_3d: false)" unless @depth_enabled
        raise ArgumentError, "camera is required when rendering 3D meshes" if camera.nil?
      end

      def acquire_next_slot
        slot = @slots[@current_slot]
        wait_value = slot.timeline_value
        if wait_value > 0
          @wait_sems_buf.write_uint64(@timeline_semaphore)
          @wait_values_buf.write_uint64(wait_value)
          result = @vk_wait_semaphores.call(@device, @semaphore_wait_info, Graphics::VulkanContext::UINT64_MAX)
          @context.check_result!("vkWaitSemaphores", result)
          reap_deferred(wait_value)
        end

        slot.descriptor_pools.each do |pool|
          result = @vk_reset_descriptor_pool.call(@device, pool, 0)
          @context.check_result!("vkResetDescriptorPool", result)
        end
        slot.active_pool_index = 0
        slot
      end

      # If vkAcquireNextImageKHR succeeded but submission failed, the binary semaphore may
      # remain signaled/pending; drain best-effort, destroy it, and replace with a clean one.
      def replace_image_available_semaphore(slot)
        old_semaphore = slot.image_available_semaphore
        slot.image_available_semaphore = 0
        return unless device_alive?

        if old_semaphore != 0
          begin
            @context.device_wait_idle
          rescue StandardError
            nil
          end
          begin
            destroy_handle("vkDestroySemaphore", old_semaphore)
          rescue StandardError
            nil
          end
        end

        begin
          slot.image_available_semaphore = create_semaphore(timeline: false)
        rescue StandardError
          slot.image_available_semaphore = 0
        end
      end

      def advance_slot
        @current_slot = (@current_slot + 1) % @frames_in_flight
      end

      def record_forward_pass(slot:, render_pass:, render_pass_id:, framebuffer:, width:, height:, has_depth:, queue:, camera:, ambient_light:, directional_light:, ox:, oy:)
        cmd = slot.command_buffer
        @context.check_result!("vkResetCommandBuffer", @vk_reset_command_buffer.call(cmd, 0))
        @context.check_result!("vkBeginCommandBuffer", @vk_begin_command_buffer.call(cmd, @cmd_begin_info))

        @rp_begin_info[:renderPass] = render_pass
        @rp_begin_info[:framebuffer] = framebuffer
        @rp_area_extent[:width] = width
        @rp_area_extent[:height] = height
        @rp_begin_info[:clearValueCount] = has_depth ? 2 : 1
        @vk_cmd_begin_render_pass.call(cmd, @rp_begin_info, VK_SUBPASS_CONTENTS_INLINE)

        @viewport[:width] = width.to_f
        @viewport[:height] = height.to_f
        @vk_cmd_set_viewport.call(cmd, 0, 1, @viewport)
        @scissor_extent[:width] = width
        @scissor_extent[:height] = height
        @vk_cmd_set_scissor.call(cmd, 0, 1, @scissor)

        @bound_pipeline = 0

        if queue.has_3d?
          record_3d_pass(cmd, slot, render_pass, render_pass_id, has_depth, queue, camera, ambient_light, directional_light)
        end

        if queue.has_2d?
          record_2d_pass(cmd, slot, render_pass, render_pass_id, has_depth, width, height, queue, ox, oy)
        end

        @vk_cmd_end_render_pass.call(cmd)
        @context.check_result!("vkEndCommandBuffer", @vk_end_command_buffer.call(cmd))
      end

      def record_3d_pass(cmd, slot, render_pass, render_pass_id, has_depth, queue, camera, ambient_light, directional_light)
        amb = ambient_light || AmbientLight.new
        dir = directional_light || DirectionalLight.new
        view_proj = compute_view_projection(camera)

        ubo_bytes = SceneLighting.pack_ubo(view_proj, directional_light: dir, ambient_light: amb, lit: true)
        slot.scene_ubo_buffer.write(ubo_bytes)
        @frame_upload_bytes += ubo_bytes.bytesize

        draw_3d_list(cmd, slot, render_pass, render_pass_id, has_depth, queue.opaque_3d_commands, depth_write: true)
        draw_3d_list(cmd, slot, render_pass, render_pass_id, has_depth, queue.transparent_3d_commands(camera.position), depth_write: false)
      end

      def compute_view_projection(camera)
        can_adjust_aspect = camera.respond_to?(:aspect) && camera.respond_to?(:aspect=) && @viewport[:height] > 0.0
        return camera.view_projection unless can_adjust_aspect

        target_aspect = @viewport[:width] / @viewport[:height]
        original_aspect = camera.aspect
        return camera.view_projection if original_aspect == target_aspect

        begin
          camera.aspect = target_aspect
          camera.view_projection
        ensure
          camera.aspect = original_aspect
        end
      end

      def draw_3d_list(cmd, slot, render_pass, render_pass_id, has_depth, commands, depth_write:)
        return if commands.empty?

        transparent_pass = !depth_write
        commands.each do |draw_cmd|
          material = draw_cmd.material
          mesh = draw_cmd.mesh
          blend_mode = self.class.effective_blend_mode(material, transparent_pass: transparent_pass)
          pipeline = fetch_or_create_pipeline(
            pass_kind: :mesh3d,
            render_pass: render_pass,
            render_pass_id: render_pass_id,
            has_depth: has_depth,
            depth_test: has_depth,
            depth_write: has_depth && depth_write,
            blend_mode: blend_mode
          )
          bind_pipeline(cmd, pipeline)

          image_view = resolve_image_view(material.texture)
          sampler = resolve_sampler(material.sampler_key)
          desc_set = allocate_descriptor_set(slot, @descriptor_layout_3d)
          update_descriptor_set_3d(desc_set, slot.scene_ubo_buffer, image_view, sampler)
          bind_descriptor_set(cmd, @pipeline_layout_3d, desc_set)

          @mesh_push_buf.put_bytes(0, material.pack_push_constants(draw_cmd.transform))
          @vk_cmd_push_constants.call(
            cmd,
            @pipeline_layout_3d,
            VK_SHADER_STAGE_VERTEX_BIT,
            0,
            Material::PUSH_CONSTANT_BYTE_SIZE,
            @mesh_push_buf
          )

          @vertex_buffers_buf.write_uint64(mesh.vertex_buffer.handle)
          @vk_cmd_bind_vertex_buffers.call(cmd, 0, 1, @vertex_buffers_buf, @vertex_offsets_buf)
          @vk_cmd_bind_index_buffer.call(cmd, mesh.index_buffer.handle, 0, VK_INDEX_TYPE_UINT32)
          @vk_cmd_draw_indexed.call(cmd, mesh.index_count, 1, 0, 0, 0)

          @frame_draw_calls += 1
          @frame_triangles += mesh.triangle_count
        end
      end

      def record_2d_pass(cmd, slot, render_pass, render_pass_id, has_depth, width, height, queue, ox, oy)
        batch_data = queue.build_2d_batches(ox: ox, oy: oy)
        batches = batch_data[:batches]
        return if batches.empty?

        vert_bytes = batch_data[:vertices_bytes]
        idx_bytes = batch_data[:indices_bytes]

        slot.vertex_buffer_2d = ensure_host_buffer_capacity(
          slot.vertex_buffer_2d,
          vert_bytes.bytesize,
          Graphics::GpuBuffer::VK_BUFFER_USAGE_VERTEX_BUFFER_BIT
        )
        slot.index_buffer_2d = ensure_host_buffer_capacity(
          slot.index_buffer_2d,
          idx_bytes.bytesize,
          Graphics::GpuBuffer::VK_BUFFER_USAGE_INDEX_BUFFER_BIT
        )

        slot.vertex_buffer_2d.write(vert_bytes)
        slot.index_buffer_2d.write(idx_bytes)
        @frame_upload_bytes += vert_bytes.bytesize + idx_bytes.bytesize

        ortho = Math::Matrix4.orthographic_vulkan(0.0, width.to_f, 0.0, height.to_f)
        @sprite_push_buf.put_bytes(0, ortho.pack_f32)
        @vk_cmd_push_constants.call(cmd, @pipeline_layout_2d, VK_SHADER_STAGE_VERTEX_BIT, 0, 64, @sprite_push_buf)

        @vertex_buffers_buf.write_uint64(slot.vertex_buffer_2d.handle)
        @vk_cmd_bind_vertex_buffers.call(cmd, 0, 1, @vertex_buffers_buf, @vertex_offsets_buf)
        @vk_cmd_bind_index_buffer.call(cmd, slot.index_buffer_2d.handle, 0, VK_INDEX_TYPE_UINT32)

        batches.each do |batch|
          pipeline = fetch_or_create_pipeline(
            pass_kind: :sprite2d,
            render_pass: render_pass,
            render_pass_id: render_pass_id,
            has_depth: has_depth,
            depth_test: false,
            depth_write: false,
            blend_mode: batch[:blend_mode]
          )
          bind_pipeline(cmd, pipeline)

          image_view = resolve_image_view(batch[:texture])
          sampler = resolve_sampler(batch[:sampler_key])
          desc_set = allocate_descriptor_set(slot, @descriptor_layout_2d)
          update_descriptor_set_2d(desc_set, image_view, sampler)
          bind_descriptor_set(cmd, @pipeline_layout_2d, desc_set)

          @vk_cmd_draw_indexed.call(cmd, batch[:index_count], 1, batch[:index_offset], 0, 0)
          @frame_draw_calls += 1
          @frame_triangles += batch[:index_count] / 3
        end
      end

      def ensure_host_buffer_capacity(current_buffer, required_bytes, usage)
        return current_buffer if required_bytes <= current_buffer.size

        new_size = [current_buffer.size * 2, required_bytes].max
        replacement = create_host_buffer(new_size, usage)
        old_buffer = current_buffer
        defer_release(@timeline_value) { old_buffer.close }
        replacement
      end

      def bind_pipeline(cmd, pipeline)
        return if @bound_pipeline == pipeline

        @vk_cmd_bind_pipeline.call(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline)
        @bound_pipeline = pipeline
        @frame_pipeline_binds += 1
      end

      def bind_descriptor_set(cmd, layout, desc_set)
        @bind_desc_set_buf.write_uint64(desc_set)
        @vk_cmd_bind_descriptor_sets.call(
          cmd,
          VK_PIPELINE_BIND_POINT_GRAPHICS,
          layout,
          0,
          1,
          @bind_desc_set_buf,
          0,
          FFI::Pointer::NULL
        )
      end

      def resolve_image_view(texture)
        return @white_texture.image_view if texture.nil?
        return texture.image_view if texture.respond_to?(:image_view) && texture.image_view != 0
        return texture.color_image_view if texture.respond_to?(:color_image_view) && texture.color_image_view != 0

        raise ArgumentError, "texture must respond to #image_view or #color_image_view (got #{texture.class})"
      end

      def resolve_sampler(sampler_key)
        return @sampler_cache.get if sampler_key.nil?

        @sampler_cache.get(
          mag_filter: sampler_key.fetch(:mag_filter, :linear),
          min_filter: sampler_key.fetch(:min_filter, :linear),
          address_mode: sampler_key.fetch(:address_mode, :clamp_to_edge)
        )
      end

      def swapchain_depth_targets_present?
        !@swapchain_framebuffers.empty? ||
          @swapchain_depth_view != 0 ||
          @swapchain_depth_image != 0 ||
          !@swapchain_depth_allocation.nil?
      end

      def recreate_swapchain(width, height)
        old_color_rp = @swapchain_color_render_pass
        old_color_rp_id = @swapchain_color_render_pass_id
        old_color_gen = @swapchain_color_render_pass_generation

        if @depth_enabled
          @depth_targets_ready = false
          if swapchain_depth_targets_present?
            @context.device_wait_idle if device_alive?
            destroy_swapchain_depth_targets
          end

          ready = @swapchain.recreate(width, height)
          if ready
            build_swapchain_depth_targets
            @depth_targets_ready = true
            @resize_count += 1
          end
          ready
        else
          ready = false
          begin
            ready = @swapchain.recreate(width, height)
          ensure
            new_color_rp = @swapchain.render_pass
            new_color_gen = @swapchain.render_pass_generation
            if new_color_rp != old_color_rp || new_color_gen != old_color_gen
              @swapchain_color_render_pass = new_color_rp
              @swapchain_color_render_pass_generation = new_color_gen
              @swapchain_color_render_pass_id = new_color_rp == 0 ? 0 : Graphics::OffscreenRenderTarget.next_render_pass_id
              destroy_pipelines_for_render_pass(old_color_rp, old_color_rp_id) if old_color_rp != 0
            end
          end
          @resize_count += 1 if ready
          ready
        end
      end

      def build_swapchain_depth_targets
        if @swapchain_render_pass == 0 || @swapchain_render_pass_format != @swapchain.format
          old_render_pass = @swapchain_render_pass
          old_render_pass_id = @swapchain_render_pass_id
          destroy_pipelines_for_render_pass(old_render_pass, old_render_pass_id) if old_render_pass != 0
          destroy_swapchain_render_pass
          @swapchain_render_pass_format = @swapchain.format
          @swapchain_render_pass = create_swapchain_depth_render_pass(@swapchain.format, @depth_format)
          @swapchain_render_pass_id = Graphics::OffscreenRenderTarget.next_render_pass_id
        end

        width, height = @swapchain.extent
        @swapchain_depth_image, @swapchain_depth_allocation = create_depth_image(width, height, @depth_format)
        @swapchain_depth_view = create_depth_image_view(@swapchain_depth_image, @depth_format)
        @swapchain_framebuffers = @swapchain.image_views.map do |color_view|
          create_framebuffer(@swapchain_render_pass, [color_view, @swapchain_depth_view], width, height)
        end
      rescue StandardError
        destroy_swapchain_depth_targets
        raise
      end

      def destroy_swapchain_depth_targets
        @depth_targets_ready = false
        @swapchain_framebuffers.each { |fb| destroy_handle("vkDestroyFramebuffer", fb) }
        @swapchain_framebuffers.clear
        destroy_handle("vkDestroyImageView", @swapchain_depth_view)
        @swapchain_depth_view = 0
        destroy_handle("vkDestroyImage", @swapchain_depth_image)
        @swapchain_depth_image = 0
        if @swapchain_depth_allocation
          @allocator&.free(@swapchain_depth_allocation)
          @swapchain_depth_allocation = nil
        end
      end

      def destroy_swapchain_render_pass
        destroy_handle("vkDestroyRenderPass", @swapchain_render_pass)
        @swapchain_render_pass = 0
        @swapchain_render_pass_id = 0
        @swapchain_render_pass_format = nil
      end

      def fetch_or_create_pipeline(pass_kind:, render_pass:, render_pass_id:, has_depth:, depth_test:, depth_write:, blend_mode:)
        key = self.class.pipeline_cache_key(pass_kind, render_pass, render_pass_id, depth_test, depth_write, blend_mode)
        cached = @pipelines[key]
        return cached if cached

        pipeline = create_graphics_pipeline(
          pass_kind: pass_kind,
          render_pass: render_pass,
          has_depth: has_depth,
          depth_test: depth_test,
          depth_write: depth_write,
          blend_mode: blend_mode
        )
        @pipelines[key] = pipeline
        pipeline
      end

      def destroy_all_pipelines
        targets = @pipelines.values
        @pipelines.clear
        destroy_pipeline_handles(targets)
      end

      def destroy_pipeline_handles(handles)
        first_error = nil
        handles.each do |pipeline|
          begin
            destroy_handle("vkDestroyPipeline", pipeline)
          rescue StandardError => error
            first_error ||= error
          end
        end
        raise first_error if first_error && $!.nil?
      end

      def resolve_device_functions
        @vk_wait_semaphores = @context.device_fn("vkWaitSemaphores", [:pointer, :pointer, :uint64], :int32)
        @vk_get_semaphore_counter_value = @context.device_fn("vkGetSemaphoreCounterValue", [:pointer, :uint64, :pointer], :int32)
        @vk_acquire_next_image = @context.device_fn(
          "vkAcquireNextImageKHR",
          [:pointer, :uint64, :uint64, :uint64, :uint64, :pointer],
          :int32
        )
        @vk_reset_descriptor_pool = @context.device_fn("vkResetDescriptorPool", [:pointer, :uint64, :uint32], :int32)
        @vk_allocate_descriptor_sets = @context.device_fn("vkAllocateDescriptorSets", [:pointer, :pointer, :pointer], :int32)
        @vk_update_descriptor_sets = @context.device_fn("vkUpdateDescriptorSets", [:pointer, :uint32, :pointer, :uint32, :pointer], :void)
        @vk_reset_command_buffer = @context.device_fn("vkResetCommandBuffer", [:pointer, :uint32], :int32)
        @vk_begin_command_buffer = @context.device_fn("vkBeginCommandBuffer", [:pointer, :pointer], :int32)
        @vk_cmd_begin_render_pass = @context.device_fn("vkCmdBeginRenderPass", [:pointer, :pointer, :uint32], :void)
        @vk_cmd_bind_pipeline = @context.device_fn("vkCmdBindPipeline", [:pointer, :uint32, :uint64], :void)
        @vk_cmd_set_viewport = @context.device_fn("vkCmdSetViewport", [:pointer, :uint32, :uint32, :pointer], :void)
        @vk_cmd_set_scissor = @context.device_fn("vkCmdSetScissor", [:pointer, :uint32, :uint32, :pointer], :void)
        @vk_cmd_bind_descriptor_sets = @context.device_fn(
          "vkCmdBindDescriptorSets",
          [:pointer, :uint32, :uint64, :uint32, :uint32, :pointer, :uint32, :pointer],
          :void
        )
        @vk_cmd_push_constants = @context.device_fn(
          "vkCmdPushConstants",
          [:pointer, :uint64, :uint32, :uint32, :uint32, :pointer],
          :void
        )
        @vk_cmd_bind_vertex_buffers = @context.device_fn(
          "vkCmdBindVertexBuffers",
          [:pointer, :uint32, :uint32, :pointer, :pointer],
          :void
        )
        @vk_cmd_bind_index_buffer = @context.device_fn(
          "vkCmdBindIndexBuffer",
          [:pointer, :uint64, :uint64, :uint32],
          :void
        )
        @vk_cmd_draw_indexed = @context.device_fn(
          "vkCmdDrawIndexed",
          [:pointer, :uint32, :uint32, :uint32, :int32, :uint32],
          :void
        )
        @vk_cmd_end_render_pass = @context.device_fn("vkCmdEndRenderPass", [:pointer], :void)
        @vk_end_command_buffer = @context.device_fn("vkEndCommandBuffer", [:pointer], :int32)
        @vk_queue_submit = @context.device_fn("vkQueueSubmit", [:pointer, :uint32, :pointer, :uint64], :int32)
        @vk_queue_present = @context.device_fn("vkQueuePresentKHR", [:pointer, :pointer], :int32)
      end

      def allocate_reusable_structs
        @wait_sems_buf = FFI::MemoryPointer.new(:uint64, 1)
        @wait_values_buf = FFI::MemoryPointer.new(:uint64, 1)
        @semaphore_wait_info = Graphics::VulkanSemaphoreWaitInfo.new
        @semaphore_wait_info[:sType] = VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO
        @semaphore_wait_info[:pNext] = FFI::Pointer::NULL
        @semaphore_wait_info[:flags] = 0
        @semaphore_wait_info[:semaphoreCount] = 1
        @semaphore_wait_info[:pSemaphores] = @wait_sems_buf
        @semaphore_wait_info[:pValues] = @wait_values_buf

        @image_index_buf = FFI::MemoryPointer.new(:uint32, 1)

        @cmd_begin_info = Graphics::VulkanCommandBufferBeginInfo.new
        @cmd_begin_info[:sType] = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
        @cmd_begin_info[:pNext] = FFI::Pointer::NULL
        @cmd_begin_info[:flags] = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT
        @cmd_begin_info[:pInheritanceInfo] = FFI::Pointer::NULL

        # Two VkClearValue slots (16 bytes each): color + depth/stencil.
        @clear_values_buf = FFI::MemoryPointer.new(:char, 32)
        @clear_values_buf.put_array_of_float(0, @clear_color)
        @clear_values_buf.put_float(16, 1.0)
        @clear_values_buf.put_uint32(20, 0)

        @rp_begin_info = Graphics::VulkanRenderPassBeginInfo.new
        @rp_begin_info[:sType] = VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO
        @rp_begin_info[:pNext] = FFI::Pointer::NULL
        @rp_begin_info[:renderArea][:offset][:x] = 0
        @rp_begin_info[:renderArea][:offset][:y] = 0
        @rp_begin_info[:clearValueCount] = @depth_enabled ? 2 : 1
        @rp_begin_info[:pClearValues] = @clear_values_buf
        @rp_area_extent = @rp_begin_info[:renderArea][:extent]

        @viewport = Graphics::VulkanViewport.new
        @viewport[:x] = 0.0
        @viewport[:y] = 0.0
        @viewport[:minDepth] = 0.0
        @viewport[:maxDepth] = 1.0

        @scissor = Graphics::VulkanRect2D.new
        @scissor[:offset][:x] = 0
        @scissor[:offset][:y] = 0
        @scissor_extent = @scissor[:extent]

        @submit_cmd_bufs = FFI::MemoryPointer.new(:pointer, 1)

        @offscreen_signal_sems = FFI::MemoryPointer.new(:uint64, 1)
        @offscreen_signal_values = FFI::MemoryPointer.new(:uint64, 1)
        @offscreen_timeline_info = Graphics::VulkanTimelineSemaphoreSubmitInfo.new
        @offscreen_timeline_info[:sType] = VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO
        @offscreen_timeline_info[:pNext] = FFI::Pointer::NULL
        @offscreen_timeline_info[:waitSemaphoreValueCount] = 0
        @offscreen_timeline_info[:pWaitSemaphoreValues] = FFI::Pointer::NULL
        @offscreen_timeline_info[:signalSemaphoreValueCount] = 1
        @offscreen_timeline_info[:pSignalSemaphoreValues] = @offscreen_signal_values

        @offscreen_submit_info = Graphics::VulkanSubmitInfo.new
        @offscreen_submit_info[:sType] = VK_STRUCTURE_TYPE_SUBMIT_INFO
        @offscreen_submit_info[:pNext] = @offscreen_timeline_info
        @offscreen_submit_info[:waitSemaphoreCount] = 0
        @offscreen_submit_info[:pWaitSemaphores] = FFI::Pointer::NULL
        @offscreen_submit_info[:pWaitDstStageMask] = FFI::Pointer::NULL
        @offscreen_submit_info[:commandBufferCount] = 1
        @offscreen_submit_info[:pCommandBuffers] = @submit_cmd_bufs
        @offscreen_submit_info[:signalSemaphoreCount] = 1
        @offscreen_submit_info[:pSignalSemaphores] = @offscreen_signal_sems

        @submit_wait_sems = FFI::MemoryPointer.new(:uint64, 1)
        @submit_wait_stages = FFI::MemoryPointer.new(:uint32, 1)
        @submit_wait_stages.write_uint32(VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT)
        @submit_wait_values = FFI::MemoryPointer.new(:uint64, 1)
        @submit_wait_values.write_uint64(0)

        @submit_signal_sems = FFI::MemoryPointer.new(:uint64, 2)
        @submit_signal_sems.put_uint64(8, @timeline_semaphore)
        @submit_signal_values = FFI::MemoryPointer.new(:uint64, 2)
        @submit_signal_values.put_uint64(0, 0)

        @swapchain_timeline_info = Graphics::VulkanTimelineSemaphoreSubmitInfo.new
        @swapchain_timeline_info[:sType] = VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO
        @swapchain_timeline_info[:pNext] = FFI::Pointer::NULL
        @swapchain_timeline_info[:waitSemaphoreValueCount] = 1
        @swapchain_timeline_info[:pWaitSemaphoreValues] = @submit_wait_values
        @swapchain_timeline_info[:signalSemaphoreValueCount] = 2
        @swapchain_timeline_info[:pSignalSemaphoreValues] = @submit_signal_values

        @swapchain_submit_info = Graphics::VulkanSubmitInfo.new
        @swapchain_submit_info[:sType] = VK_STRUCTURE_TYPE_SUBMIT_INFO
        @swapchain_submit_info[:pNext] = @swapchain_timeline_info
        @swapchain_submit_info[:waitSemaphoreCount] = 1
        @swapchain_submit_info[:pWaitSemaphores] = @submit_wait_sems
        @swapchain_submit_info[:pWaitDstStageMask] = @submit_wait_stages
        @swapchain_submit_info[:commandBufferCount] = 1
        @swapchain_submit_info[:pCommandBuffers] = @submit_cmd_bufs
        @swapchain_submit_info[:signalSemaphoreCount] = 2
        @swapchain_submit_info[:pSignalSemaphores] = @submit_signal_sems

        @present_wait_sems = FFI::MemoryPointer.new(:uint64, 1)
        @present_swapchains = FFI::MemoryPointer.new(:uint64, 1)
        @present_image_indices = FFI::MemoryPointer.new(:uint32, 1)

        @present_info = Graphics::VulkanPresentInfoKHR.new
        @present_info[:sType] = VK_STRUCTURE_TYPE_PRESENT_INFO_KHR
        @present_info[:pNext] = FFI::Pointer::NULL
        @present_info[:waitSemaphoreCount] = 1
        @present_info[:pWaitSemaphores] = @present_wait_sems
        @present_info[:swapchainCount] = 1
        @present_info[:pSwapchains] = @present_swapchains
        @present_info[:pImageIndices] = @present_image_indices
        @present_info[:pResults] = FFI::Pointer::NULL

        # Pre-allocate per-draw descriptor and vertex/push-constant buffers to avoid hot-path FFI churn.
        @vertex_buffers_buf = FFI::MemoryPointer.new(:uint64, 1)
        @vertex_offsets_buf = FFI::MemoryPointer.new(:uint64, 1)
        @vertex_offsets_buf.write_uint64(0)
        @mesh_push_buf = FFI::MemoryPointer.new(:char, Material::PUSH_CONSTANT_BYTE_SIZE)
        @sprite_push_buf = FFI::MemoryPointer.new(:char, 64)

        @desc_set_layout_buf = FFI::MemoryPointer.new(:uint64, 1)
        @desc_set_out_buf = FFI::MemoryPointer.new(:uint64, 1)
        @bind_desc_set_buf = FFI::MemoryPointer.new(:uint64, 1)

        @desc_alloc_info = Graphics::VulkanDescriptorSetAllocateInfo.new
        @desc_alloc_info[:sType] = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO
        @desc_alloc_info[:pNext] = FFI::Pointer::NULL
        @desc_alloc_info[:descriptorSetCount] = 1
        @desc_alloc_info[:pSetLayouts] = @desc_set_layout_buf

        @desc_img_info = Graphics::VulkanDescriptorImageInfo.new
        @desc_img_info[:imageLayout] = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL

        @desc_buf_info = Graphics::VulkanDescriptorBufferInfo.new
        @desc_buf_info[:offset] = 0
        @desc_buf_info[:range] = SceneLighting::UBO_BYTE_SIZE

        @desc_write_2d = Graphics::VulkanWriteDescriptorSet.new
        @desc_write_2d[:sType] = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET
        @desc_write_2d[:pNext] = FFI::Pointer::NULL
        @desc_write_2d[:dstBinding] = 0
        @desc_write_2d[:dstArrayElement] = 0
        @desc_write_2d[:descriptorCount] = 1
        @desc_write_2d[:descriptorType] = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER
        @desc_write_2d[:pImageInfo] = @desc_img_info
        @desc_write_2d[:pBufferInfo] = FFI::Pointer::NULL
        @desc_write_2d[:pTexelBufferView] = FFI::Pointer::NULL

        @desc_writes_3d_mem = FFI::MemoryPointer.new(Graphics::VulkanWriteDescriptorSet, 2)
        @desc_write_3d_ubo = Graphics::VulkanWriteDescriptorSet.new(@desc_writes_3d_mem)
        @desc_write_3d_ubo[:sType] = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET
        @desc_write_3d_ubo[:pNext] = FFI::Pointer::NULL
        @desc_write_3d_ubo[:dstBinding] = 0
        @desc_write_3d_ubo[:dstArrayElement] = 0
        @desc_write_3d_ubo[:descriptorCount] = 1
        @desc_write_3d_ubo[:descriptorType] = VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER
        @desc_write_3d_ubo[:pImageInfo] = FFI::Pointer::NULL
        @desc_write_3d_ubo[:pBufferInfo] = @desc_buf_info
        @desc_write_3d_ubo[:pTexelBufferView] = FFI::Pointer::NULL

        @desc_write_3d_img = Graphics::VulkanWriteDescriptorSet.new(
          @desc_writes_3d_mem + Graphics::VulkanWriteDescriptorSet.size
        )
        @desc_write_3d_img[:sType] = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET
        @desc_write_3d_img[:pNext] = FFI::Pointer::NULL
        @desc_write_3d_img[:dstBinding] = 1
        @desc_write_3d_img[:dstArrayElement] = 0
        @desc_write_3d_img[:descriptorCount] = 1
        @desc_write_3d_img[:descriptorType] = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER
        @desc_write_3d_img[:pImageInfo] = @desc_img_info
        @desc_write_3d_img[:pBufferInfo] = FFI::Pointer::NULL
        @desc_write_3d_img[:pTexelBufferView] = FFI::Pointer::NULL
      end

      def create_command_pool
        info = Graphics::VulkanCommandPoolCreateInfo.new
        info[:sType] = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO
        info[:pNext] = FFI::Pointer::NULL
        info[:flags] = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT
        info[:queueFamilyIndex] = @context.graphics_queue_family

        out = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateCommandPool", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [info, out]
        result = fn.call(@device, info, FFI::Pointer::NULL, out)
        keep_alive.clear
        @context.check_result!("vkCreateCommandPool", result)
        out.read_uint64
      end

      def allocate_command_buffers
        info = Graphics::VulkanCommandBufferAllocateInfo.new
        info[:sType] = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO
        info[:pNext] = FFI::Pointer::NULL
        info[:commandPool] = @command_pool
        info[:level] = VK_COMMAND_BUFFER_LEVEL_PRIMARY
        info[:commandBufferCount] = @frames_in_flight

        out = FFI::MemoryPointer.new(:pointer, @frames_in_flight)
        fn = @context.device_fn("vkAllocateCommandBuffers", [:pointer, :pointer, :pointer], :int32)
        keep_alive = [info, out]
        result = fn.call(@device, info, out)
        keep_alive.clear
        @context.check_result!("vkAllocateCommandBuffers", result)
        Array.new(@frames_in_flight) { |idx| out.get_pointer(idx * FFI::Pointer.size) }
      end

      def create_semaphore(timeline:)
        type_info = nil
        info = Graphics::VulkanSemaphoreCreateInfo.new
        info[:sType] = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO
        info[:flags] = 0

        if timeline
          type_info = Graphics::VulkanSemaphoreTypeCreateInfo.new
          type_info[:sType] = VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO
          type_info[:pNext] = FFI::Pointer::NULL
          type_info[:semaphoreType] = VK_SEMAPHORE_TYPE_TIMELINE
          type_info[:initialValue] = 0
          info[:pNext] = type_info
        else
          info[:pNext] = FFI::Pointer::NULL
        end

        out = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateSemaphore", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [type_info, info, out]
        result = fn.call(@device, info, FFI::Pointer::NULL, out)
        keep_alive.clear
        @context.check_result!("vkCreateSemaphore", result)
        out.read_uint64
      end

      def create_host_buffer(size, usage)
        Graphics::GpuBuffer.new(
          @context,
          @allocator,
          size: size,
          usage: usage,
          memory_flags: Graphics::GpuBuffer::VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
            Graphics::GpuBuffer::VK_MEMORY_PROPERTY_HOST_COHERENT_BIT
        )
      end

      def create_descriptor_pool
        sizes_count = @depth_enabled ? 2 : 1
        sizes_mem = FFI::MemoryPointer.new(Graphics::VulkanDescriptorPoolSize, sizes_count)
        sampler_size = Graphics::VulkanDescriptorPoolSize.new(sizes_mem)
        sampler_size[:type] = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER
        sampler_size[:descriptorCount] = DESCRIPTOR_POOL_SAMPLER_COUNT
        sizes = [sampler_size]

        if @depth_enabled
          ubo_size = Graphics::VulkanDescriptorPoolSize.new(sizes_mem + Graphics::VulkanDescriptorPoolSize.size)
          ubo_size[:type] = VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER
          ubo_size[:descriptorCount] = DESCRIPTOR_POOL_UBO_COUNT
          sizes << ubo_size
        end

        info = Graphics::VulkanDescriptorPoolCreateInfo.new
        info[:sType] = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO
        info[:pNext] = FFI::Pointer::NULL
        info[:flags] = 0
        info[:maxSets] = DESCRIPTOR_POOL_MAX_SETS
        info[:poolSizeCount] = sizes_count
        info[:pPoolSizes] = sizes_mem

        out = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateDescriptorPool", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [sizes_mem, sizes, info, out]
        result = fn.call(@device, info, FFI::Pointer::NULL, out)
        keep_alive.clear
        @context.check_result!("vkCreateDescriptorPool", result)
        out.read_uint64
      end

      def create_descriptor_set_layout_2d
        binding = Graphics::VulkanDescriptorSetLayoutBinding.new
        binding[:binding] = 0
        binding[:descriptorType] = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER
        binding[:descriptorCount] = 1
        binding[:stageFlags] = VK_SHADER_STAGE_FRAGMENT_BIT
        binding[:pImmutableSamplers] = FFI::Pointer::NULL

        create_descriptor_set_layout(binding, 1)
      end

      def create_descriptor_set_layout_3d
        bindings_mem = FFI::MemoryPointer.new(Graphics::VulkanDescriptorSetLayoutBinding, 2)
        ubo = Graphics::VulkanDescriptorSetLayoutBinding.new(bindings_mem)
        ubo[:binding] = 0
        ubo[:descriptorType] = VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER
        ubo[:descriptorCount] = 1
        ubo[:stageFlags] = VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT
        ubo[:pImmutableSamplers] = FFI::Pointer::NULL

        tex = Graphics::VulkanDescriptorSetLayoutBinding.new(bindings_mem + Graphics::VulkanDescriptorSetLayoutBinding.size)
        tex[:binding] = 1
        tex[:descriptorType] = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER
        tex[:descriptorCount] = 1
        tex[:stageFlags] = VK_SHADER_STAGE_FRAGMENT_BIT
        tex[:pImmutableSamplers] = FFI::Pointer::NULL

        create_descriptor_set_layout(bindings_mem, 2)
      end

      def create_descriptor_set_layout(bindings_ptr, count)
        info = Graphics::VulkanDescriptorSetLayoutCreateInfo.new
        info[:sType] = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO
        info[:pNext] = FFI::Pointer::NULL
        info[:flags] = 0
        info[:bindingCount] = count
        info[:pBindings] = bindings_ptr

        out = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateDescriptorSetLayout", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [bindings_ptr, info, out]
        result = fn.call(@device, info, FFI::Pointer::NULL, out)
        keep_alive.clear
        @context.check_result!("vkCreateDescriptorSetLayout", result)
        out.read_uint64
      end

      def create_pipeline_layout(set_layout, push_constant_size)
        set_layouts_buf = FFI::MemoryPointer.new(:uint64, 1)
        set_layouts_buf.write_uint64(set_layout)

        push_range = Graphics::VulkanPushConstantRange.new
        push_range[:stageFlags] = VK_SHADER_STAGE_VERTEX_BIT
        push_range[:offset] = 0
        push_range[:size] = push_constant_size

        info = Graphics::VulkanPipelineLayoutCreateInfo.new
        info[:sType] = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO
        info[:pNext] = FFI::Pointer::NULL
        info[:flags] = 0
        info[:setLayoutCount] = 1
        info[:pSetLayouts] = set_layouts_buf
        info[:pushConstantRangeCount] = 1
        info[:pPushConstantRanges] = push_range

        out = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreatePipelineLayout", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [set_layouts_buf, push_range, info, out]
        result = fn.call(@device, info, FFI::Pointer::NULL, out)
        keep_alive.clear
        @context.check_result!("vkCreatePipelineLayout", result)
        out.read_uint64
      end

      def allocate_descriptor_set(slot, layout)
        @desc_set_layout_buf.write_uint64(layout)
        created_new_pool = false

        loop do
          pool = slot.descriptor_pools.fetch(slot.active_pool_index)
          @desc_alloc_info[:descriptorPool] = pool
          result = @vk_allocate_descriptor_sets.call(@device, @desc_alloc_info, @desc_set_out_buf)
          return @desc_set_out_buf.read_uint64 if result == Graphics::VulkanContext::VK_SUCCESS

          pool_exhausted = (result == VK_ERROR_OUT_OF_POOL_MEMORY || result == VK_ERROR_FRAGMENTED_POOL)
          @context.check_result!("vkAllocateDescriptorSets", result) unless pool_exhausted && !created_new_pool

          next_index = slot.active_pool_index + 1
          if next_index >= slot.descriptor_pools.length
            slot.descriptor_pools << create_descriptor_pool
            created_new_pool = true
          end
          slot.active_pool_index = next_index
        end
      end

      def update_descriptor_set_2d(desc_set, image_view, sampler)
        @desc_img_info[:sampler] = sampler
        @desc_img_info[:imageView] = image_view
        @desc_write_2d[:dstSet] = desc_set
        @vk_update_descriptor_sets.call(@device, 1, @desc_write_2d, 0, FFI::Pointer::NULL)
        @frame_descriptor_updates += 1
      end

      def update_descriptor_set_3d(desc_set, ubo_buffer, image_view, sampler)
        @desc_buf_info[:buffer] = ubo_buffer.handle
        @desc_img_info[:sampler] = sampler
        @desc_img_info[:imageView] = image_view
        @desc_write_3d_ubo[:dstSet] = desc_set
        @desc_write_3d_img[:dstSet] = desc_set
        @vk_update_descriptor_sets.call(@device, 2, @desc_writes_3d_mem, 0, FFI::Pointer::NULL)
        @frame_descriptor_updates += 2
      end

      def create_swapchain_depth_render_pass(color_format, depth_format)
        attachments_mem = FFI::MemoryPointer.new(Graphics::VulkanAttachmentDescription, 2)
        color = Graphics::VulkanAttachmentDescription.new(attachments_mem)
        color[:flags] = 0
        color[:format] = color_format
        color[:samples] = VK_SAMPLE_COUNT_1_BIT
        color[:loadOp] = VK_ATTACHMENT_LOAD_OP_CLEAR
        color[:storeOp] = VK_ATTACHMENT_STORE_OP_STORE
        color[:stencilLoadOp] = VK_ATTACHMENT_LOAD_OP_DONT_CARE
        color[:stencilStoreOp] = VK_ATTACHMENT_STORE_OP_DONT_CARE
        color[:initialLayout] = VK_IMAGE_LAYOUT_UNDEFINED
        color[:finalLayout] = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR

        depth = Graphics::VulkanAttachmentDescription.new(attachments_mem + Graphics::VulkanAttachmentDescription.size)
        depth[:flags] = 0
        depth[:format] = depth_format
        depth[:samples] = VK_SAMPLE_COUNT_1_BIT
        depth[:loadOp] = VK_ATTACHMENT_LOAD_OP_CLEAR
        depth[:storeOp] = VK_ATTACHMENT_STORE_OP_DONT_CARE
        depth[:stencilLoadOp] = VK_ATTACHMENT_LOAD_OP_DONT_CARE
        depth[:stencilStoreOp] = VK_ATTACHMENT_STORE_OP_DONT_CARE
        depth[:initialLayout] = VK_IMAGE_LAYOUT_UNDEFINED
        depth[:finalLayout] = VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL

        color_ref = Graphics::VulkanAttachmentReference.new
        color_ref[:attachment] = 0
        color_ref[:layout] = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL

        depth_ref = Graphics::VulkanAttachmentReference.new
        depth_ref[:attachment] = 1
        depth_ref[:layout] = VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL

        subpass = Graphics::VulkanSubpassDescription.new
        subpass[:flags] = 0
        subpass[:pipelineBindPoint] = VK_PIPELINE_BIND_POINT_GRAPHICS
        subpass[:inputAttachmentCount] = 0
        subpass[:pInputAttachments] = FFI::Pointer::NULL
        subpass[:colorAttachmentCount] = 1
        subpass[:pColorAttachments] = color_ref
        subpass[:pResolveAttachments] = FFI::Pointer::NULL
        subpass[:pDepthStencilAttachment] = depth_ref
        subpass[:preserveAttachmentCount] = 0
        subpass[:pPreserveAttachments] = FFI::Pointer::NULL

        dependency = Graphics::VulkanSubpassDependency.new
        dependency[:srcSubpass] = VK_SUBPASS_EXTERNAL
        dependency[:dstSubpass] = 0
        dependency[:srcStageMask] = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT |
          VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT |
          VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT
        dependency[:dstStageMask] = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT |
          VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT |
          VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT
        dependency[:srcAccessMask] = VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT
        dependency[:dstAccessMask] = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT |
          VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT
        dependency[:dependencyFlags] = 0

        info = Graphics::VulkanRenderPassCreateInfo.new
        info[:sType] = VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO
        info[:pNext] = FFI::Pointer::NULL
        info[:flags] = 0
        info[:attachmentCount] = 2
        info[:pAttachments] = attachments_mem
        info[:subpassCount] = 1
        info[:pSubpasses] = subpass
        info[:dependencyCount] = 1
        info[:pDependencies] = dependency

        out = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateRenderPass", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [attachments_mem, color, depth, color_ref, depth_ref, subpass, dependency, info, out]
        result = fn.call(@device, info, FFI::Pointer::NULL, out)
        keep_alive.clear
        @context.check_result!("vkCreateRenderPass", result)
        out.read_uint64
      end

      def create_depth_image(width, height, format)
        info = Graphics::VulkanImageCreateInfo.new
        info[:sType] = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO
        info[:pNext] = FFI::Pointer::NULL
        info[:flags] = 0
        info[:imageType] = VK_IMAGE_TYPE_2D
        info[:format] = format
        info[:extent][:width] = width
        info[:extent][:height] = height
        info[:extent][:depth] = 1
        info[:mipLevels] = 1
        info[:arrayLayers] = 1
        info[:samples] = VK_SAMPLE_COUNT_1_BIT
        info[:tiling] = VK_IMAGE_TILING_OPTIMAL
        info[:usage] = VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT
        info[:sharingMode] = VK_SHARING_MODE_EXCLUSIVE
        info[:queueFamilyIndexCount] = 0
        info[:pQueueFamilyIndices] = FFI::Pointer::NULL
        info[:initialLayout] = VK_IMAGE_LAYOUT_UNDEFINED

        out = FFI::MemoryPointer.new(:uint64)
        create_fn = @context.device_fn("vkCreateImage", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [info, out]
        result = create_fn.call(@device, info, FFI::Pointer::NULL, out)
        keep_alive.clear
        @context.check_result!("vkCreateImage", result)
        image = out.read_uint64

        allocation = nil
        begin
          reqs = Graphics::VulkanMemoryRequirements.new
          reqs_fn = @context.device_fn("vkGetImageMemoryRequirements", [:pointer, :uint64, :pointer], :void)
          keep_alive = [reqs]
          reqs_fn.call(@device, image, reqs)
          keep_alive.clear

          allocation = @allocator.allocate(
            size: reqs[:size],
            alignment: reqs[:alignment],
            memory_type_bits: reqs[:memoryTypeBits],
            required_flags: Graphics::GpuAllocator::VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT,
            resource_kind: :optimal
          )
          bind_fn = @context.device_fn("vkBindImageMemory", [:pointer, :uint64, :uint64, :uint64], :int32)
          @context.check_result!("vkBindImageMemory", bind_fn.call(@device, image, allocation.memory, allocation.offset))
        rescue StandardError
          destroy_handle("vkDestroyImage", image)
          @allocator.free(allocation) if allocation
          raise
        end

        [image, allocation]
      end

      def create_depth_image_view(image, format)
        info = Graphics::VulkanImageViewCreateInfo.new
        info[:sType] = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO
        info[:pNext] = FFI::Pointer::NULL
        info[:flags] = 0
        info[:image] = image
        info[:viewType] = VK_IMAGE_VIEW_TYPE_2D
        info[:format] = format
        info[:components][:r] = VK_COMPONENT_SWIZZLE_IDENTITY
        info[:components][:g] = VK_COMPONENT_SWIZZLE_IDENTITY
        info[:components][:b] = VK_COMPONENT_SWIZZLE_IDENTITY
        info[:components][:a] = VK_COMPONENT_SWIZZLE_IDENTITY
        info[:subresourceRange][:aspectMask] = VK_IMAGE_ASPECT_DEPTH_BIT
        info[:subresourceRange][:baseMipLevel] = 0
        info[:subresourceRange][:levelCount] = 1
        info[:subresourceRange][:baseArrayLayer] = 0
        info[:subresourceRange][:layerCount] = 1

        out = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateImageView", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [info, out]
        result = fn.call(@device, info, FFI::Pointer::NULL, out)
        keep_alive.clear
        @context.check_result!("vkCreateImageView", result)
        out.read_uint64
      end

      def create_framebuffer(render_pass, views, width, height)
        attachments_buf = FFI::MemoryPointer.new(:uint64, views.length)
        attachments_buf.write_array_of_uint64(views)

        info = Graphics::VulkanFramebufferCreateInfo.new
        info[:sType] = VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO
        info[:pNext] = FFI::Pointer::NULL
        info[:flags] = 0
        info[:renderPass] = render_pass
        info[:attachmentCount] = views.length
        info[:pAttachments] = attachments_buf
        info[:width] = width
        info[:height] = height
        info[:layers] = 1

        out = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateFramebuffer", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [attachments_buf, info, out]
        result = fn.call(@device, info, FFI::Pointer::NULL, out)
        keep_alive.clear
        @context.check_result!("vkCreateFramebuffer", result)
        out.read_uint64
      end

      def create_shader_module(spirv_bytes)
        code_buf = FFI::MemoryPointer.new(:uint32, spirv_bytes.bytesize / 4)
        code_buf.put_bytes(0, spirv_bytes)

        info = Graphics::VulkanShaderModuleCreateInfo.new
        info[:sType] = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO
        info[:pNext] = FFI::Pointer::NULL
        info[:flags] = 0
        info[:codeSize] = spirv_bytes.bytesize
        info[:pCode] = code_buf

        out = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateShaderModule", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [code_buf, info, out]
        result = fn.call(@device, info, FFI::Pointer::NULL, out)
        keep_alive.clear
        @context.check_result!("vkCreateShaderModule", result)
        out.read_uint64
      end

      def create_graphics_pipeline(pass_kind:, render_pass:, has_depth:, depth_test:, depth_write:, blend_mode:)
        vert_spirv = pass_kind == :mesh3d ? @mesh3d_vert_spirv : @sprite2d_vert_spirv
        frag_spirv = pass_kind == :mesh3d ? @mesh3d_frag_spirv : @sprite2d_frag_spirv
        layout = pass_kind == :mesh3d ? @pipeline_layout_3d : @pipeline_layout_2d

        vert_module = 0
        frag_module = 0
        begin
          vert_module = create_shader_module(vert_spirv)
          frag_module = create_shader_module(frag_spirv)

          entry_name = FFI::MemoryPointer.from_string("main")
          stages_mem = FFI::MemoryPointer.new(Graphics::VulkanPipelineShaderStageCreateInfo, 2)
          vert_stage = Graphics::VulkanPipelineShaderStageCreateInfo.new(stages_mem)
          vert_stage[:sType] = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO
          vert_stage[:pNext] = FFI::Pointer::NULL
          vert_stage[:flags] = 0
          vert_stage[:stage] = VK_SHADER_STAGE_VERTEX_BIT
          vert_stage[:module] = vert_module
          vert_stage[:pName] = entry_name
          vert_stage[:pSpecializationInfo] = FFI::Pointer::NULL

          frag_stage = Graphics::VulkanPipelineShaderStageCreateInfo.new(
            stages_mem + Graphics::VulkanPipelineShaderStageCreateInfo.size
          )
          frag_stage[:sType] = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO
          frag_stage[:pNext] = FFI::Pointer::NULL
          frag_stage[:flags] = 0
          frag_stage[:stage] = VK_SHADER_STAGE_FRAGMENT_BIT
          frag_stage[:module] = frag_module
          frag_stage[:pName] = entry_name
          frag_stage[:pSpecializationInfo] = FFI::Pointer::NULL

          binding_desc = Graphics::VulkanVertexInputBindingDescription.new
          binding_desc[:binding] = 0
          binding_desc[:stride] = pass_kind == :mesh3d ? MeshData::VERTEX_BYTE_SIZE : RenderQueue::VERTEX_2D_BYTE_SIZE
          binding_desc[:inputRate] = VK_VERTEX_INPUT_RATE_VERTEX

          attrs_mem = FFI::MemoryPointer.new(Graphics::VulkanVertexInputAttributeDescription, 3)
          attr_specs = if pass_kind == :mesh3d
                         [
                           [0, VK_FORMAT_R32G32B32_SFLOAT, 0],
                           [1, VK_FORMAT_R32G32B32_SFLOAT, 12],
                           [2, VK_FORMAT_R32G32_SFLOAT, 24]
                         ]
                       else
                         [
                           [0, VK_FORMAT_R32G32_SFLOAT, 0],
                           [1, VK_FORMAT_R32G32_SFLOAT, 8],
                           [2, VK_FORMAT_R32G32B32A32_SFLOAT, 16]
                         ]
                       end
          attrs = attr_specs.each_with_index.map do |(location, format, offset), idx|
            attr = Graphics::VulkanVertexInputAttributeDescription.new(
              attrs_mem + idx * Graphics::VulkanVertexInputAttributeDescription.size
            )
            attr[:location] = location
            attr[:binding] = 0
            attr[:format] = format
            attr[:offset] = offset
            attr
          end

          vertex_input = Graphics::VulkanPipelineVertexInputStateCreateInfo.new
          vertex_input[:sType] = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO
          vertex_input[:pNext] = FFI::Pointer::NULL
          vertex_input[:flags] = 0
          vertex_input[:vertexBindingDescriptionCount] = 1
          vertex_input[:pVertexBindingDescriptions] = binding_desc
          vertex_input[:vertexAttributeDescriptionCount] = 3
          vertex_input[:pVertexAttributeDescriptions] = attrs_mem

          input_assembly = Graphics::VulkanPipelineInputAssemblyStateCreateInfo.new
          input_assembly[:sType] = VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO
          input_assembly[:pNext] = FFI::Pointer::NULL
          input_assembly[:flags] = 0
          input_assembly[:topology] = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST
          input_assembly[:primitiveRestartEnable] = 0

          viewport_state = Graphics::VulkanPipelineViewportStateCreateInfo.new
          viewport_state[:sType] = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO
          viewport_state[:pNext] = FFI::Pointer::NULL
          viewport_state[:flags] = 0
          viewport_state[:viewportCount] = 1
          viewport_state[:pViewports] = FFI::Pointer::NULL
          viewport_state[:scissorCount] = 1
          viewport_state[:pScissors] = FFI::Pointer::NULL

          rasterizer = Graphics::VulkanPipelineRasterizationStateCreateInfo.new
          rasterizer[:sType] = VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO
          rasterizer[:pNext] = FFI::Pointer::NULL
          rasterizer[:flags] = 0
          rasterizer[:depthClampEnable] = 0
          rasterizer[:rasterizerDiscardEnable] = 0
          rasterizer[:polygonMode] = VK_POLYGON_MODE_FILL
          # perspective_vulkan flips clip Y (m[5] < 0) while keeping Vulkan's +height viewport,
          # so right-handed CCW meshes stay VK_FRONT_FACE_COUNTER_CLOCKWISE in framebuffer coordinates.
          rasterizer[:cullMode] = pass_kind == :mesh3d ? VK_CULL_MODE_BACK_BIT : VK_CULL_MODE_NONE
          rasterizer[:frontFace] = pass_kind == :mesh3d ? VK_FRONT_FACE_COUNTER_CLOCKWISE : VK_FRONT_FACE_CLOCKWISE
          rasterizer[:depthBiasEnable] = 0
          rasterizer[:lineWidth] = 1.0

          multisample = Graphics::VulkanPipelineMultisampleStateCreateInfo.new
          multisample[:sType] = VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO
          multisample[:pNext] = FFI::Pointer::NULL
          multisample[:flags] = 0
          multisample[:rasterizationSamples] = VK_SAMPLE_COUNT_1_BIT
          multisample[:sampleShadingEnable] = 0
          multisample[:minSampleShading] = 1.0
          multisample[:pSampleMask] = FFI::Pointer::NULL
          multisample[:alphaToCoverageEnable] = 0
          multisample[:alphaToOneEnable] = 0

          depth_stencil = nil
          if has_depth
            depth_stencil = Graphics::VulkanPipelineDepthStencilStateCreateInfo.new
            depth_stencil[:sType] = VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO
            depth_stencil[:pNext] = FFI::Pointer::NULL
            depth_stencil[:flags] = 0
            depth_stencil[:depthTestEnable] = depth_test ? 1 : 0
            depth_stencil[:depthWriteEnable] = depth_write ? 1 : 0
            depth_stencil[:depthCompareOp] = VK_COMPARE_OP_LESS_OR_EQUAL
            depth_stencil[:depthBoundsTestEnable] = 0
            depth_stencil[:stencilTestEnable] = 0
            depth_stencil[:minDepthBounds] = 0.0
            depth_stencil[:maxDepthBounds] = 1.0
          end

          blend = self.class.blend_state_for(blend_mode)
          blend_attachment = Graphics::VulkanPipelineColorBlendAttachmentState.new
          blend_attachment[:blendEnable] = blend[:blend_enable]
          blend_attachment[:srcColorBlendFactor] = blend[:src_color]
          blend_attachment[:dstColorBlendFactor] = blend[:dst_color]
          blend_attachment[:colorBlendOp] = blend[:color_op]
          blend_attachment[:srcAlphaBlendFactor] = blend[:src_alpha]
          blend_attachment[:dstAlphaBlendFactor] = blend[:dst_alpha]
          blend_attachment[:alphaBlendOp] = blend[:alpha_op]
          blend_attachment[:colorWriteMask] = VK_COLOR_COMPONENT_RGBA

          color_blend = Graphics::VulkanPipelineColorBlendStateCreateInfo.new
          color_blend[:sType] = VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO
          color_blend[:pNext] = FFI::Pointer::NULL
          color_blend[:flags] = 0
          color_blend[:logicOpEnable] = 0
          color_blend[:attachmentCount] = 1
          color_blend[:pAttachments] = blend_attachment

          dynamic_states_buf = FFI::MemoryPointer.new(:uint32, 2)
          dynamic_states_buf.write_array_of_uint32([VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR])
          dynamic_state = Graphics::VulkanPipelineDynamicStateCreateInfo.new
          dynamic_state[:sType] = VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO
          dynamic_state[:pNext] = FFI::Pointer::NULL
          dynamic_state[:flags] = 0
          dynamic_state[:dynamicStateCount] = 2
          dynamic_state[:pDynamicStates] = dynamic_states_buf

          pipeline_info = Graphics::VulkanGraphicsPipelineCreateInfo.new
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
          pipeline_info[:pDepthStencilState] = depth_stencil || FFI::Pointer::NULL
          pipeline_info[:pColorBlendState] = color_blend
          pipeline_info[:pDynamicState] = dynamic_state
          pipeline_info[:layout] = layout
          pipeline_info[:renderPass] = render_pass
          pipeline_info[:subpass] = 0
          pipeline_info[:basePipelineHandle] = 0
          pipeline_info[:basePipelineIndex] = -1

          out = FFI::MemoryPointer.new(:uint64)
          fn = @context.device_fn(
            "vkCreateGraphicsPipelines",
            [:pointer, :uint64, :uint32, :pointer, :pointer, :pointer],
            :int32
          )
          keep_alive = [
            entry_name, stages_mem, vert_stage, frag_stage, binding_desc, attrs_mem, attrs,
            vertex_input, input_assembly, viewport_state, rasterizer, multisample, depth_stencil,
            blend_attachment, color_blend, dynamic_states_buf, dynamic_state, pipeline_info, out
          ]
          result = fn.call(@device, 0, 1, pipeline_info, FFI::Pointer::NULL, out)
          keep_alive.clear
          @context.check_result!("vkCreateGraphicsPipelines", result)
          out.read_uint64
        ensure
          destroy_handle("vkDestroyShaderModule", frag_module) if frag_module != 0
          destroy_handle("vkDestroyShaderModule", vert_module) if vert_module != 0
        end
      end
    end
  end
end
