# frozen_string_literal: true

module Hayabusa
  module Network
    class Framing
      def self.validate_limit(max_message)
        unless max_message.is_a?(Integer) && max_message.between?(1, 0xffff_ffff)
          raise ArgumentError, "invalid maximum message size"
        end
      end

      def initialize(max_message)
        self.class.validate_limit(max_message)
        @max_message = max_message
        @buffer = +"".b
      end

      def self.encode(payload, max_message)
        raise ArgumentError, "expected a String" unless payload.is_a?(String)
        raise ProtocolError, "message too large" if payload.bytesize > max_message

        [payload.bytesize].pack("N") << payload.b
      end

      def feed(bytes)
        @buffer << bytes
        offset = 0
        while @buffer.bytesize - offset >= 4
          size = @buffer.unpack1("N", offset: offset)
          raise ProtocolError, "message too large" if size > @max_message
          break if @buffer.bytesize - offset < size + 4

          yield @buffer.byteslice(offset + 4, size)
          offset += size + 4
        end
        @buffer = @buffer.byteslice(offset..) if offset.positive?
      end

      def finish
        raise ProtocolError, "incomplete TCP frame" unless @buffer.empty?
      end
    end
  end
end
