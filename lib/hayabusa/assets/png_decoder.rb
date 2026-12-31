# frozen_string_literal: true

require "zlib"

module Hayabusa
  module Assets
    # Pure-Ruby PNG decoder/encoder (no native image dependencies).
    # Supports 8-bit non-interlaced Gray, RGB, Indexed (PLTE+tRNS), Gray+Alpha,
    # and RGBA images, decoded into tightly packed RGBA8 BINARY pixel strings.
    class PngDecoder
      DecodedImage = Struct.new(:width, :height, :pixels, :format)

      SIGNATURE = "\x89PNG\r\n\x1A\n".b.freeze
      DEFAULT_MAX_WIDTH = 8192
      DEFAULT_MAX_HEIGHT = 8192
      DEFAULT_MAX_PIXELS = 16_777_216
      DEFAULT_MAX_INPUT_BYTES = 64 * 1024 * 1024
      INFLATE_CHUNK_SIZE = 4096

      CHANNELS_BY_COLOR_TYPE = {
        0 => 1, # Grayscale
        2 => 3, # RGB
        3 => 1, # Indexed (PLTE)
        4 => 2, # Grayscale + Alpha
        6 => 4  # RGBA
      }.freeze

      def self.decode(
        source,
        max_width: DEFAULT_MAX_WIDTH,
        max_height: DEFAULT_MAX_HEIGHT,
        max_pixels: DEFAULT_MAX_PIXELS
      )
        bytes = read_source(source, DEFAULT_MAX_INPUT_BYTES)
        decode_bytes(bytes, max_width: max_width, max_height: max_height, max_pixels: max_pixels)
      end

      def self.decode_bytes(
        bytes,
        max_width: DEFAULT_MAX_WIDTH,
        max_height: DEFAULT_MAX_HEIGHT,
        max_pixels: DEFAULT_MAX_PIXELS
      )
        raise DecodeError, "PNG input must be a String" unless bytes.is_a?(String)

        data = bytes.b
        if data.bytesize < SIGNATURE.bytesize || data.byteslice(0, 8) != SIGNATURE
          raise DecodeError, "Invalid PNG signature"
        end

        header, palette, transparency, idat_chunks = parse_chunks(data, max_width, max_height, max_pixels)
        if idat_chunks.empty?
          raise DecodeError, "PNG missing IDAT chunk"
        end

        bpp = CHANNELS_BY_COLOR_TYPE.fetch(header[:color_type])
        row_bytes = header[:width] * bpp
        expected_size = (row_bytes + 1) * header[:height]

        raw = inflate_bounded(idat_chunks.join, expected_size)
        scanlines = unfilter(raw, header[:width], header[:height], bpp)
        pixels = expand_to_rgba(scanlines, header[:width], header[:height], header[:color_type], palette, transparency)

        DecodedImage.new(header[:width], header[:height], pixels, :rgba8)
      end

      def self.encode_rgba(width, height, rgba_bytes)
        raise ArgumentError, "width must be a positive Integer" unless width.is_a?(Integer) && width > 0
        raise ArgumentError, "height must be a positive Integer" unless height.is_a?(Integer) && height > 0
        raise ArgumentError, "rgba_bytes must be a String" unless rgba_bytes.is_a?(String)

        expected = width * height * 4
        if rgba_bytes.bytesize != expected
          raise ArgumentError, "rgba_bytes length (#{rgba_bytes.bytesize}) must equal #{expected}"
        end

        data = rgba_bytes.b
        row_bytes = width * 4
        raw = String.new(capacity: (row_bytes + 1) * height, encoding: Encoding::BINARY)
        height.times do |y|
          raw << "\x00".b
          raw << data.byteslice(y * row_bytes, row_bytes)
        end

        ihdr = [width, height, 8, 6, 0, 0, 0].pack("NNC5")
        idat = Zlib::Deflate.deflate(raw)

        out = String.new(encoding: Encoding::BINARY)
        out << SIGNATURE
        out << pack_chunk("IHDR", ihdr)
        out << pack_chunk("IDAT", idat)
        out << pack_chunk("IEND", "".b)
        out
      end

      def self.read_source(source, max_bytes)
        if source.is_a?(String)
          raise DecodeError, "PNG file not found: #{source}" unless File.file?(source)

          size = File.size(source)
          if size > max_bytes
            raise DecodeError, "PNG file exceeds maximum size (#{size} > #{max_bytes})"
          end

          File.binread(source)
        elsif source.respond_to?(:read)
          data = source.read(max_bytes + 1)
          raise DecodeError, "PNG stream returned nil" if data.nil?
          if data.bytesize > max_bytes
            raise DecodeError, "PNG stream exceeds maximum size (#{max_bytes})"
          end

          data.b
        else
          raise DecodeError, "Unsupported PNG source: #{source.class}"
        end
      end
      private_class_method :read_source

      def self.parse_chunks(data, max_width, max_height, max_pixels)
        offset = 8
        limit = data.bytesize
        header = nil
        palette = nil
        transparency = nil
        idat_chunks = []
        seen_iend = false

        while offset < limit
          raise DecodeError, "Truncated PNG chunk header" if offset + 8 > limit

          length = data.byteslice(offset, 4).unpack1("N")
          type = data.byteslice(offset + 4, 4)
          data_start = offset + 8
          crc_offset = data_start + length
          raise DecodeError, "Truncated PNG chunk '#{type}'" if crc_offset + 4 > limit

          chunk_data = data.byteslice(data_start, length)
          expected_crc = data.byteslice(crc_offset, 4).unpack1("N")
          actual_crc = Zlib.crc32(type + chunk_data)
          if actual_crc != expected_crc
            raise DecodeError, "CRC mismatch in PNG chunk '#{type}'"
          end

          if header.nil? && type != "IHDR"
            raise DecodeError, "First PNG chunk must be IHDR, got '#{type}'"
          end

          case type
          when "IHDR"
            raise DecodeError, "Duplicate IHDR chunk" unless header.nil?

            header = parse_ihdr(chunk_data, max_width, max_height, max_pixels)
          when "PLTE"
            if length == 0 || (length % 3) != 0 || length > 256 * 3
              raise DecodeError, "Invalid PLTE chunk length: #{length}"
            end

            palette = chunk_data
          when "tRNS"
            transparency = chunk_data
          when "IDAT"
            idat_chunks << chunk_data
          when "IEND"
            raise DecodeError, "Invalid IEND chunk length: #{length}" unless length == 0

            seen_iend = true
            break
          end

          offset = crc_offset + 4
        end

        raise DecodeError, "PNG missing IHDR chunk" if header.nil?
        raise DecodeError, "PNG missing IEND chunk" unless seen_iend
        if header[:color_type] == 3 && palette.nil?
          raise DecodeError, "Indexed PNG missing PLTE chunk"
        end

        [header, palette, transparency, idat_chunks]
      end
      private_class_method :parse_chunks

      def self.parse_ihdr(chunk_data, max_width, max_height, max_pixels)
        raise DecodeError, "Invalid IHDR length: #{chunk_data.bytesize}" unless chunk_data.bytesize == 13

        width, height, bit_depth, color_type, compression, filter, interlace = chunk_data.unpack("NNC5")
        if width == 0 || height == 0
          raise DecodeError, "PNG dimensions must be positive (#{width}x#{height})"
        end
        if width > max_width || height > max_height
          raise DecodeError, "PNG dimensions exceed limit (#{width}x#{height} > #{max_width}x#{max_height})"
        end
        if width * height > max_pixels
          raise DecodeError, "PNG pixel count exceeds limit (#{width * height} > #{max_pixels})"
        end
        unless bit_depth == 8
          raise DecodeError, "Unsupported PNG bit depth: #{bit_depth} (only 8-bit is supported)"
        end
        unless CHANNELS_BY_COLOR_TYPE.key?(color_type)
          raise DecodeError, "Unsupported PNG color type: #{color_type}"
        end
        unless compression == 0 && filter == 0
          raise DecodeError, "Unsupported PNG compression/filter method (#{compression}/#{filter})"
        end
        unless interlace == 0
          raise DecodeError, "Interlaced PNG is not supported (interlace=#{interlace})"
        end

        { width: width, height: height, color_type: color_type }
      end
      private_class_method :parse_ihdr

      # Feeds compressed data in small slices to catch zlib expansion bombs
      # before allocating unbounded memory.
      def self.inflate_bounded(compressed, expected_size)
        inflater = Zlib::Inflate.new
        output = String.new(capacity: expected_size, encoding: Encoding::BINARY)
        offset = 0
        total = compressed.bytesize

        while offset < total
          slice = compressed.byteslice(offset, INFLATE_CHUNK_SIZE)
          offset += slice.bytesize
          chunk = inflater.inflate(slice)
          if output.bytesize + chunk.bytesize > expected_size
            raise DecodeError, "PNG decompressed data exceeds expected size (#{expected_size} bytes)"
          end

          output << chunk
        end

        tail = inflater.finish
        if output.bytesize + tail.bytesize > expected_size
          raise DecodeError, "PNG decompressed data exceeds expected size (#{expected_size} bytes)"
        end
        output << tail

        if output.bytesize != expected_size
          raise DecodeError, "PNG decompressed size mismatch (got #{output.bytesize}, expected #{expected_size})"
        end

        output
      rescue Zlib::Error => e
        raise DecodeError, "PNG zlib inflate failed: #{e.message}"
      ensure
        inflater&.close
      end
      private_class_method :inflate_bounded

      def self.unfilter(raw, width, height, bpp)
        row_bytes = width * bpp
        stride = row_bytes + 1
        unfiltered = String.new("\x00".b * (row_bytes * height), encoding: Encoding::BINARY)

        height.times do |y|
          row_in = y * stride
          filter_type = raw.getbyte(row_in)
          row_out = y * row_bytes
          prev_out = (y - 1) * row_bytes

          case filter_type
          when 0 # None
            row_bytes.times do |x|
              unfiltered.setbyte(row_out + x, raw.getbyte(row_in + 1 + x))
            end
          when 1 # Sub
            row_bytes.times do |x|
              a = x >= bpp ? unfiltered.getbyte(row_out + x - bpp) : 0
              unfiltered.setbyte(row_out + x, (raw.getbyte(row_in + 1 + x) + a) & 0xFF)
            end
          when 2 # Up
            row_bytes.times do |x|
              b = y > 0 ? unfiltered.getbyte(prev_out + x) : 0
              unfiltered.setbyte(row_out + x, (raw.getbyte(row_in + 1 + x) + b) & 0xFF)
            end
          when 3 # Average
            row_bytes.times do |x|
              a = x >= bpp ? unfiltered.getbyte(row_out + x - bpp) : 0
              b = y > 0 ? unfiltered.getbyte(prev_out + x) : 0
              unfiltered.setbyte(row_out + x, (raw.getbyte(row_in + 1 + x) + ((a + b) >> 1)) & 0xFF)
            end
          when 4 # Paeth
            row_bytes.times do |x|
              a = x >= bpp ? unfiltered.getbyte(row_out + x - bpp) : 0
              b = y > 0 ? unfiltered.getbyte(prev_out + x) : 0
              c = (y > 0 && x >= bpp) ? unfiltered.getbyte(prev_out + x - bpp) : 0
              unfiltered.setbyte(row_out + x, (raw.getbyte(row_in + 1 + x) + paeth_predictor(a, b, c)) & 0xFF)
            end
          else
            raise DecodeError, "Unsupported PNG scanline filter type: #{filter_type}"
          end
        end

        unfiltered
      end
      private_class_method :unfilter

      def self.paeth_predictor(a, b, c)
        p = a + b - c
        pa = (p - a).abs
        pb = (p - b).abs
        pc = (p - c).abs
        if pa <= pb && pa <= pc
          a
        elsif pb <= pc
          b
        else
          c
        end
      end
      private_class_method :paeth_predictor

      def self.expand_to_rgba(scanlines, width, height, color_type, palette, transparency)
        return scanlines if color_type == 6

        pixel_count = width * height
        out = String.new("\x00".b * (pixel_count * 4), encoding: Encoding::BINARY)

        case color_type
        when 0 # Grayscale (+ optional 2-byte tRNS transparency key)
          trans_gray = nil
          if transparency
            if transparency.bytesize != 2
              raise DecodeError, "Invalid tRNS chunk length for grayscale PNG: #{transparency.bytesize}"
            end

            trans_gray = transparency.unpack1("n") & 0xFF
          end
          pixel_count.times do |i|
            g = scanlines.getbyte(i)
            o = i * 4
            out.setbyte(o, g)
            out.setbyte(o + 1, g)
            out.setbyte(o + 2, g)
            out.setbyte(o + 3, trans_gray && g == trans_gray ? 0 : 255)
          end
        when 2 # RGB (+ optional 6-byte tRNS transparency key)
          tr = tg = tb = nil
          if transparency
            if transparency.bytesize != 6
              raise DecodeError, "Invalid tRNS chunk length for RGB PNG: #{transparency.bytesize}"
            end

            tr, tg, tb = transparency.unpack("nnn").map { |v| v & 0xFF }
          end
          pixel_count.times do |i|
            s = i * 3
            r = scanlines.getbyte(s)
            g = scanlines.getbyte(s + 1)
            b = scanlines.getbyte(s + 2)
            o = i * 4
            out.setbyte(o, r)
            out.setbyte(o + 1, g)
            out.setbyte(o + 2, b)
            out.setbyte(o + 3, tr && r == tr && g == tg && b == tb ? 0 : 255)
          end
        when 3 # Indexed (PLTE + optional tRNS)
          palette_entries = palette.bytesize / 3
          trns_len = transparency ? transparency.bytesize : 0
          pixel_count.times do |i|
            idx = scanlines.getbyte(i)
            if idx >= palette_entries
              raise DecodeError, "PNG palette index #{idx} out of range (0...#{palette_entries})"
            end

            p = idx * 3
            o = i * 4
            out.setbyte(o, palette.getbyte(p))
            out.setbyte(o + 1, palette.getbyte(p + 1))
            out.setbyte(o + 2, palette.getbyte(p + 2))
            out.setbyte(o + 3, idx < trns_len ? transparency.getbyte(idx) : 255)
          end
        when 4 # Grayscale + Alpha
          pixel_count.times do |i|
            s = i * 2
            g = scanlines.getbyte(s)
            o = i * 4
            out.setbyte(o, g)
            out.setbyte(o + 1, g)
            out.setbyte(o + 2, g)
            out.setbyte(o + 3, scanlines.getbyte(s + 1))
          end
        end

        out
      end
      private_class_method :expand_to_rgba

      def self.pack_chunk(type, payload)
        type_bin = type.b
        crc = Zlib.crc32(type_bin + payload)
        [payload.bytesize].pack("N") + type_bin + payload + [crc].pack("N")
      end
      private_class_method :pack_chunk
    end
  end
end
