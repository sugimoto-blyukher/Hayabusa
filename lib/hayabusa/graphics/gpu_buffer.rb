# frozen_string_literal: true

require "ffi"
require_relative "../../../bindings/vulkan/generated_structs"
require_relative "vulkan_context"
require_relative "gpu_allocator"

module Hayabusa
  module Graphics
    # Owns a VkBuffer paired with a GpuAllocator suballocation. Supports direct
    # host writes for host-visible memory and one-shot staging uploads for
    # device-local buffers.
    class GpuBuffer
      VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO = 12
      VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO = 40
      VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO = 42
      VK_STRUCTURE_TYPE_SUBMIT_INFO = 4
      VK_STRUCTURE_TYPE_FENCE_CREATE_INFO = 8

      VK_SHARING_MODE_EXCLUSIVE = 0
      VK_COMMAND_BUFFER_LEVEL_PRIMARY = 0
      VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT = 0x1

      VK_BUFFER_USAGE_TRANSFER_SRC_BIT = 0x1
      VK_BUFFER_USAGE_TRANSFER_DST_BIT = 0x2
      VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT = 0x10
      VK_BUFFER_USAGE_INDEX_BUFFER_BIT = 0x40
      VK_BUFFER_USAGE_VERTEX_BUFFER_BIT = 0x80

      VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT = GpuAllocator::VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT
      VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT = GpuAllocator::VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT
      VK_MEMORY_PROPERTY_HOST_COHERENT_BIT = GpuAllocator::VK_MEMORY_PROPERTY_HOST_COHERENT_BIT

      attr_reader :handle, :size, :allocation, :usage

      # Allocates, records, submits, and waits on a one-shot primary command
      # buffer for load-time staging transfers (never call per frame).
      def self.submit_one_time(context, command_pool, on_in_flight_failure: nil)
        device = context.device
        alloc_info = VulkanCommandBufferAllocateInfo.new
        alloc_info[:sType] = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO
        alloc_info[:pNext] = FFI::Pointer::NULL
        alloc_info[:commandPool] = command_pool
        alloc_info[:level] = VK_COMMAND_BUFFER_LEVEL_PRIMARY
        alloc_info[:commandBufferCount] = 1

        cmd_buf = FFI::MemoryPointer.new(:pointer, 1)
        alloc_fn = context.device_fn("vkAllocateCommandBuffers", [:pointer, :pointer, :pointer], :int32)
        keep_alive = [alloc_info, cmd_buf]
        result = alloc_fn.call(device, alloc_info, cmd_buf)
        keep_alive.clear
        context.check_result!("vkAllocateCommandBuffers", result)
        cmd = cmd_buf.read_pointer

        fence = 0
        fence_buf = FFI::MemoryPointer.new(:uint64, 1)
        submitted = false
        waited = false
        begin
          fence_info = fence_create_info_buf
          fence_out = FFI::MemoryPointer.new(:uint64, 1)
          create_fence = context.device_fn("vkCreateFence", [:pointer, :pointer, :pointer, :pointer], :int32)
          keep_alive = [fence_info, fence_out]
          result = create_fence.call(device, fence_info, FFI::Pointer::NULL, fence_out)
          keep_alive.clear
          context.check_result!("vkCreateFence", result)
          fence = fence_out.read_uint64
          fence_buf.write_uint64(fence)

          begin_info = VulkanCommandBufferBeginInfo.new
          begin_info[:sType] = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
          begin_info[:pNext] = FFI::Pointer::NULL
          begin_info[:flags] = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT
          begin_info[:pInheritanceInfo] = FFI::Pointer::NULL

          begin_fn = context.device_fn("vkBeginCommandBuffer", [:pointer, :pointer], :int32)
          keep_alive = [begin_info]
          result = begin_fn.call(cmd, begin_info)
          keep_alive.clear
          context.check_result!("vkBeginCommandBuffer", result)

          yield cmd

          end_fn = context.device_fn("vkEndCommandBuffer", [:pointer], :int32)
          context.check_result!("vkEndCommandBuffer", end_fn.call(cmd))

          submit_info = VulkanSubmitInfo.new
          submit_info[:sType] = VK_STRUCTURE_TYPE_SUBMIT_INFO
          submit_info[:pNext] = FFI::Pointer::NULL
          submit_info[:waitSemaphoreCount] = 0
          submit_info[:pWaitSemaphores] = FFI::Pointer::NULL
          submit_info[:pWaitDstStageMask] = FFI::Pointer::NULL
          submit_info[:commandBufferCount] = 1
          submit_info[:pCommandBuffers] = cmd_buf
          submit_info[:signalSemaphoreCount] = 0
          submit_info[:pSignalSemaphores] = FFI::Pointer::NULL

          submit_fn = context.device_fn("vkQueueSubmit", [:pointer, :uint32, :pointer, :uint64], :int32)
          keep_alive = [cmd_buf, submit_info]
          result = submit_fn.call(context.graphics_queue, 1, submit_info, fence)
          keep_alive.clear
          context.check_result!("vkQueueSubmit", result)
          submitted = true

          wait_fn = context.device_fn("vkWaitForFences", [:pointer, :uint32, :pointer, :uint32, :uint64], :int32)
          keep_alive = [fence_buf]
          result = wait_fn.call(device, 1, fence_buf, 1, VulkanContext::UINT64_MAX)
          keep_alive.clear
          context.check_result!("vkWaitForFences", result)
          waited = true
        ensure
          # Only release the fence and command buffer once the GPU is no longer executing them.
          if submitted && !waited
            on_in_flight_failure&.call
          else
            if fence != 0 && !context.closed?
              context.device_fn("vkDestroyFence", [:pointer, :uint64, :pointer], :void)
                .call(device, fence, FFI::Pointer::NULL)
            end
            if !context.closed?
              context.device_fn("vkFreeCommandBuffers", [:pointer, :uint64, :uint32, :pointer], :void)
                .call(device, command_pool, 1, cmd_buf)
            end
          end
        end
      end

      # VkFenceCreateInfo is not part of generated_structs.rb; build its 24-byte ABI layout directly.
      def self.fence_create_info_buf
        buf = FFI::MemoryPointer.new(:char, 24)
        buf.put_uint32(0, VK_STRUCTURE_TYPE_FENCE_CREATE_INFO)
        buf.put_pointer(8, FFI::Pointer::NULL)
        buf.put_uint32(16, 0)
        buf
      end
      private_class_method :fence_create_info_buf

      def initialize(context, allocator, size:, usage:, memory_flags:, preferred_flags: 0)
        raise ArgumentError, "size must be a positive Integer" unless size.is_a?(Integer) && size > 0

        @context = context
        @device = context.device
        @allocator = allocator
        @size = size
        @usage = usage
        @handle = 0
        @allocation = nil
        @closed = false

        begin
          @handle = create_buffer(size, usage)
          requirements = query_memory_requirements(@handle)
          @allocation = @allocator.allocate(
            size: requirements[:size],
            alignment: requirements[:alignment],
            memory_type_bits: requirements[:memoryTypeBits],
            required_flags: memory_flags,
            preferred_flags: preferred_flags,
            resource_kind: :linear
          )
          bind_buffer_memory(@handle, @allocation.memory, @allocation.offset)
        rescue StandardError
          close
          raise
        end
      end

      def closed?
        @closed
      end

      def host_visible?
        !@closed && @allocation&.host_visible? || false
      end

      def mapped_ptr
        @closed ? nil : @allocation&.mapped_ptr
      end

      def write(bytes, offset: 0)
        raise VulkanError, "GpuBuffer is closed" if @closed
        raise VulkanError, "GpuBuffer memory is not host-visible" unless host_visible?
        raise ArgumentError, "bytes must be a String" unless bytes.is_a?(String)
        raise ArgumentError, "offset must be a non-negative Integer" unless offset.is_a?(Integer) && offset >= 0

        length = bytes.bytesize
        if offset + length > @size
          raise ArgumentError, "write exceeds buffer bounds (offset=#{offset}, length=#{length}, size=#{@size})"
        end
        return if length.zero?

        ptr = mapped_ptr
        raise VulkanError, "GpuBuffer memory is not mapped" if ptr.nil?

        ptr.put_bytes(offset, bytes)
        @allocator.flush(@allocation, offset: offset, size: length)
      end

      def upload_via_staging(command_pool, bytes)
        raise VulkanError, "GpuBuffer is closed" if @closed
        raise ArgumentError, "bytes must be a String" unless bytes.is_a?(String)
        if (@usage & VK_BUFFER_USAGE_TRANSFER_DST_BIT).zero?
          raise ArgumentError, "GpuBuffer requires VK_BUFFER_USAGE_TRANSFER_DST_BIT for staging upload"
        end

        length = bytes.bytesize
        return if length.zero?
        if length > @size
          raise ArgumentError, "upload exceeds buffer size (length=#{length}, size=#{@size})"
        end

        staging = nil
        in_flight_failure = false
        begin
          staging = self.class.new(
            @context,
            @allocator,
            size: length,
            usage: VK_BUFFER_USAGE_TRANSFER_SRC_BIT,
            memory_flags: VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT
          )
          staging.write(bytes)

          copy_region = VulkanBufferCopy.new
          copy_region[:srcOffset] = 0
          copy_region[:dstOffset] = 0
          copy_region[:size] = length

          copy_fn = @context.device_fn(
            "vkCmdCopyBuffer",
            [:pointer, :uint64, :uint64, :uint32, :pointer],
            :void
          )
          self.class.submit_one_time(
            @context,
            command_pool,
            on_in_flight_failure: -> { in_flight_failure = true }
          ) do |cmd|
            keep_alive = [copy_region]
            copy_fn.call(cmd, staging.handle, @handle, 1, copy_region)
            keep_alive.clear
          end
        ensure
          # Avoid destroying staging memory if vkQueueSubmit succeeded but wait failed (e.g. DEVICE_LOST).
          staging&.close unless in_flight_failure
        end
      end

      def close
        return if @closed

        first_error = nil
        begin
          if @handle != 0 && device_alive?
            begin
              @context.device_fn("vkDestroyBuffer", [:pointer, :uint64, :pointer], :void)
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
        ensure
          @closed = true
        end

        raise first_error if first_error && $!.nil?
      end

      private

      def device_alive?
        !@context.closed? && @device && !@device.null?
      end

      def create_buffer(size, usage)
        create_info = VulkanBufferCreateInfo.new
        create_info[:sType] = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO
        create_info[:pNext] = FFI::Pointer::NULL
        create_info[:flags] = 0
        create_info[:size] = size
        create_info[:usage] = usage
        create_info[:sharingMode] = VK_SHARING_MODE_EXCLUSIVE
        create_info[:queueFamilyIndexCount] = 0
        create_info[:pQueueFamilyIndices] = FFI::Pointer::NULL

        output = FFI::MemoryPointer.new(:uint64)
        fn = @context.device_fn("vkCreateBuffer", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [create_info, output]
        result = fn.call(@device, create_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        @context.check_result!("vkCreateBuffer", result)

        handle = output.read_uint64
        raise VulkanError, "vkCreateBuffer returned VK_NULL_HANDLE" if handle.zero?

        handle
      end

      def query_memory_requirements(buffer)
        reqs = VulkanMemoryRequirements.new
        fn = @context.device_fn("vkGetBufferMemoryRequirements", [:pointer, :uint64, :pointer], :void)
        keep_alive = [reqs]
        fn.call(@device, buffer, reqs)
        keep_alive.clear
        reqs
      end

      def bind_buffer_memory(buffer, memory, offset)
        fn = @context.device_fn("vkBindBufferMemory", [:pointer, :uint64, :uint64, :uint64], :int32)
        @context.check_result!("vkBindBufferMemory", fn.call(@device, buffer, memory, offset))
      end
    end
  end
end
