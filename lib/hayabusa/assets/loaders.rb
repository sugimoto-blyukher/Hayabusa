# frozen_string_literal: true

require_relative "../resource/asset_loader"
require_relative "png_decoder"
require_relative "wav_decoder"
require_relative "gltf_decoder"

module Hayabusa
  module Assets
    # AssetLoader for PNG images. `decode` is worker-safe; `realize` allocates
    # GPU textures on the owner thread when context responds to #create_texture.
    class PngTextureLoader < Hayabusa::Resource::AssetLoader
      def supports?(source, media_type)
        return false unless media_type == :texture
        return true if source.respond_to?(:read)
        return false unless source.is_a?(String)

        raw_png?(source) || File.extname(source).casecmp?(".png")
      end

      def decode(source, options = {})
        opts = extract_options(options, %i[max_width max_height max_pixels])
        if source.is_a?(String) && raw_png?(source)
          PngDecoder.decode_bytes(source, **opts)
        else
          PngDecoder.decode(source, **opts)
        end
      end

      def realize(decoded, context)
        cpu_bytes = decoded.pixels.bytesize
        if context && context.respond_to?(:create_texture)
          texture = context.create_texture(decoded.width, decoded.height, decoded.pixels)
          begin
            gpu_bytes = texture.respond_to?(:gpu_bytes) ? texture.gpu_bytes : cpu_bytes
          rescue StandardError
            begin
              texture.close if texture.respond_to?(:close)
            rescue StandardError
              nil
            end
            raise
          end
          {
            resource: texture,
            cpu_bytes: cpu_bytes,
            gpu_bytes: gpu_bytes,
            release: -> { texture.close if texture.respond_to?(:close) }
          }
        else
          { resource: decoded, cpu_bytes: cpu_bytes, gpu_bytes: 0 }
        end
      end

      private

      def raw_png?(source)
        source.bytesize >= 8 && source.byteslice(0, 8) == PngDecoder::SIGNATURE
      end

      def extract_options(options, allowed_keys)
        return {} unless options.is_a?(Hash)

        options.each_with_object({}) do |(k, v), out|
          out[k] = v if allowed_keys.include?(k)
        end
      end
    end

    # AssetLoader for glTF 2.0 / GLB static models. `decode` is worker-safe;
    # `realize` uploads meshes and embedded/external textures on the owner thread.
    class GltfMeshLoader < Hayabusa::Resource::AssetLoader
      def supports?(source, media_type)
        return false unless media_type == :mesh || media_type == :model
        return false unless source.is_a?(String)

        raw_glb?(source) || %w[.glb .gltf].include?(File.extname(source).downcase)
      end

      def decode(source, options = {})
        opts = extract_options(options, %i[base_dir max_buffer_bytes])
        if raw_glb?(source)
          GltfDecoder.decode_glb_bytes(source, **opts)
        else
          GltfDecoder.decode(source, **opts)
        end
      end

      def realize(decoded, context)
        cpu_bytes = estimate_cpu_bytes(decoded)
        unless context && context.respond_to?(:create_mesh)
          return { resource: decoded, cpu_bytes: cpu_bytes, gpu_bytes: 0 }
        end

        gpu_meshes = []
        gpu_textures = []
        gpu_bytes = 0

        begin
          decoded.meshes.each do |entry|
            mesh = context.create_mesh(entry[:mesh_data])
            gpu_meshes << mesh
            gpu_bytes += mesh.gpu_bytes if mesh.respond_to?(:gpu_bytes)
          end

          if context.respond_to?(:create_texture)
            decoded.textures.each do |img|
              if img.nil?
                gpu_textures << nil
              else
                tex = context.create_texture(img.width, img.height, img.pixels)
                gpu_textures << tex
                gpu_bytes += tex.respond_to?(:gpu_bytes) ? tex.gpu_bytes : img.pixels.bytesize
              end
            end
          end
        rescue StandardError
          close_all(gpu_meshes, raise_on_error: false)
          close_all(gpu_textures, raise_on_error: false)
          raise
        end

        {
          resource: { meshes: gpu_meshes, textures: gpu_textures, model: decoded },
          cpu_bytes: cpu_bytes,
          gpu_bytes: gpu_bytes,
          release: lambda do
            first_error = close_all(gpu_meshes, raise_on_error: false)
            tex_error = close_all(gpu_textures, raise_on_error: false)
            first_error ||= tex_error
            raise first_error if first_error
          end
        }
      end

      private

      def raw_glb?(source)
        source.bytesize >= 4 && source.byteslice(0, 4).unpack1("V") == GltfDecoder::GLB_MAGIC
      end

      def estimate_cpu_bytes(decoded)
        mesh_bytes = decoded.meshes.sum do |entry|
          md = entry[:mesh_data]
          md.vertex_count * Hayabusa::Renderer::MeshData::VERTEX_BYTE_SIZE + md.index_count * 4
        end
        tex_bytes = decoded.textures.sum { |img| img ? img.pixels.bytesize : 0 }
        mesh_bytes + tex_bytes
      end

      def close_all(resources, raise_on_error: true)
        first_error = nil
        resources.each do |res|
          next unless res.respond_to?(:close)

          begin
            res.close
          rescue StandardError => e
            first_error ||= e
          end
        end
        raise first_error if raise_on_error && first_error

        first_error
      end

      def extract_options(options, allowed_keys)
        return {} unless options.is_a?(Hash)

        options.each_with_object({}) do |(k, v), out|
          out[k] = v if allowed_keys.include?(k)
        end
      end
    end

    # AssetLoader for RIFF/WAVE audio clips. `decode` is worker-safe; `realize`
    # creates backend audio buffers when context responds to #create_audio_buffer.
    class WavAudioLoader < Hayabusa::Resource::AssetLoader
      def supports?(source, media_type)
        return false unless media_type == :audio
        return true if source.respond_to?(:read)
        return false unless source.is_a?(String)

        raw_wav?(source) || File.extname(source).casecmp?(".wav")
      end

      def decode(source, options = {})
        opts = extract_options(options, %i[max_bytes])
        if source.is_a?(String) && raw_wav?(source)
          WavDecoder.decode_bytes(source, **opts)
        else
          WavDecoder.decode(source, **opts)
        end
      end

      def realize(decoded, context)
        cpu_bytes = decoded.pcm_bytes.bytesize
        if context && context.respond_to?(:create_audio_buffer)
          buffer = context.create_audio_buffer(decoded)
          {
            resource: buffer,
            cpu_bytes: cpu_bytes,
            gpu_bytes: 0,
            release: -> { buffer.close if buffer.respond_to?(:close) }
          }
        else
          { resource: decoded, cpu_bytes: cpu_bytes, gpu_bytes: 0 }
        end
      end

      private

      def raw_wav?(source)
        source.bytesize >= 12 &&
          source.byteslice(0, 4) == "RIFF".b &&
          source.byteslice(8, 4) == "WAVE".b
      end

      def extract_options(options, allowed_keys)
        return {} unless options.is_a?(Hash)

        options.each_with_object({}) do |(k, v), out|
          out[k] = v if allowed_keys.include?(k)
        end
      end
    end
  end
end
