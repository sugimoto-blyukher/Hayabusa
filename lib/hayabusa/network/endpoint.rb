# frozen_string_literal: true

module Hayabusa
  module Network
    class Error < StandardError; end
    class ProtocolError < Error; end
    class QueueFull < Error; end

    Event = Struct.new(:type, :peer, :data, :error)

    class Endpoint
      LOOPBACK = "127.0.0.1"
      attr_reader :port

      def poll(limit: 32)
        raise ArgumentError, "limit must be positive" unless limit.is_a?(Integer) && limit.positive?

        events = []
        limit.times do
          event = @events.pop(true)
          break unless event

          events << event
        rescue ThreadError
          break
        end
        events
      end

      def closed?
        @events.closed?
      end

      def close
        # Closing the queue also wakes a producer blocked by receive backpressure.
        @events.close
        @worker.join
        nil
      end

      private

      def initialize(queue_limit)
        @events = SizedQueue.new(queue_limit)
      end

      def address(host, port, type)
        raise ArgumentError, "expected a numeric IP address" unless host.is_a?(String) && !host.empty?
        raise ArgumentError, "invalid port" unless port.is_a?(Integer) && port.between?(0, 65_535)

        # Numeric addresses keep DNS out of the game thread.
        Addrinfo.getaddrinfo(host, port, nil, type, nil, Socket::AI_NUMERICHOST).first
      end

      def start(socket)
        @port = socket.local_address.ip_port
        @worker = Thread.new do
          begin
            run(socket)
          rescue SystemCallError, IOError, Error => error
            emit(:error, nil, nil, error) unless closed?
          ensure
            socket.close unless socket.closed?
            @events.close
          end
        end
      end

      def emit(type, peer, data = nil, error = nil)
        @events.push(Event.new(type, peer, data, error).freeze)
      rescue ClosedQueueError
        # Shutdown interrupted a pending event.
      end
    end
  end
end
