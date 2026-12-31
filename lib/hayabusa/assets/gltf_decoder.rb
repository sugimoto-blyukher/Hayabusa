# frozen_string_literal: true

require "json"
require_relative "../math"
require_relative "../renderer/mesh_data"
require_relative "png_decoder"

module Hayabusa
  module Assets
    # Pure-Ruby glTF 2.0 / GLB decoder (static geometry, nodes, embedded/external PNG textures).
    # Animations, skins, and morph targets are intentionally skipped per docs/implementation-spec.md §7.2.
    class GltfDecoder
      DecodedModel = Struct.new(:meshes, :nodes, :textures)

      GLB_MAGIC = 0x46546C67 # "glTF"
      GLB_VERSION = 2
      GLB_CHUNK_JSON = 0x4E4F534A # "JSON"
      GLB_CHUNK_BIN = 0x004E4942 # "BIN\0"
      DEFAULT_MAX_BUFFER_BYTES = 64 * 1024 * 1024

      COMPONENT_BYTE_SIZE = {
        5121 => 1, # UNSIGNED_BYTE
        5123 => 2, # UNSIGNED_SHORT
        5125 => 4, # UNSIGNED_INT
        5126 => 4  # FLOAT
      }.freeze

      COMPONENT_UNPACK = {
        5121 => "C",
        5123 => "v",
        5125 => "V",
        5126 => "e"
      }.freeze

      INDEX_COMPONENT_TYPES = [5121, 5123, 5125].freeze

      TYPE_COUNT = {
        "SCALAR" => 1,
        "VEC2" => 2,
        "VEC3" => 3,
        "VEC4" => 4
      }.freeze

      def self.decode(source, base_dir: nil, max_buffer_bytes: DEFAULT_MAX_BUFFER_BYTES)
        raise DecodeError, "glTF source must be a file path String" unless source.is_a?(String)
        raise DecodeError, "glTF file not found: #{source}" unless File.file?(source)

        size = File.size(source)
        if size > max_buffer_bytes
          raise DecodeError, "glTF file exceeds maximum size (#{size} > #{max_buffer_bytes})"
        end

        data = File.binread(source)
        resolved_base = base_dir || File.dirname(File.expand_path(source))

        if glb_bytes?(data)
          decode_glb_bytes(data, base_dir: resolved_base, max_buffer_bytes: max_buffer_bytes)
        else
          gltf = parse_json(data)
          decode_document(gltf, nil, base_dir: resolved_base, max_buffer_bytes: max_buffer_bytes)
        end
      end

      def self.decode_glb_bytes(bytes, base_dir: nil, max_buffer_bytes: DEFAULT_MAX_BUFFER_BYTES)
        raise DecodeError, "GLB input must be a String" unless bytes.is_a?(String)

        data = bytes.b
        if data.bytesize < 12
          raise DecodeError, "Truncated GLB header"
        end

        magic, version, length = data.byteslice(0, 12).unpack("VVV")
        raise DecodeError, "Invalid GLB magic" unless magic == GLB_MAGIC
        raise DecodeError, "Unsupported GLB version: #{version} (expected 2)" unless version == GLB_VERSION
        if length < 12 || length > data.bytesize
          raise DecodeError, "Invalid GLB declared length (#{length} vs #{data.bytesize})"
        end

        offset = 12
        json_chunk = nil
        bin_chunk = nil

        while offset + 8 <= length
          chunk_len, chunk_type = data.byteslice(offset, 8).unpack("VV")
          chunk_start = offset + 8
          chunk_end = chunk_start + chunk_len
          raise DecodeError, "Truncated GLB chunk" if chunk_end > length

          if chunk_type == GLB_CHUNK_JSON
            raise DecodeError, "Duplicate GLB JSON chunk" unless json_chunk.nil?

            json_chunk = data.byteslice(chunk_start, chunk_len)
          elsif chunk_type == GLB_CHUNK_BIN
            if chunk_len > max_buffer_bytes
              raise DecodeError, "GLB BIN chunk exceeds maximum size (#{chunk_len} > #{max_buffer_bytes})"
            end

            bin_chunk = data.byteslice(chunk_start, chunk_len)
          end

          offset = chunk_end
        end

        raise DecodeError, "GLB missing JSON chunk" if json_chunk.nil?

        gltf = parse_json(json_chunk)
        decode_document(gltf, bin_chunk, base_dir: base_dir, max_buffer_bytes: max_buffer_bytes)
      end

      # Builds a minimal valid GLB 2.0 binary from a Hayabusa::Renderer::MeshData
      # and optional PNG texture bytes. Useful for tests and procedural assets.
      def self.encode_glb(mesh_data:, base_color_factor: [1.0, 1.0, 1.0, 1.0], png_bytes: nil)
        vertex_bin = mesh_data.pack_vertices
        index_bin = mesh_data.pack_indices

        bin = String.new(encoding: Encoding::BINARY)
        bin << vertex_bin
        index_offset = bin.bytesize
        bin << index_bin

        buffer_views = [
          {
            buffer: 0,
            byteOffset: 0,
            byteLength: vertex_bin.bytesize,
            byteStride: Hayabusa::Renderer::MeshData::VERTEX_BYTE_SIZE,
            target: 34_962 # ARRAY_BUFFER
          },
          {
            buffer: 0,
            byteOffset: index_offset,
            byteLength: index_bin.bytesize,
            target: 34_963 # ELEMENT_ARRAY_BUFFER
          }
        ]

        pos_min, pos_max = compute_position_bounds(mesh_data.vertices)
        accessors = [
          { bufferView: 0, byteOffset: 0, componentType: 5126, count: mesh_data.vertex_count, type: "VEC3", min: pos_min, max: pos_max },
          { bufferView: 0, byteOffset: 12, componentType: 5126, count: mesh_data.vertex_count, type: "VEC3" },
          { bufferView: 0, byteOffset: 24, componentType: 5126, count: mesh_data.vertex_count, type: "VEC2" },
          { bufferView: 1, byteOffset: 0, componentType: 5125, count: mesh_data.index_count, type: "SCALAR" }
        ]

        pbr = { baseColorFactor: base_color_factor.map(&:to_f) }
        images = nil
        textures = nil

        if png_bytes
          pad_to_4!(bin, "\x00".b)
          img_offset = bin.bytesize
          img_data = png_bytes.b
          bin << img_data
          buffer_views << { buffer: 0, byteOffset: img_offset, byteLength: img_data.bytesize }
          images = [{ bufferView: 2, mimeType: "image/png" }]
          textures = [{ source: 0 }]
          pbr[:baseColorTexture] = { index: 0 }
        end

        pad_to_4!(bin, "\x00".b)

        gltf = {
          asset: { version: "2.0" },
          scene: 0,
          scenes: [{ nodes: [0] }],
          nodes: [{ name: "root", mesh: 0 }],
          meshes: [{
            name: "mesh",
            primitives: [{
              attributes: { POSITION: 0, NORMAL: 1, TEXCOORD_0: 2 },
              indices: 3,
              material: 0
            }]
          }],
          materials: [{ pbrMetallicRoughness: pbr }],
          accessors: accessors,
          bufferViews: buffer_views,
          buffers: [{ byteLength: bin.bytesize }]
        }
        gltf[:images] = images if images
        gltf[:textures] = textures if textures

        json = JSON.generate(gltf).b
        pad_to_4!(json, " ".b)

        total_length = 12 + 8 + json.bytesize + 8 + bin.bytesize
        out = String.new(encoding: Encoding::BINARY)
        out << [GLB_MAGIC, GLB_VERSION, total_length].pack("VVV")
        out << [json.bytesize, GLB_CHUNK_JSON].pack("VV") << json
        out << [bin.bytesize, GLB_CHUNK_BIN].pack("VV") << bin
        out
      end

      def self.glb_bytes?(data)
        data.bytesize >= 4 && data.byteslice(0, 4).unpack1("V") == GLB_MAGIC
      end
      private_class_method :glb_bytes?

      def self.parse_json(json_bytes)
        parsed = JSON.parse(json_bytes.force_encoding(Encoding::UTF_8))
        raise DecodeError, "glTF root must be a JSON object" unless parsed.is_a?(Hash)

        parsed
      rescue JSON::ParserError, EncodingError => e
        raise DecodeError, "Invalid glTF JSON: #{e.message}"
      end
      private_class_method :parse_json

      def self.decode_document(gltf, bin_chunk, base_dir:, max_buffer_bytes:)
        validate_asset(gltf)
        buffers = load_buffers(fetch_array(gltf, "buffers"), bin_chunk, base_dir, max_buffer_bytes)
        buffer_views = fetch_array(gltf, "bufferViews")
        accessors = fetch_array(gltf, "accessors")
        materials = fetch_array(gltf, "materials")
        raw_textures = fetch_array(gltf, "textures")
        raw_images = fetch_array(gltf, "images")

        textures = decode_images(raw_images, buffers, buffer_views, base_dir, max_buffer_bytes)
        meshes = decode_meshes(fetch_array(gltf, "meshes"), buffers, buffer_views, accessors, materials, raw_textures, raw_images)
        nodes = decode_nodes(fetch_array(gltf, "nodes"))

        DecodedModel.new(meshes, nodes, textures)
      end
      private_class_method :decode_document

      def self.validate_asset(gltf)
        asset = gltf["asset"]
        raise DecodeError, "glTF missing valid asset object" unless asset.is_a?(Hash)
        raise DecodeError, "Unsupported glTF version: #{asset['version'].inspect} (expected \"2.0\")" unless asset["version"] == "2.0"

        return unless gltf.key?("extensionsRequired")

        required = gltf["extensionsRequired"]
        raise DecodeError, "glTF extensionsRequired must be an Array" unless required.is_a?(Array)
        unless required.empty?
          raise DecodeError, "Unsupported glTF extensionsRequired: #{required.join(', ')}"
        end
      end
      private_class_method :validate_asset

      def self.fetch_array(gltf, key)
        return [] unless gltf.key?(key)

        value = gltf[key]
        raise DecodeError, "glTF '#{key}' must be an Array" unless value.is_a?(Array)

        value
      end
      private_class_method :fetch_array

      def self.fetch_index(list, idx, label)
        unless idx.is_a?(Integer) && idx >= 0 && idx < list.length
          raise DecodeError, "Invalid #{label} index: #{idx.inspect}"
        end

        entry = list[idx]
        raise DecodeError, "Missing #{label} entry at index: #{idx}" if entry.nil?

        entry
      end
      private_class_method :fetch_index

      def self.validate_numeric_array(value, expected_length, label)
        unless value.is_a?(Array) && value.length == expected_length
          raise DecodeError, "glTF node '#{label}' must be an Array of #{expected_length} numbers"
        end
        unless value.all? { |v| v.is_a?(Numeric) && v.to_f.finite? }
          raise DecodeError, "glTF node '#{label}' must contain only finite numbers"
        end

        value
      end
      private_class_method :validate_numeric_array

      def self.load_buffers(buffer_defs, bin_chunk, base_dir, max_buffer_bytes)
        buffer_defs.each_with_index.map do |buf, idx|
          declared_length = buf["byteLength"]
          if !declared_length.is_a?(Integer) || declared_length < 0
            raise DecodeError, "Buffer #{idx} missing valid byteLength"
          end
          if declared_length > max_buffer_bytes
            raise DecodeError, "Buffer #{idx} exceeds maximum size (#{declared_length} > #{max_buffer_bytes})"
          end

          uri = buf["uri"]
          data =
            if uri.nil?
              raise DecodeError, "Buffer #{idx} has no uri and no GLB BIN chunk" if idx != 0 || bin_chunk.nil?

              bin_chunk
            else
              resolve_uri(uri, base_dir, max_buffer_bytes)
            end

          if data.bytesize < declared_length
            raise DecodeError, "Buffer #{idx} truncated (#{data.bytesize} < #{declared_length})"
          end

          data
        end
      end
      private_class_method :load_buffers

      # Only allows safe relative paths inside base_dir or base64 data URIs.
      def self.resolve_uri(uri, base_dir, max_bytes)
        raise DecodeError, "URI must be a String" unless uri.is_a?(String)
        raise DecodeError, "URI contains null byte" if uri.include?("\x00")

        if uri.start_with?("data:")
          return decode_data_uri(uri, max_bytes)
        end

        if uri.include?("://") || uri.match?(/\A[A-Za-z][A-Za-z0-9+.\-]*:/)
          raise DecodeError, "Unsupported external URI scheme: #{uri}"
        end

        raise DecodeError, "External URI requires base_dir: #{uri}" if base_dir.nil?
        if uri.start_with?("/", "\\") || uri.include?("\\")
          raise DecodeError, "Absolute or backslash URI rejected: #{uri}"
        end
        if uri.split("/").include?("..")
          raise DecodeError, "Path traversal URI rejected: #{uri}"
        end

        expanded_base = File.expand_path(base_dir)
        expanded_target = File.expand_path(uri, expanded_base)
        unless expanded_target.start_with?(expanded_base + File::SEPARATOR)
          raise DecodeError, "URI escapes base directory: #{uri}"
        end
        raise DecodeError, "Referenced file not found: #{uri}" unless File.file?(expanded_target)

        real_base = File.realpath(expanded_base)
        real_target = File.realpath(expanded_target)
        unless real_target.start_with?(real_base + File::SEPARATOR)
          raise DecodeError, "URI symlink escapes base directory: #{uri}"
        end

        size = File.size(real_target)
        if size > max_bytes
          raise DecodeError, "Referenced file exceeds maximum size (#{size} > #{max_bytes}): #{uri}"
        end

        File.binread(real_target)
      end
      private_class_method :resolve_uri

      def self.decode_data_uri(uri, max_bytes)
        comma = uri.index(",")
        raise DecodeError, "Invalid data URI" if comma.nil?

        header = uri.slice(0, comma)
        payload = uri.slice(comma + 1, uri.bytesize - comma - 1)
        unless header.end_with?(";base64")
          raise DecodeError, "Only base64 data URIs are supported"
        end

        estimated_bytes = (payload.bytesize * 3) / 4
        if estimated_bytes > max_bytes
          raise DecodeError, "Data URI exceeds maximum size (#{estimated_bytes} > #{max_bytes})"
        end

        decoded = payload.unpack1("m").b
        if decoded.bytesize > max_bytes
          raise DecodeError, "Data URI exceeds maximum size (#{decoded.bytesize} > #{max_bytes})"
        end

        decoded
      end
      private_class_method :decode_data_uri

      def self.decode_images(image_defs, buffers, buffer_views, base_dir, max_buffer_bytes)
        image_defs.map do |img|
          raw =
            if img.key?("bufferView")
              slice_buffer_view(buffers, buffer_views, img["bufferView"])
            elsif img.key?("uri")
              resolve_uri(img["uri"], base_dir, max_buffer_bytes)
            end

          next nil if raw.nil?

          mime = img["mimeType"]
          is_png = mime == "image/png" || (mime.nil? && raw.bytesize >= 8 && raw.byteslice(0, 8) == PngDecoder::SIGNATURE)
          is_png ? PngDecoder.decode_bytes(raw) : nil
        end
      end
      private_class_method :decode_images

      def self.decode_meshes(mesh_defs, buffers, buffer_views, accessors, materials, raw_textures, raw_images)
        result = []

        mesh_defs.each do |mesh|
          mesh_name = mesh["name"]
          primitives = mesh["primitives"] || []

          primitives.each_with_index do |prim, prim_idx|
            mode = prim.fetch("mode", 4)
            next unless mode == 4 # Only TRIANGLES are supported.

            attrs = prim["attributes"] || {}
            pos_idx = attrs["POSITION"]
            raise DecodeError, "Mesh primitive missing POSITION accessor" if pos_idx.nil?

            positions = read_accessor(accessors, buffers, buffer_views, pos_idx, expected_type: "VEC3", expected_component: 5126)
            vertex_count = positions.length / 3

            normals =
              if attrs.key?("NORMAL")
                n = read_accessor(accessors, buffers, buffer_views, attrs["NORMAL"], expected_type: "VEC3", expected_component: 5126)
                raise DecodeError, "NORMAL count does not match POSITION count" unless n.length == positions.length

                n
              end

            uvs =
              if attrs.key?("TEXCOORD_0")
                t = read_accessor(accessors, buffers, buffer_views, attrs["TEXCOORD_0"], expected_type: "VEC2", expected_component: 5126)
                raise DecodeError, "TEXCOORD_0 count does not match POSITION count" unless t.length == vertex_count * 2

                t
              end

            indices =
              if prim.key?("indices")
                read_indices(accessors, buffers, buffer_views, prim["indices"], vertex_count)
              else
                Array.new(vertex_count) { |i| i }
              end

            normals ||= compute_flat_normals(positions, indices)

            vertices = Array.new(vertex_count * Hayabusa::Renderer::MeshData::FLOATS_PER_VERTEX)
            vertex_count.times do |i|
              v = i * 8
              p = i * 3
              vertices[v] = positions[p]
              vertices[v + 1] = positions[p + 1]
              vertices[v + 2] = positions[p + 2]
              vertices[v + 3] = normals[p]
              vertices[v + 4] = normals[p + 1]
              vertices[v + 5] = normals[p + 2]
              if uvs
                u = i * 2
                vertices[v + 6] = uvs[u]
                vertices[v + 7] = uvs[u + 1]
              else
                vertices[v + 6] = 0.0
                vertices[v + 7] = 0.0
              end
            end

            factor, tex_idx = extract_material(prim["material"], materials, raw_textures, raw_images)
            name = primitives.length > 1 ? "#{mesh_name}:#{prim_idx}" : mesh_name

            result << {
              name: name,
              mesh_data: Hayabusa::Renderer::MeshData.new(vertices: vertices, indices: indices),
              base_color_factor: factor,
              base_color_texture_index: tex_idx
            }
          end
        end

        result
      end
      private_class_method :decode_meshes

      def self.extract_material(material_index, materials, raw_textures, raw_images)
        default_factor = [1.0, 1.0, 1.0, 1.0]
        return [default_factor, nil] if material_index.nil?

        mat = fetch_index(materials, material_index, "material")
        pbr = mat["pbrMetallicRoughness"] || {}
        raw_factor = pbr["baseColorFactor"]
        factor =
          if raw_factor.is_a?(Array) && raw_factor.length == 4
            raw_factor.map(&:to_f)
          else
            default_factor
          end

        tex_info = pbr["baseColorTexture"]
        image_index = nil
        if tex_info.is_a?(Hash) && tex_info.key?("index")
          tex = fetch_index(raw_textures, tex_info["index"], "texture")
          if tex.is_a?(Hash) && !tex["source"].nil?
            source_idx = tex["source"]
            fetch_index(raw_images, source_idx, "image")
            image_index = source_idx
          end
        end

        [factor, image_index]
      end
      private_class_method :extract_material

      def self.decode_nodes(node_defs)
        node_defs.map do |node|
          raise DecodeError, "glTF node entry must be an Object" unless node.is_a?(Hash)

          transform =
            if node.key?("matrix")
              matrix = validate_numeric_array(node["matrix"], 16, "matrix")
              Hayabusa::Math::Matrix4.new(matrix)
            else
              t = node.key?("translation") ? validate_numeric_array(node["translation"], 3, "translation") : [0.0, 0.0, 0.0]
              r = node.key?("rotation") ? validate_numeric_array(node["rotation"], 4, "rotation") : [0.0, 0.0, 0.0, 1.0]
              s = node.key?("scale") ? validate_numeric_array(node["scale"], 3, "scale") : [1.0, 1.0, 1.0]
              Hayabusa::Math::Matrix4.from_trs(
                Hayabusa::Math::Vector3.new(t[0], t[1], t[2]),
                Hayabusa::Math::Quaternion.new(r[0], r[1], r[2], r[3]),
                Hayabusa::Math::Vector3.new(s[0], s[1], s[2])
              )
            end

          {
            name: node["name"],
            mesh_index: node["mesh"],
            transform: transform,
            children: node["children"] || []
          }
        end
      end
      private_class_method :decode_nodes

      def self.slice_buffer_view(buffers, buffer_views, index)
        bv = fetch_index(buffer_views, index, "bufferView")
        buf = fetch_index(buffers, bv["buffer"], "buffer")

        offset = bv.fetch("byteOffset", 0)
        length = bv["byteLength"]
        if !offset.is_a?(Integer) || offset < 0 || !length.is_a?(Integer) || length < 0 || offset + length > buf.bytesize
          raise DecodeError, "bufferView #{index} out of bounds"
        end

        buf.byteslice(offset, length)
      end
      private_class_method :slice_buffer_view

      def self.read_indices(accessors, buffers, buffer_views, index, vertex_count)
        acc = fetch_index(accessors, index, "accessor")
        comp_type = acc["componentType"]
        unless INDEX_COMPONENT_TYPES.include?(comp_type)
          raise DecodeError, "Index accessor #{index} unsupported componentType: #{comp_type.inspect} (expected 5121, 5123, or 5125)"
        end

        indices = read_accessor(accessors, buffers, buffer_views, index, expected_type: "SCALAR")
        indices.each do |idx|
          if idx < 0 || idx >= vertex_count
            raise DecodeError, "Mesh index #{idx} out of range (0...#{vertex_count})"
          end
        end
        indices
      end
      private_class_method :read_indices

      def self.read_accessor(accessors, buffers, buffer_views, index, expected_type:, expected_component: nil)
        acc = fetch_index(accessors, index, "accessor")
        if acc.key?("sparse") && !acc["sparse"].nil?
          raise DecodeError, "Accessor #{index} sparse accessors are not supported"
        end

        type = acc["type"]
        raise DecodeError, "Accessor #{index} expected type #{expected_type}, got #{type}" unless type == expected_type

        comp_type = acc["componentType"]
        comp_size = COMPONENT_BYTE_SIZE[comp_type]
        raise DecodeError, "Accessor #{index} unsupported componentType: #{comp_type}" if comp_size.nil?
        if expected_component && comp_type != expected_component
          raise DecodeError, "Accessor #{index} expected componentType #{expected_component}, got #{comp_type}"
        end

        count = acc["count"]
        raise DecodeError, "Accessor #{index} invalid count: #{count}" unless count.is_a?(Integer) && count >= 0

        bv_index = acc["bufferView"]
        raise DecodeError, "Accessor #{index} missing bufferView" if bv_index.nil?

        bv = fetch_index(buffer_views, bv_index, "bufferView")
        view_bytes = slice_buffer_view(buffers, buffer_views, bv_index)
        num_components = TYPE_COUNT.fetch(type)
        element_size = num_components * comp_size
        stride = bv.key?("byteStride") ? bv["byteStride"] : element_size
        unless stride.is_a?(Integer) && stride >= element_size
          raise DecodeError, "Accessor #{index} byteStride (#{stride.inspect}) smaller than element size (#{element_size})"
        end

        base_offset = acc.fetch("byteOffset", 0)
        unless base_offset.is_a?(Integer) && base_offset >= 0
          raise DecodeError, "Accessor #{index} invalid byteOffset: #{base_offset.inspect}"
        end
        if base_offset > view_bytes.bytesize ||
           (count > 0 && base_offset + (count - 1) * stride + element_size > view_bytes.bytesize)
          raise DecodeError, "Accessor #{index} out of bufferView bounds"
        end

        fmt = "#{COMPONENT_UNPACK.fetch(comp_type)}#{num_components}"
        out = Array.new(count * num_components)
        count.times do |i|
          vals = view_bytes.byteslice(base_offset + i * stride, element_size).unpack(fmt)
          base = i * num_components
          num_components.times { |c| out[base + c] = vals[c] }
        end
        out
      end
      private_class_method :read_accessor

      def self.compute_flat_normals(positions, indices)
        normals = Array.new(positions.length, 0.0)
        (0...indices.length).step(3) do |i|
          break if i + 2 >= indices.length

          i0 = indices[i] * 3
          i1 = indices[i + 1] * 3
          i2 = indices[i + 2] * 3

          e1x = positions[i1] - positions[i0]
          e1y = positions[i1 + 1] - positions[i0 + 1]
          e1z = positions[i1 + 2] - positions[i0 + 2]

          e2x = positions[i2] - positions[i0]
          e2y = positions[i2 + 1] - positions[i0 + 1]
          e2z = positions[i2 + 2] - positions[i0 + 2]

          nx = e1y * e2z - e1z * e2y
          ny = e1z * e2x - e1x * e2z
          nz = e1x * e2y - e1y * e2x
          len = ::Math.sqrt(nx * nx + ny * ny + nz * nz)
          if len > 0.0
            nx /= len
            ny /= len
            nz /= len
          end

          [i0, i1, i2].each do |vi|
            normals[vi] = nx
            normals[vi + 1] = ny
            normals[vi + 2] = nz
          end
        end
        normals
      end
      private_class_method :compute_flat_normals

      def self.compute_position_bounds(vertices)
        stride = Hayabusa::Renderer::MeshData::FLOATS_PER_VERTEX
        return [[0.0, 0.0, 0.0], [0.0, 0.0, 0.0]] if vertices.empty?

        min = [vertices[0], vertices[1], vertices[2]]
        max = [vertices[0], vertices[1], vertices[2]]
        (stride...vertices.length).step(stride) do |i|
          3.times do |c|
            v = vertices[i + c]
            min[c] = v if v < min[c]
            max[c] = v if v > max[c]
          end
        end
        [min, max]
      end
      private_class_method :compute_position_bounds

      def self.pad_to_4!(buffer, pad_byte)
        rem = buffer.bytesize % 4
        buffer << (pad_byte * (4 - rem)) if rem != 0
      end
      private_class_method :pad_to_4!
    end
  end
end
