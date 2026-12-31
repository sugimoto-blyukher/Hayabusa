# frozen_string_literal: true

require "ffi"
require_relative "../../../bindings/vulkan/generated_structs"
require_relative "vulkan_context"

module Hayabusa
  module Graphics
    # Suballocates Vulkan device memory from fixed-size blocks grouped by memory
    # type, respecting buffer/image alignment and nonCoherentAtomSize rules.
    class GpuAllocator
      VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO = 5
      VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE = 6
      VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT = 0x1
      VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT = 0x2
      VK_MEMORY_PROPERTY_HOST_COHERENT_BIT = 0x4
      VK_WHOLE_SIZE = VulkanContext::UINT64_MAX

      DEFAULT_BLOCK_SIZE = 4 * 1024 * 1024
      DEFAULT_NON_COHERENT_ATOM_SIZE = 256
      RESOURCE_KINDS = %i[linear optimal].freeze
      # Verified on x86-64 against Vulkan headers:
      # offsetof(VkPhysicalDeviceProperties, limits) + offsetof(VkPhysicalDeviceLimits, nonCoherentAtomSize) == 792
      NON_COHERENT_ATOM_SIZE_OFFSET = 792

      class Block
        attr_reader :memory, :size, :memory_type_index, :property_flags, :resource_kind, :free_ranges, :dedicated
        attr_accessor :mapped_ptr, :allocation_count

        def initialize(memory:, size:, memory_type_index:, property_flags:, resource_kind:, mapped_ptr:, dedicated: false)
          @memory = memory
          @size = size
          @memory_type_index = memory_type_index
          @property_flags = property_flags
          @resource_kind = resource_kind
          @mapped_ptr = mapped_ptr
          @dedicated = !!dedicated
          @free_ranges = [[0, size]]
          @allocation_count = 0
        end

        def dedicated?
          @dedicated
        end

        def host_visible?
          (@property_flags & VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT) != 0
        end

        def host_coherent?
          (@property_flags & VK_MEMORY_PROPERTY_HOST_COHERENT_BIT) != 0
        end
      end

      class Allocation
        attr_reader :block, :offset, :size, :reserved_size

        def initialize(block:, offset:, size:, reserved_size:)
          @block = block
          @offset = offset
          @size = size
          @reserved_size = reserved_size
          @mapped_ptr = nil
          @freed = false
        end

        def memory
          @block.memory
        end

        def memory_type_index
          @block.memory_type_index
        end

        def host_visible?
          @block.host_visible?
        end

        def host_coherent?
          @block.host_coherent?
        end

        def mapped_ptr
          return nil if @freed || @block.mapped_ptr.nil?

          @mapped_ptr ||= @block.mapped_ptr + @offset
        end

        def freed?
          @freed
        end

        def mark_freed!
          @freed = true
          @mapped_ptr = nil
        end
      end

      attr_reader :block_size, :non_coherent_atom_size

      def initialize(context, block_size: DEFAULT_BLOCK_SIZE, memory_properties: nil, non_coherent_atom_size: nil)
        unless block_size.is_a?(Integer) && block_size > 0
          raise ArgumentError, "block_size must be a positive Integer"
        end

        @context = context
        @device = context.device
        @block_size = block_size
        @blocks = []
        @used_bytes = 0
        @allocation_count = 0
        @closed = false

        props = memory_properties || query_memory_properties
        @memory_type_count = props[:memoryTypeCount]
        @memory_types = Array.new(@memory_type_count) do |idx|
          props[:memoryTypes][idx][:propertyFlags]
        end

        @non_coherent_atom_size = resolve_non_coherent_atom_size(non_coherent_atom_size, memory_properties)
      end

      def closed?
        @closed
      end

      def find_memory_type(type_bits, required_flags, preferred_flags = 0)
        desired = required_flags | preferred_flags
        fallback = nil

        @memory_type_count.times do |idx|
          next if (type_bits & (1 << idx)).zero?

          flags = @memory_types[idx]
          return idx if (flags & desired) == desired

          fallback ||= idx if (flags & required_flags) == required_flags
        end

        return fallback if fallback

        raise VulkanError,
          format(
            "no suitable Vulkan memory type (bits=0x%x required=0x%x preferred=0x%x)",
            type_bits,
            required_flags,
            preferred_flags
          )
      end

      # Separates :linear (VkBuffer) and :optimal (optimal-tiling VkImage) allocations
      # into distinct blocks to prevent bufferImageGranularity aliasing violations.
      def allocate(size:, alignment:, memory_type_bits:, required_flags:, preferred_flags: 0, resource_kind: :linear)
        raise VulkanError, "GpuAllocator is closed" if @closed
        raise ArgumentError, "size must be a positive Integer" unless size.is_a?(Integer) && size > 0
        raise ArgumentError, "alignment must be a positive Integer" unless alignment.is_a?(Integer) && alignment > 0
        unless RESOURCE_KINDS.include?(resource_kind)
          raise ArgumentError, "resource_kind must be one of #{RESOURCE_KINDS.inspect}"
        end

        type_index = find_memory_type(memory_type_bits, required_flags, preferred_flags)
        property_flags = @memory_types[type_index]
        non_coherent_host = host_visible_non_coherent?(property_flags)

        # Round non-coherent host-visible allocations to nonCoherentAtomSize so
        # adjacent suballocations never share a flush/invalidate atom granule.
        effective_alignment = non_coherent_host ? alignment.lcm(@non_coherent_atom_size) : alignment
        reserved_size = non_coherent_host ? align_up(size, @non_coherent_atom_size) : size

        # Allocations exceeding block_size use dedicated blocks released immediately on free
        # so small suballocations never pin oversized memory.
        dedicated = reserved_size > @block_size
        unless dedicated
          @blocks.each do |block|
            next if block.dedicated?
            next unless block.memory_type_index == type_index && block.resource_kind == resource_kind

            offset = carve_free_range(block, reserved_size, effective_alignment)
            return register_allocation(block, offset, size, reserved_size) if offset
          end
        end

        block_bytes = dedicated ? reserved_size : @block_size
        new_block = allocate_block(type_index, property_flags, resource_kind, block_bytes, dedicated: dedicated)
        offset = carve_free_range(new_block, reserved_size, effective_alignment)
        raise VulkanError, "failed to suballocate from newly created memory block" unless offset

        @blocks << new_block
        register_allocation(new_block, offset, size, reserved_size)
      end

      def free(allocation)
        return if allocation.nil? || allocation.freed?

        if @closed
          allocation.mark_freed!
          return
        end

        block = allocation.block
        unless @blocks.include?(block)
          raise ArgumentError, "allocation does not belong to this GpuAllocator"
        end

        insert_and_coalesce(block.free_ranges, allocation.offset, allocation.reserved_size)
        block.allocation_count -= 1
        @used_bytes -= allocation.reserved_size
        @allocation_count -= 1
        allocation.mark_freed!

        if block.dedicated? && block.allocation_count.zero?
          @blocks.delete(block)
          first_error = release_blocks([block])
          raise first_error if first_error && $!.nil?
        end
      end

      def flush(allocation, offset: 0, size: nil)
        sync_mapped_range("vkFlushMappedMemoryRanges", allocation, offset, size)
      end

      def invalidate(allocation, offset: 0, size: nil)
        sync_mapped_range("vkInvalidateMappedMemoryRanges", allocation, offset, size)
      end

      def stats
        {
          allocated_bytes: @blocks.sum(&:size),
          used_bytes: @used_bytes,
          block_count: @blocks.length,
          allocation_count: @allocation_count
        }
      end

      def close
        return if @closed

        first_error = release_blocks(@blocks)

        @blocks.clear
        @used_bytes = 0
        @allocation_count = 0
        @closed = true

        raise first_error if first_error && $!.nil?
      end

      private

      def release_blocks(blocks)
        first_error = nil
        device_alive = device_alive?
        unmap_fn = nil
        free_fn = nil

        if device_alive && !blocks.empty?
          if blocks.any?(&:mapped_ptr)
            begin
              unmap_fn = @context.device_fn("vkUnmapMemory", [:pointer, :uint64], :void)
            rescue StandardError => error
              first_error ||= error
            end
          end
          begin
            free_fn = @context.device_fn("vkFreeMemory", [:pointer, :uint64, :pointer], :void)
          rescue StandardError => error
            first_error ||= error
          end
        end

        blocks.reverse_each do |block|
          if device_alive && block.mapped_ptr && unmap_fn
            begin
              unmap_fn.call(@device, block.memory)
            rescue StandardError => error
              first_error ||= error
            end
          end
          block.mapped_ptr = nil

          if device_alive && block.memory != 0 && free_fn
            begin
              free_fn.call(@device, block.memory, FFI::Pointer::NULL)
            rescue StandardError => error
              first_error ||= error
            end
          end
        end

        first_error
      end

      def device_alive?
        !@context.closed? && @device && !@device.null?
      end

      def host_visible_non_coherent?(flags)
        (flags & VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT) != 0 &&
          (flags & VK_MEMORY_PROPERTY_HOST_COHERENT_BIT) == 0
      end

      def align_up(value, alignment)
        remainder = value % alignment
        remainder.zero? ? value : value + (alignment - remainder)
      end

      def power_of_two?(value)
        value.is_a?(Integer) && value > 0 && (value & (value - 1)).zero?
      end

      def resolve_non_coherent_atom_size(explicit_size, memory_properties)
        unless explicit_size.nil?
          unless power_of_two?(explicit_size)
            raise ArgumentError, "non_coherent_atom_size must be a positive power-of-two Integer"
          end
          return explicit_size
        end

        return DEFAULT_NON_COHERENT_ATOM_SIZE unless memory_properties.nil?

        bytes = FFI::MemoryPointer.new(:char, VulkanProbe::VK_PHYSICAL_DEVICE_PROPERTIES_SIZE)
        @context.instance_fn("vkGetPhysicalDeviceProperties", [:pointer, :pointer], :void)
          .call(@context.physical_device, bytes)
        reported = bytes.get_uint64(NON_COHERENT_ATOM_SIZE_OFFSET)
        return DEFAULT_NON_COHERENT_ATOM_SIZE if reported.zero?

        unless power_of_two?(reported)
          raise VulkanError, "physical device reported invalid nonCoherentAtomSize: #{reported}"
        end

        reported
      end

      def query_memory_properties
        props = VulkanPhysicalDeviceMemoryProperties.new
        @context.instance_fn("vkGetPhysicalDeviceMemoryProperties", [:pointer, :pointer], :void)
          .call(@context.physical_device, props)
        props
      end

      def allocate_block(type_index, property_flags, resource_kind, size, dedicated: false)
        alloc_info = VulkanMemoryAllocateInfo.new
        alloc_info[:sType] = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO
        alloc_info[:pNext] = FFI::Pointer::NULL
        alloc_info[:allocationSize] = size
        alloc_info[:memoryTypeIndex] = type_index

        output = FFI::MemoryPointer.new(:uint64)
        alloc_fn = @context.device_fn("vkAllocateMemory", [:pointer, :pointer, :pointer, :pointer], :int32)
        keep_alive = [alloc_info, output]
        result = alloc_fn.call(@device, alloc_info, FFI::Pointer::NULL, output)
        keep_alive.clear
        @context.check_result!("vkAllocateMemory", result)

        memory = output.read_uint64
        raise VulkanError, "vkAllocateMemory returned VK_NULL_HANDLE" if memory.zero?

        mapped_ptr = nil
        if (property_flags & VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT) != 0
          begin
            mapped_ptr = map_block_memory(memory, size)
          rescue StandardError
            free_fn = @context.device_fn("vkFreeMemory", [:pointer, :uint64, :pointer], :void)
            free_fn.call(@device, memory, FFI::Pointer::NULL)
            raise
          end
        end

        Block.new(
          memory: memory,
          size: size,
          memory_type_index: type_index,
          property_flags: property_flags,
          resource_kind: resource_kind,
          mapped_ptr: mapped_ptr,
          dedicated: dedicated
        )
      end

      def map_block_memory(memory, size)
        ptr_out = FFI::MemoryPointer.new(:pointer)
        map_fn = @context.device_fn(
          "vkMapMemory",
          [:pointer, :uint64, :uint64, :uint64, :uint32, :pointer],
          :int32
        )
        result = map_fn.call(@device, memory, 0, size, 0, ptr_out)
        @context.check_result!("vkMapMemory", result)

        mapped = ptr_out.read_pointer
        raise VulkanError, "vkMapMemory returned NULL" if mapped.null?

        mapped
      end

      def carve_free_range(block, size, alignment)
        ranges = block.free_ranges
        ranges.each_with_index do |(range_start, range_length), idx|
          aligned_start = align_up(range_start, alignment)
          padding = aligned_start - range_start
          next if padding + size > range_length

          replacement = []
          replacement << [range_start, padding] if padding > 0
          trailing = range_length - padding - size
          replacement << [aligned_start + size, trailing] if trailing > 0
          ranges[idx, 1] = replacement
          return aligned_start
        end
        nil
      end

      def insert_and_coalesce(ranges, offset, length)
        insert_idx = ranges.index { |range_start, _| range_start > offset } || ranges.length
        ranges.insert(insert_idx, [offset, length])

        if insert_idx + 1 < ranges.length
          curr_start, curr_len = ranges[insert_idx]
          next_start, next_len = ranges[insert_idx + 1]
          if curr_start + curr_len == next_start
            ranges[insert_idx] = [curr_start, curr_len + next_len]
            ranges.delete_at(insert_idx + 1)
          end
        end

        if insert_idx > 0
          prev_start, prev_len = ranges[insert_idx - 1]
          curr_start, curr_len = ranges[insert_idx]
          if prev_start + prev_len == curr_start
            ranges[insert_idx - 1] = [prev_start, prev_len + curr_len]
            ranges.delete_at(insert_idx)
          end
        end
      end

      def register_allocation(block, offset, size, reserved_size)
        block.allocation_count += 1
        @used_bytes += reserved_size
        @allocation_count += 1
        Allocation.new(block: block, offset: offset, size: size, reserved_size: reserved_size)
      end

      def sync_mapped_range(fn_name, allocation, offset, size)
        raise VulkanError, "GpuAllocator is closed" if @closed
        raise ArgumentError, "allocation is freed" if allocation.nil? || allocation.freed?

        sync_size = size.nil? ? (allocation.size - offset) : size
        unless offset.is_a?(Integer) && offset >= 0 && sync_size.is_a?(Integer) && sync_size >= 0
          raise ArgumentError, "offset and size must be non-negative Integers"
        end
        if offset + sync_size > allocation.size
          raise ArgumentError, "memory range exceeds allocation bounds"
        end

        return if sync_size.zero?
        return unless allocation.host_visible? && !allocation.host_coherent?

        block = allocation.block
        abs_start = allocation.offset + offset
        abs_end = abs_start + sync_size
        aligned_start = (abs_start / @non_coherent_atom_size) * @non_coherent_atom_size
        aligned_end = align_up(abs_end, @non_coherent_atom_size)
        range_size = aligned_end >= block.size ? VK_WHOLE_SIZE : (aligned_end - aligned_start)

        range = VulkanMappedMemoryRange.new
        range[:sType] = VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE
        range[:pNext] = FFI::Pointer::NULL
        range[:memory] = block.memory
        range[:offset] = aligned_start
        range[:size] = range_size

        fn = @context.device_fn(fn_name, [:pointer, :uint32, :pointer], :int32)
        keep_alive = [range]
        result = fn.call(@device, 1, range)
        keep_alive.clear
        @context.check_result!(fn_name, result)
      end
    end
  end
end
