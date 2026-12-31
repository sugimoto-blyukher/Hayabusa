# frozen_string_literal: true

require_relative "../graphics/gpu_buffer"

module Hayabusa
  module Renderer
    # Device-local vertex and index GPU buffers uploaded from a MeshData object.
    class GpuMesh
      attr_reader :vertex_buffer, :index_buffer, :index_count, :triangle_count, :gpu_bytes

      def initialize(context, allocator, command_pool, mesh_data)
        vert_bytes = mesh_data.pack_vertices
        idx_bytes = mesh_data.pack_indices
        if vert_bytes.empty? || idx_bytes.empty?
          raise ArgumentError, "mesh_data must contain at least one vertex and one index"
        end

        @vertex_buffer = nil
        @index_buffer = nil
        @index_count = mesh_data.index_count
        @triangle_count = mesh_data.triangle_count
        @gpu_bytes = vert_bytes.bytesize + idx_bytes.bytesize
        @closed = false

        begin
          @vertex_buffer = Graphics::GpuBuffer.new(
            context,
            allocator,
            size: vert_bytes.bytesize,
            usage: Graphics::GpuBuffer::VK_BUFFER_USAGE_VERTEX_BUFFER_BIT |
              Graphics::GpuBuffer::VK_BUFFER_USAGE_TRANSFER_DST_BIT,
            memory_flags: Graphics::GpuBuffer::VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT
          )
          @vertex_buffer.upload_via_staging(command_pool, vert_bytes)

          @index_buffer = Graphics::GpuBuffer.new(
            context,
            allocator,
            size: idx_bytes.bytesize,
            usage: Graphics::GpuBuffer::VK_BUFFER_USAGE_INDEX_BUFFER_BIT |
              Graphics::GpuBuffer::VK_BUFFER_USAGE_TRANSFER_DST_BIT,
            memory_flags: Graphics::GpuBuffer::VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT
          )
          @index_buffer.upload_via_staging(command_pool, idx_bytes)
        rescue StandardError
          close
          raise
        end
      end

      def closed?
        @closed
      end

      def close
        return if @closed

        first_error = nil
        begin
          [@index_buffer, @vertex_buffer].each do |buffer|
            next unless buffer

            begin
              buffer.close
            rescue StandardError => error
              first_error ||= error
            end
          end
          @index_buffer = nil
          @vertex_buffer = nil
          @gpu_bytes = 0
        ensure
          @closed = true
        end

        raise first_error if first_error && $!.nil?
      end
    end
  end
end
