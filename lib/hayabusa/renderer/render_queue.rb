# frozen_string_literal: true

require_relative "../math"
require_relative "material"

module Hayabusa
  module Renderer
    class RenderQueue
      # 2D vertex layout matching shaders/sprite2d.vert:
      # pos(vec2) + uv(vec2) + color(vec4) = 8 floats = 32 bytes per vertex.
      VERTEX_2D_FLOATS = 8
      VERTEX_2D_BYTE_SIZE = VERTEX_2D_FLOATS * 4

      MeshCommand = Struct.new(:mesh, :transform, :material, :seq, keyword_init: true)
      Command2D = Struct.new(:vertices, :local_indices, :texture, :z, :blend_mode, :sampler_key, :seq, keyword_init: true)

      def initialize
        @opaque_3d = []
        @transparent_3d = []
        @commands_2d = []
        @next_seq = 0
      end

      def clear
        @opaque_3d.clear
        @transparent_3d.clear
        @commands_2d.clear
        @next_seq = 0
        self
      end

      def has_3d?
        !@opaque_3d.empty? || !@transparent_3d.empty?
      end

      def has_2d?
        !@commands_2d.empty?
      end

      def empty?
        !has_3d? && !has_2d?
      end

      def submit_mesh(mesh:, transform:, material:)
        mat = resolve_matrix(transform)
        cmd = MeshCommand.new(mesh: mesh, transform: mat, material: material, seq: take_seq)
        if material.transparent?
          @transparent_3d << cmd
        else
          @opaque_3d << cmd
        end
        self
      end

      # Sorted to minimize state switches while preserving submission order on ties.
      def opaque_3d_commands
        @opaque_3d.sort_by do |cmd|
          [cmd.material.shading, cmd.material.texture.object_id, cmd.material.sampler_key.hash, cmd.mesh.object_id, cmd.seq]
        end
      end

      # Sorted back-to-front by squared distance from camera_position to model translation.
      def transparent_3d_commands(camera_position)
        cx = camera_position.x
        cy = camera_position.y
        cz = camera_position.z

        @transparent_3d.sort_by do |cmd|
          m = cmd.transform.m
          dx = m[12] - cx
          dy = m[13] - cy
          dz = m[14] - cz
          [-(dx * dx + dy * dy + dz * dz), cmd.seq]
        end
      end

      def submit_sprite(sprite)
        positions = sprite.quad_positions(ox: 0.0, oy: 0.0)
        enqueue_quad(
          positions,
          texture: sprite.texture,
          uv: sprite.uv,
          color: sprite.color,
          z: sprite.z,
          blend_mode: sprite.blend_mode,
          sampler_key: sprite.sampler_key
        )
      end

      def submit_quad(
        x1, y1, x2, y2, x3, y3, x4, y4,
        texture: nil,
        uv: [0.0, 0.0, 1.0, 1.0],
        color: [1.0, 1.0, 1.0, 1.0],
        z: 0.0,
        blend_mode: :alpha,
        sampler_key: nil
      )
        positions = [x1.to_f, y1.to_f, x2.to_f, y2.to_f, x3.to_f, y3.to_f, x4.to_f, y4.to_f]
        enqueue_quad(
          positions,
          texture: texture,
          uv: uv,
          color: color,
          z: z,
          blend_mode: blend_mode,
          sampler_key: sampler_key
        )
      end

      def submit_rect(x, y, width, height, color:, z: 0.0, blend_mode: :alpha)
        x0 = x.to_f
        y0 = y.to_f
        x1 = x0 + width.to_f
        y1 = y0 + height.to_f
        submit_quad(x0, y0, x1, y0, x1, y1, x0, y1, texture: nil, color: color, z: z, blend_mode: blend_mode)
      end

      def submit_line(x1, y1, x2, y2, color:, thickness: 1.0, z: 0.0, blend_mode: :alpha)
        validate_2d_style!(color, blend_mode)
        dx = x2.to_f - x1.to_f
        dy = y2.to_f - y1.to_f
        len = ::Math.sqrt(dx * dx + dy * dy)
        return self if len == 0.0

        half = thickness.to_f * 0.5
        nx = (-dy / len) * half
        ny = (dx / len) * half

        submit_quad(
          x1 + nx, y1 + ny,
          x2 + nx, y2 + ny,
          x2 - nx, y2 - ny,
          x1 - nx, y1 - ny,
          texture: nil,
          color: color,
          z: z,
          blend_mode: blend_mode
        )
      end

      def submit_circle(cx, cy, radius, color:, segments: 24, z: 0.0, blend_mode: :alpha, stroke_width: nil)
        validate_2d_style!(color, blend_mode)
        r = radius.to_f
        raise ArgumentError, "radius must be > 0" unless r > 0.0
        seg = segments.to_i
        raise ArgumentError, "segments must be >= 3" if seg < 3
        if stroke_width && !(stroke_width.positive? && stroke_width <= r)
          raise ArgumentError, "stroke width must be positive and at most the radius"
        end

        cxf = cx.to_f
        cyf = cy.to_f
        cr = color[0].to_f
        cg = color[1].to_f
        cb = color[2].to_f
        ca = color[3].to_f

        vertices = stroke_width ? [] : [cxf, cyf, 0.5, 0.5, cr, cg, cb, ca]
        step = (2.0 * ::Math::PI) / seg

        seg.times do |i|
          angle = i * step
          dx = ::Math.cos(angle)
          dy = ::Math.sin(angle)
          px = cxf + dx * r
          py = cyf + dy * r
          vertices.push(px, py, 0.5, 0.5, cr, cg, cb, ca)
          if stroke_width
            vertices.push(px - dx * stroke_width, py - dy * stroke_width, 0.5, 0.5, cr, cg, cb, ca)
          end
        end

        indices = []
        seg.times do |i|
          next_i = (i + 1) % seg
          if stroke_width
            outer = i * 2
            following = next_i * 2
            indices.push(outer, following, following + 1, outer, following + 1, outer + 1)
          else
            indices.push(0, i + 1, next_i + 1)
          end
        end

        @commands_2d << Command2D.new(
          vertices: vertices,
          local_indices: indices,
          texture: nil,
          z: z.to_f,
          blend_mode: blend_mode,
          sampler_key: nil,
          seq: take_seq
        )
        self
      end

      # Sorts 2D commands stably by [z, seq] and merges only adjacent commands
      # sharing identical (texture, blend_mode, sampler_key) to preserve draw order.
      def build_2d_batches(ox: 0.0, oy: 0.0)
        oxf = ox.to_f
        oyf = oy.to_f
        sorted = @commands_2d.sort_by { |cmd| [cmd.z, cmd.seq] }

        all_vertices = []
        all_indices = []
        batches = []
        base_vertex = 0

        sorted.each do |cmd|
          verts = cmd.vertices
          if oxf != 0.0 || oyf != 0.0
            i = 0
            while i < verts.length
              all_vertices.push(verts[i] - oxf, verts[i + 1] - oyf, verts[i + 2], verts[i + 3], verts[i + 4], verts[i + 5], verts[i + 6], verts[i + 7])
              i += VERTEX_2D_FLOATS
            end
          else
            all_vertices.concat(verts)
          end

          index_offset = all_indices.length
          cmd.local_indices.each { |li| all_indices << (base_vertex + li) }
          index_count = cmd.local_indices.length
          base_vertex += verts.length / VERTEX_2D_FLOATS

          last = batches.last
          if last &&
             last[:texture].equal?(cmd.texture) &&
             last[:blend_mode] == cmd.blend_mode &&
             last[:sampler_key] == cmd.sampler_key
            last[:index_count] += index_count
          else
            batches << {
              texture: cmd.texture,
              blend_mode: cmd.blend_mode,
              sampler_key: cmd.sampler_key,
              index_offset: index_offset,
              index_count: index_count
            }
          end
        end

        {
          vertices_bytes: all_vertices.pack("e*"),
          indices_bytes: all_indices.pack("V*"),
          batches: batches,
          triangle_count: all_indices.length / 3
        }
      end

      private

      def take_seq
        seq = @next_seq
        @next_seq += 1
        seq
      end

      def resolve_matrix(transform)
        return transform if transform.is_a?(Math::Matrix4)
        return transform.to_mat4 if transform.respond_to?(:to_mat4)

        raise ArgumentError, "transform must be a Matrix4 or respond to #to_mat4"
      end

      def validate_2d_style!(color, blend_mode)
        unless Material::VALID_BLEND_MODES.include?(blend_mode)
          raise ArgumentError, "invalid blend_mode: #{blend_mode.inspect}"
        end
        unless color.is_a?(Array) && color.length == 4
          raise ArgumentError, "color must be a 4-element Array [r, g, b, a]"
        end
      end

      def enqueue_quad(positions, texture:, uv:, color:, z:, blend_mode:, sampler_key:)
        validate_2d_style!(color, blend_mode)
        u0 = uv[0].to_f
        v0 = uv[1].to_f
        u1 = uv[2].to_f
        v1 = uv[3].to_f
        r = color[0].to_f
        g = color[1].to_f
        b = color[2].to_f
        a = color[3].to_f

        vertices = [
          positions[0], positions[1], u0, v0, r, g, b, a,
          positions[2], positions[3], u1, v0, r, g, b, a,
          positions[4], positions[5], u1, v1, r, g, b, a,
          positions[6], positions[7], u0, v1, r, g, b, a
        ]

        @commands_2d << Command2D.new(
          vertices: vertices,
          local_indices: [0, 1, 2, 0, 2, 3],
          texture: texture,
          z: z.to_f,
          blend_mode: blend_mode,
          sampler_key: sampler_key,
          seq: take_seq
        )
        self
      end
    end
  end
end
