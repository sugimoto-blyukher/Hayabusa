# frozen_string_literal: true

module Hayabusa
  module Assets
    # Pure-Ruby RIFF/WAVE decoder/encoder.
    # Outputs PCM bytes using SDL3-compatible format symbols (:u8, :s16, :s32, :f32).
    # 24-bit signed PCM is losslessly left-aligned into 32-bit signed PCM (:s32).
    class WavDecoder
      DecodedAudio = Struct.new(:format, :channels, :sample_rate, :pcm_bytes, :frame_count)

      DEFAULT_MAX_BYTES = 64 * 1024 * 1024
      HEADER_SLACK_BYTES = 1024 * 1024
      FORMAT_PCM = 1
      FORMAT_IEEE_FLOAT = 3

      def self.decode(source, max_bytes: DEFAULT_MAX_BYTES)
        bytes = read_source(source, max_bytes + HEADER_SLACK_BYTES)
        decode_bytes(bytes, max_bytes: max_bytes)
      end

      def self.decode_bytes(bytes, max_bytes: DEFAULT_MAX_BYTES)
        raise DecodeError, "WAV input must be a String" unless bytes.is_a?(String)

        data = bytes.b
        if data.bytesize < 12 || data.byteslice(0, 4) != "RIFF".b || data.byteslice(8, 4) != "WAVE".b
          raise DecodeError, "Invalid RIFF/WAVE header"
        end

        riff_size = data.byteslice(4, 4).unpack1("V")
        container_end = riff_size + 8
        if container_end < 12 || container_end > data.bytesize
          raise DecodeError, "Invalid RIFF chunk size"
        end

        fmt = nil
        pcm_raw = nil
        offset = 12

        while offset + 8 <= container_end
          chunk_id = data.byteslice(offset, 4)
          chunk_size = data.byteslice(offset + 4, 4).unpack1("V")
          chunk_start = offset + 8
          chunk_end = chunk_start + chunk_size
          if chunk_end > container_end
            raise DecodeError, "Truncated WAV chunk '#{chunk_id}'"
          end

          case chunk_id
          when "fmt "
            fmt = parse_fmt_chunk(data.byteslice(chunk_start, chunk_size))
          when "data"
            if chunk_size > max_bytes
              raise DecodeError, "WAV data chunk exceeds maximum size (#{chunk_size} > #{max_bytes})"
            end

            pcm_raw = data.byteslice(chunk_start, chunk_size)
          end

          # RIFF chunks are word-aligned (2-byte boundary).
          offset = chunk_end + (chunk_size & 1)
        end

        raise DecodeError, "WAV missing 'fmt ' chunk" if fmt.nil?
        raise DecodeError, "WAV missing 'data' chunk" if pcm_raw.nil?

        if (pcm_raw.bytesize % fmt[:block_align]) != 0
          raise DecodeError, "WAV data size (#{pcm_raw.bytesize}) is not aligned to block_align (#{fmt[:block_align]})"
        end

        frame_count = pcm_raw.bytesize / fmt[:block_align]
        pcm_bytes =
          if fmt[:bits_per_sample] == 24
            convert_s24_to_s32(pcm_raw)
          else
            pcm_raw
          end

        DecodedAudio.new(fmt[:format], fmt[:channels], fmt[:sample_rate], pcm_bytes, frame_count)
      end

      def self.encode_pcm16(channels:, sample_rate:, samples:)
        raise ArgumentError, "channels must be a positive Integer" unless channels.is_a?(Integer) && channels > 0
        raise ArgumentError, "sample_rate must be a positive Integer" unless sample_rate.is_a?(Integer) && sample_rate > 0
        raise ArgumentError, "samples must be an Array" unless samples.is_a?(Array)
        if (samples.length % channels) != 0
          raise ArgumentError, "samples length must be a multiple of channels (#{channels})"
        end

        pcm = samples.map { |s| s.to_i.clamp(-32_768, 32_767) }.pack("s<*")
        bits_per_sample = 16
        block_align = channels * 2
        byte_rate = sample_rate * block_align

        fmt_payload = [FORMAT_PCM, channels, sample_rate, byte_rate, block_align, bits_per_sample].pack("vvVVvv")
        riff_size = 4 + (8 + fmt_payload.bytesize) + (8 + pcm.bytesize)

        out = String.new(encoding: Encoding::BINARY)
        out << "RIFF".b << [riff_size].pack("V") << "WAVE".b
        out << "fmt ".b << [fmt_payload.bytesize].pack("V") << fmt_payload
        out << "data".b << [pcm.bytesize].pack("V") << pcm
        out
      end

      def self.read_source(source, max_bytes)
        if source.is_a?(String)
          raise DecodeError, "WAV file not found: #{source}" unless File.file?(source)

          size = File.size(source)
          if size > max_bytes
            raise DecodeError, "WAV file exceeds maximum size (#{size} > #{max_bytes})"
          end

          File.binread(source)
        elsif source.respond_to?(:read)
          data = source.read(max_bytes + 1)
          raise DecodeError, "WAV stream returned nil" if data.nil?
          if data.bytesize > max_bytes
            raise DecodeError, "WAV stream exceeds maximum size (#{max_bytes})"
          end

          data.b
        else
          raise DecodeError, "Unsupported WAV source: #{source.class}"
        end
      end
      private_class_method :read_source

      def self.parse_fmt_chunk(chunk)
        raise DecodeError, "WAV 'fmt ' chunk too short (#{chunk.bytesize} bytes)" if chunk.bytesize < 16

        format_tag, channels, sample_rate, _byte_rate, block_align, bits_per_sample = chunk.unpack("vvVVvv")
        if channels == 0 || sample_rate == 0 || block_align == 0
          raise DecodeError, "Invalid WAV 'fmt ' parameters (channels=#{channels}, rate=#{sample_rate}, block_align=#{block_align})"
        end

        format = resolve_format(format_tag, bits_per_sample)
        expected_align = channels * (bits_per_sample / 8)
        if block_align != expected_align
          raise DecodeError, "WAV block_align (#{block_align}) does not match expected frame size (#{expected_align})"
        end

        {
          format: format,
          channels: channels,
          sample_rate: sample_rate,
          block_align: block_align,
          bits_per_sample: bits_per_sample
        }
      end
      private_class_method :parse_fmt_chunk

      def self.resolve_format(format_tag, bits_per_sample)
        case format_tag
        when FORMAT_PCM
          case bits_per_sample
          when 8 then :u8
          when 16 then :s16
          when 24 then :s32
          when 32 then :s32
          else
            raise DecodeError, "Unsupported PCM bit depth: #{bits_per_sample}"
          end
        when FORMAT_IEEE_FLOAT
          raise DecodeError, "Unsupported IEEE Float bit depth: #{bits_per_sample}" unless bits_per_sample == 32

          :f32
        else
          raise DecodeError, "Unsupported WAV format tag: #{format_tag}"
        end
      end
      private_class_method :resolve_format

      # Left-aligns 24-bit signed little-endian samples into 32-bit signed integers
      # so SDL3 can play them directly as :s32 without amplitude loss.
      def self.convert_s24_to_s32(pcm_s24)
        sample_count = pcm_s24.bytesize / 3
        out = String.new("\x00".b * (sample_count * 4), encoding: Encoding::BINARY)
        sample_count.times do |i|
          src = i * 3
          dst = i * 4
          out.setbyte(dst, 0)
          out.setbyte(dst + 1, pcm_s24.getbyte(src))
          out.setbyte(dst + 2, pcm_s24.getbyte(src + 1))
          out.setbyte(dst + 3, pcm_s24.getbyte(src + 2))
        end
        out
      end
      private_class_method :convert_s24_to_s32
    end
  end
end
