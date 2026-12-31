# frozen_string_literal: true

module Hayabusa
  module Audio
    class AudioBuffer
      FORMAT_SPECS = {
        u8: { bytes_per_sample: 1, sdl_format: 0x0008 },
        s16: { bytes_per_sample: 2, sdl_format: 0x8010 },
        s32: { bytes_per_sample: 4, sdl_format: 0x8020 },
        f32: { bytes_per_sample: 4, sdl_format: 0x8120 }
      }.freeze

      MAX_CHANNELS = 8

      attr_reader :format, :channels, :sample_rate, :pcm_bytes

      def self.from_decoded(decoded)
        unless decoded.respond_to?(:format) &&
               decoded.respond_to?(:channels) &&
               decoded.respond_to?(:sample_rate) &&
               decoded.respond_to?(:pcm_bytes)
          raise ArgumentError, "decoded audio must respond to format, channels, sample_rate, and pcm_bytes"
        end

        new(
          format: decoded.format,
          channels: decoded.channels,
          sample_rate: decoded.sample_rate,
          pcm_bytes: decoded.pcm_bytes
        )
      end

      def initialize(format:, channels:, sample_rate:, pcm_bytes:)
        spec = FORMAT_SPECS[format]
        unless spec
          raise ArgumentError, "unsupported audio format: #{format.inspect} (expected one of #{FORMAT_SPECS.keys.join(', ')})"
        end
        unless channels.is_a?(Integer) && channels >= 1 && channels <= MAX_CHANNELS
          raise ArgumentError, "channels must be an integer between 1 and #{MAX_CHANNELS}"
        end
        unless sample_rate.is_a?(Integer) && sample_rate > 0
          raise ArgumentError, "sample_rate must be a positive integer"
        end
        unless pcm_bytes.is_a?(String)
          raise ArgumentError, "pcm_bytes must be a String"
        end

        bytes = pcm_bytes.b.freeze
        frame_bytes = spec[:bytes_per_sample] * channels
        unless (bytes.bytesize % frame_bytes).zero?
          raise ArgumentError, "pcm_bytes size (#{bytes.bytesize}) is not aligned to frame size (#{frame_bytes})"
        end

        @format = format
        @channels = channels
        @sample_rate = sample_rate
        @pcm_bytes = bytes
        @bytes_per_sample = spec[:bytes_per_sample]
        @sdl_format = spec[:sdl_format]
      end

      attr_reader :bytes_per_sample, :sdl_format

      def frame_size
        @bytes_per_sample * @channels
      end

      def frame_count
        @pcm_bytes.bytesize / frame_size
      end

      def duration_seconds
        frame_count.to_f / @sample_rate
      end

      def cpu_bytes
        @pcm_bytes.bytesize
      end
    end
  end
end
