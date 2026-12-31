# frozen_string_literal: true

module Hayabusa
  module Network
    class TCP < Endpoint
      class Peer
        attr_reader :address

        def initialize(socket, address, max_message, queue_limit)
          @socket = socket
          @address = address
          @max_message = max_message
          @decoder = Framing.new(max_message)
          @outgoing = SizedQueue.new(queue_limit)
          @pending = nil
        end

        def send_message(payload)
          frame = Framing.encode(payload, @max_message)
          @outgoing.push(frame, true)
          true
        rescue ClosedQueueError
          raise Error, "peer disconnected"
        rescue ThreadError
          raise QueueFull, "TCP send queue is full"
        end

        def disconnect
          @outgoing.close
        end

        def closed?
          @outgoing.closed?
        end

        # Only the endpoint worker operates on the socket.
        def close_socket
          disconnect
          @outgoing.clear
          @pending = nil
          @decoder = nil
          @socket.close
        end

        def writable?
          @pending || !@outgoing.empty?
        end

        def write
          @pending ||= @outgoing.pop(true)
          written = @socket.write_nonblock(@pending, exception: false)
          return if written == :wait_writable

          @pending = written == @pending.bytesize ? nil : @pending.byteslice(written..)
        end

        def read(&block)
          data = @socket.read_nonblock(16_384, exception: false)
          return if data == :wait_readable
          if data.nil?
            @decoder.finish
            disconnect
          else
            @decoder.feed(data, &block)
          end
        end
      end

      def self.listen(port:, host: LOOPBACK, **options)
        new(host, port, true, **options)
      end

      def self.connect(port:, host: LOOPBACK, **options)
        new(host, port, false, **options)
      end

      private

      def initialize(host, port, server, max_message: 1_048_576, queue_limit: 64, timeout: 5.0, max_peers: 16)
        super(queue_limit)
        Framing.validate_limit(max_message)
        raise ArgumentError, "invalid timeout" unless timeout.is_a?(Numeric) && timeout.finite? && timeout.positive?
        raise ArgumentError, "invalid peer limit" unless max_peers.is_a?(Integer) && max_peers.positive?

        @server = server
        @max_peers = max_peers
        @timeout = timeout
        @max_message = max_message
        @queue_limit = queue_limit
        @peers = {}
        @address = address(host, port, Socket::SOCK_STREAM)
        socket = Socket.new(@address.afamily, Socket::SOCK_STREAM)
        if server
          socket.bind(@address)
          socket.listen(max_peers)
        else
          raise ArgumentError, "invalid destination port" if port.zero?

          socket.bind(address(@address.ipv6? ? "::" : "0.0.0.0", 0, Socket::SOCK_STREAM))
        end
        start(socket)
      rescue StandardError
        socket&.close
        raise
      end

      def run(socket)
        if @server
          listener = socket
        else
          return unless connect_socket(socket)

          register(socket, @address, :connected)
        end

        until closed? || (!@server && @peers.empty?)
          readers = @peers.keys
          readers << listener if listener
          writers = @peers.select { |_io, peer| peer.writable? }.keys
          ready = IO.select(readers, writers, nil, 0.01)
          @peers.each do |io, peer|
            service(io, peer, ready)
          end
          accept_peer(listener) if listener && ready && ready[0].include?(listener)
        end
      ensure
        @peers.each_value(&:close_socket)
        @peers.clear
      end

      def connect_socket(socket)
        return true unless socket.connect_nonblock(@address, exception: false) == :wait_writable

        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + @timeout
        until closed?
          raise Error, "TCP connection timed out" if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
          next unless IO.select(nil, [socket], [socket], 0.01)

          error = socket.getsockopt(Socket::SOL_SOCKET, Socket::SO_ERROR).int
          raise SystemCallError.new("connect", error) unless error.zero?

          return true
        end
        false
      end

      def accept_peer(listener)
        accepted = listener.accept_nonblock(exception: false)
        return if accepted == :wait_readable

        socket, remote = accepted
        if @peers.size >= @max_peers
          socket.close
          emit(:error, nil, nil, Error.new("TCP peer limit reached"))
        else
          register(socket, remote, :accepted)
        end
      end

      def register(socket, remote, type)
        peer = Peer.new(socket, remote, @max_message, @queue_limit)
        @peers[socket] = peer
        emit(type, peer)
      end

      def service(socket, peer, ready)
        unless peer.closed? || !ready
          peer.read { |payload| emit(:message, peer, payload) } if ready[0].include?(socket)
          peer.write if !peer.closed? && ready[1].include?(socket)
        end
      rescue SystemCallError, IOError, ProtocolError => error
        emit(:error, peer, nil, error)
        peer.disconnect
      ensure
        if peer.closed?
          @peers.delete(socket)
          peer.close_socket
          emit(:disconnected, peer)
        end
      end
    end
  end
end
