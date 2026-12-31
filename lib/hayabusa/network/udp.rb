# frozen_string_literal: true

module Hayabusa
  module Network
    class UDP < Endpoint
      MAX_DATAGRAM = 65_507

      def initialize(port: 0, host: LOOPBACK, queue_limit: 64, max_message: MAX_DATAGRAM)
        super(queue_limit)
        unless max_message.is_a?(Integer) && max_message.between?(1, MAX_DATAGRAM)
          raise ArgumentError, "invalid maximum datagram size"
        end

        @max_message = max_message
        @outgoing = SizedQueue.new(queue_limit)
        local = address(host, port, Socket::SOCK_DGRAM)
        socket = Socket.new(local.afamily, Socket::SOCK_DGRAM)
        socket.bind(local)
        start(socket)
      rescue StandardError
        socket&.close
        raise
      end

      def send_message(payload, to:)
        raise Error, "UDP endpoint closed" if closed?
        raise ArgumentError, "expected a String" unless payload.is_a?(String)
        raise ProtocolError, "datagram too large" if payload.bytesize > @max_message

        remote = to.is_a?(Addrinfo) ? to : address(*to, Socket::SOCK_DGRAM)
        @outgoing.push([payload.b, remote], true)
        true
      rescue ClosedQueueError
        raise Error, "UDP endpoint closed"
      rescue ThreadError
        raise QueueFull, "UDP send queue is full"
      end

      private

      def run(socket)
        pending = nil
        until closed?
          pending ||= @outgoing.pop(true) unless @outgoing.empty?
          ready = IO.select([socket], pending ? [socket] : nil, nil, 0.01)
          next unless ready

          receive(socket) unless ready[0].empty?
          pending = nil if pending && !ready[1].empty? && transmit(socket, *pending)
        end
      ensure
        @outgoing.close
        @outgoing.clear
      end

      def receive(socket)
        packet = socket.recvfrom_nonblock(65_535, exception: false)
        return if packet == :wait_readable

        data, remote = packet
        if data.bytesize > @max_message
          emit(:error, remote, nil, ProtocolError.new("datagram too large"))
        else
          emit(:message, remote, data)
        end
      rescue Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EHOSTUNREACH, Errno::ENETUNREACH => error
        # An ICMP response may be reported on the next receive, without a sender address.
        emit(:error, nil, nil, error)
      end

      def transmit(socket, data, remote)
        socket.sendmsg_nonblock(data, 0, remote, exception: false) != :wait_writable
      rescue SystemCallError => error
        emit(:error, remote, nil, error)
        true
      end
    end
  end
end
