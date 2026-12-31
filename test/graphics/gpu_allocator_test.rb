# frozen_string_literal: true

require "ffi"
require "minitest/autorun"
require_relative "../../lib/hayabusa/graphics/gpu_allocator"

class GpuAllocatorTest < Minitest::Test
  Allocator = Hayabusa::Graphics::GpuAllocator
  DEVICE_LOCAL = Allocator::VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT
  HOST_VISIBLE = Allocator::VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT
  HOST_COHERENT = Allocator::VK_MEMORY_PROPERTY_HOST_COHERENT_BIT

  class FakeContext
    attr_reader :device, :calls, :flushed_ranges, :invalidated_ranges
    attr_accessor :fail_map, :fail_unmap

    def initialize
      @device = FFI::MemoryPointer.new(:char, 8)
      @next_memory = 100
      @calls = []
      @flushed_ranges = []
      @invalidated_ranges = []
      @fail_map = false
      @fail_unmap = false
      @mapped_buffers = {}
    end

    def closed?
      false
    end

    def check_result!(operation, result)
      Hayabusa::Graphics::VulkanContext.check_result!(operation, result)
    end

    def device_fn(name, _args, _ret)
      case name
      when "vkAllocateMemory"
        lambda do |_dev, alloc_info, _alloc, out_ptr|
          mem = @next_memory
          @next_memory += 1
          @calls << [:alloc, mem, alloc_info[:allocationSize], alloc_info[:memoryTypeIndex]]
          out_ptr.write_uint64(mem)
          0
        end
      when "vkMapMemory"
        lambda do |_dev, mem, _offset, size, _flags, ptr_out|
          @calls << [:map, mem, size]
          return -2 if @fail_map

          buf = FFI::MemoryPointer.new(:char, size)
          @mapped_buffers[mem] = buf
          ptr_out.write_pointer(buf)
          0
        end
      when "vkUnmapMemory"
        lambda do |_dev, mem|
          @calls << [:unmap, mem]
          raise "unmap boom" if @fail_unmap

          @mapped_buffers.delete(mem)
        end
      when "vkFreeMemory"
        lambda do |_dev, mem, _alloc|
          @calls << [:free, mem]
        end
      when "vkFlushMappedMemoryRanges"
        lambda do |_dev, _count, range|
          @flushed_ranges << { memory: range[:memory], offset: range[:offset], size: range[:size] }
          0
        end
      when "vkInvalidateMappedMemoryRanges"
        lambda do |_dev, _count, range|
          @invalidated_ranges << { memory: range[:memory], offset: range[:offset], size: range[:size] }
          0
        end
      else
        raise "unexpected device_fn: #{name}"
      end
    end
  end

  def build_memory_properties(flags_list)
    props = Hayabusa::Graphics::VulkanPhysicalDeviceMemoryProperties.new
    props[:memoryTypeCount] = flags_list.length
    flags_list.each_with_index do |flags, idx|
      props[:memoryTypes][idx][:propertyFlags] = flags
      props[:memoryTypes][idx][:heapIndex] = 0
    end
    props
  end

  def test_find_memory_type_prefers_preferred_flags_and_respects_type_bits
    ctx = FakeContext.new
    props = build_memory_properties([
      HOST_VISIBLE,
      DEVICE_LOCAL,
      HOST_VISIBLE | HOST_COHERENT
    ])
    allocator = Allocator.new(ctx, memory_properties: props, non_coherent_atom_size: 64)

    assert_equal 2, allocator.find_memory_type(0b111, HOST_VISIBLE, HOST_COHERENT)
    assert_equal 0, allocator.find_memory_type(0b011, HOST_VISIBLE, HOST_COHERENT)
    assert_raises(Hayabusa::Graphics::VulkanError) do
      allocator.find_memory_type(0b010, HOST_VISIBLE, 0)
    end
  end

  def test_suballocation_aligns_reuses_and_coalesces_adjacent_frees
    ctx = FakeContext.new
    props = build_memory_properties([DEVICE_LOCAL])
    allocator = Allocator.new(ctx, block_size: 1024, memory_properties: props, non_coherent_atom_size: 64)

    a = allocator.allocate(size: 100, alignment: 16, memory_type_bits: 0b1, required_flags: DEVICE_LOCAL)
    b = allocator.allocate(size: 200, alignment: 64, memory_type_bits: 0b1, required_flags: DEVICE_LOCAL)
    c = allocator.allocate(size: 100, alignment: 16, memory_type_bits: 0b1, required_flags: DEVICE_LOCAL)

    assert_equal 0, a.offset
    assert_equal 128, b.offset
    assert_equal 336, c.offset
    assert_equal 1, allocator.stats[:block_count]
    assert_equal 3, allocator.stats[:allocation_count]
    assert_equal 400, allocator.stats[:used_bytes]

    # Free out of order so b merges with both neighbors, then verify double-free is a no-op.
    allocator.free(a)
    allocator.free(c)
    allocator.free(b)
    allocator.free(b)
    assert_equal 0, allocator.stats[:used_bytes]
    assert_equal 0, allocator.stats[:allocation_count]

    full = allocator.allocate(size: 1024, alignment: 64, memory_type_bits: 0b1, required_flags: DEVICE_LOCAL)
    assert_equal 0, full.offset
    assert_equal 1, allocator.stats[:block_count]

    oversized = allocator.allocate(size: 2048, alignment: 64, memory_type_bits: 0b1, required_flags: DEVICE_LOCAL)
    assert_equal 2048, oversized.size
    assert_equal 2, allocator.stats[:block_count]
    assert_equal 3072, allocator.stats[:allocated_bytes]
  end

  def test_non_coherent_alignment_and_flush_invalidate_rounding
    ctx = FakeContext.new
    props = build_memory_properties([HOST_VISIBLE, HOST_VISIBLE | HOST_COHERENT])
    allocator = Allocator.new(ctx, block_size: 512, memory_properties: props, non_coherent_atom_size: 64)

    nc1 = allocator.allocate(size: 10, alignment: 16, memory_type_bits: 0b11, required_flags: HOST_VISIBLE)
    nc2 = allocator.allocate(size: 20, alignment: 16, memory_type_bits: 0b11, required_flags: HOST_VISIBLE)
    coh = allocator.allocate(size: 32, alignment: 16, memory_type_bits: 0b10, required_flags: HOST_VISIBLE | HOST_COHERENT)

    assert_equal 0, nc1.offset
    assert_equal 64, nc2.offset
    assert nc1.host_visible? && !nc1.host_coherent?
    refute_nil nc1.mapped_ptr
    assert_equal nc1.mapped_ptr.address + 64, nc2.mapped_ptr.address

    # Mid-block flush rounds offset down and size up to 64-byte atoms.
    allocator.flush(nc2, offset: 5, size: 10)
    assert_equal [{ memory: nc2.memory, offset: 64, size: 64 }], ctx.flushed_ranges

    # Flushing to block end emits VK_WHOLE_SIZE.
    nc_tail = allocator.allocate(size: 384, alignment: 16, memory_type_bits: 0b1, required_flags: HOST_VISIBLE)
    assert_equal 128, nc_tail.offset
    allocator.invalidate(nc_tail, offset: 320, size: 64)
    assert_equal [{ memory: nc_tail.memory, offset: 448, size: Allocator::VK_WHOLE_SIZE }], ctx.invalidated_ranges

    # Coherent memory skips flush/invalidate completely.
    ctx.flushed_ranges.clear
    allocator.flush(coh)
    assert_empty ctx.flushed_ranges
  end

  def test_map_failure_frees_block_and_close_is_resilient_and_idempotent
    ctx = FakeContext.new
    props = build_memory_properties([HOST_VISIBLE])
    allocator = Allocator.new(ctx, block_size: 256, memory_properties: props, non_coherent_atom_size: 64)

    ctx.fail_map = true
    assert_raises(Hayabusa::Graphics::VulkanError) do
      allocator.allocate(size: 64, alignment: 16, memory_type_bits: 0b1, required_flags: HOST_VISIBLE)
    end
    assert_equal 0, allocator.stats[:block_count]
    assert_includes ctx.calls.map(&:first), :free

    ctx.calls.clear
    ctx.fail_map = false
    alloc = allocator.allocate(size: 64, alignment: 16, memory_type_bits: 0b1, required_flags: HOST_VISIBLE)
    refute_nil alloc.mapped_ptr

    ctx.fail_unmap = true
    assert_raises(RuntimeError) { allocator.close }
    assert allocator.closed?
    assert_nil alloc.mapped_ptr
    assert_equal [:unmap, :free], ctx.calls.select { |op, _| op == :unmap || op == :free }.map(&:first)

    ctx.calls.clear
    allocator.close
    assert_empty ctx.calls
  end

  def test_linear_and_optimal_resources_use_separate_blocks
    ctx = FakeContext.new
    props = build_memory_properties([DEVICE_LOCAL])
    allocator = Allocator.new(ctx, block_size: 1024, memory_properties: props, non_coherent_atom_size: 64)

    buf_alloc = allocator.allocate(
      size: 64,
      alignment: 16,
      memory_type_bits: 0b1,
      required_flags: DEVICE_LOCAL,
      resource_kind: :linear
    )
    img_alloc = allocator.allocate(
      size: 64,
      alignment: 16,
      memory_type_bits: 0b1,
      required_flags: DEVICE_LOCAL,
      resource_kind: :optimal
    )
    buf_alloc2 = allocator.allocate(
      size: 64,
      alignment: 16,
      memory_type_bits: 0b1,
      required_flags: DEVICE_LOCAL,
      resource_kind: :linear
    )

    refute_equal buf_alloc.memory, img_alloc.memory
    assert_equal buf_alloc.memory, buf_alloc2.memory
    assert_equal :linear, buf_alloc.block.resource_kind
    assert_equal :optimal, img_alloc.block.resource_kind
    assert_equal 2, allocator.stats[:block_count]
    assert_raises(ArgumentError) do
      allocator.allocate(
        size: 64,
        alignment: 16,
        memory_type_bits: 0b1,
        required_flags: DEVICE_LOCAL,
        resource_kind: :invalid
      )
    end
  end

  def test_oversized_allocation_uses_dedicated_block_and_frees_immediately
    ctx = FakeContext.new
    props = build_memory_properties([HOST_VISIBLE | HOST_COHERENT])
    allocator = Allocator.new(ctx, block_size: 256, memory_properties: props, non_coherent_atom_size: 64)

    small = allocator.allocate(size: 64, alignment: 16, memory_type_bits: 0b1, required_flags: HOST_VISIBLE)
    oversized = allocator.allocate(size: 512, alignment: 16, memory_type_bits: 0b1, required_flags: HOST_VISIBLE)
    small2 = allocator.allocate(size: 64, alignment: 16, memory_type_bits: 0b1, required_flags: HOST_VISIBLE)

    refute small.block.dedicated?
    assert oversized.block.dedicated?
    assert_equal small.memory, small2.memory
    refute_equal oversized.memory, small2.memory
    assert_equal 2, allocator.stats[:block_count]
    assert_equal 768, allocator.stats[:allocated_bytes]

    oversized_mem = oversized.memory
    ctx.calls.clear
    allocator.free(oversized)

    assert_equal [[:unmap, oversized_mem], [:free, oversized_mem]], ctx.calls
    assert_equal 1, allocator.stats[:block_count]
    assert_equal 256, allocator.stats[:allocated_bytes]
    assert_equal 2, allocator.stats[:allocation_count]
  end
end
