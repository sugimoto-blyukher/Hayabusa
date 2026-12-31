# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/hayabusa/network"

class NetworkTest < Minitest::Test
  N = Hayabusa::Network

  def test_tcp_frames_split_and_coalesced
    codec = N::Framing.new(8)
    bytes = ["abc", "", "\xff".b].map { |payload| N::Framing.encode(payload, 8) }.join
    assert_equal [0, 0, 0, 3], bytes.bytes.first(4)
    received = []
    [bytes[0, 2], bytes[2, 3], bytes[5..]].each do |part|
      codec.feed(part) { |data| received << data }
    end
    assert_equal ["abc", "", "\xff".b], received
    codec.finish
    assert_raises(N::ProtocolError) { N::Framing.encode("a" * 9, 8) }
  end

  def test_tcp_exchange_and_disconnect
    server = N::TCP.listen(port: 0)
    client = N::TCP.connect(port: server.port)
    remote = event(server, :accepted).peer
    local = event(client, :connected).peer
    assert_equal "127.0.0.1", remote.address.ip_address
    payload = "\xff".b * 65_536
    local.send_message(payload)
    local.send_message("next")
    assert_equal payload, event(server, :message).data
    assert_equal "next", event(server, :message).data
    remote.send_message("reply")
    assert_equal "reply", event(client, :message).data
    local.disconnect
    assert_equal remote, event(server, :disconnected).peer
    assert_raises(N::Error) { remote.send_message("late") }
  ensure
    client&.close
    server&.close
  end

  def test_tcp_bad_frame_disconnects_only_the_sender
    server = N::TCP.listen(port: 0, max_message: 4)
    [[5].pack("N"), [4].pack("N") + "ab"].each do |bytes|
      TCPSocket.open("127.0.0.1", server.port) do |socket|
        peer = event(server, :accepted).peer
        socket.write(bytes)
        socket.close_write
        failure = event(server, :error)
        assert_instance_of N::ProtocolError, failure.error
        assert_equal peer, event(server, :disconnected).peer
      end
    end
  ensure
    server&.close
  end

  def test_tcp_refusal_is_reported_as_an_event
    server = N::TCP.listen(port: 0)
    port = server.port
    server.close
    client = N::TCP.connect(port: port)
    assert_kind_of SystemCallError, event(client, :error).error
  ensure
    client&.close
    server&.close
  end

  def test_udp_preserves_datagrams_and_replies_after_an_oversized_packet
    server = N::UDP.new(max_message: 4)
    client = N::UDP.new
    destination = ["127.0.0.1", server.port]
    assert_raises(N::ProtocolError) { server.send_message("large", to: destination) }
    client.send_message("large", to: destination)
    assert_instance_of N::ProtocolError, event(server, :error).error
    client.send_message("", to: destination)
    request = event(server, :message)
    assert_equal "", request.data
    server.send_message("pong", to: request.peer)
    assert_equal "pong", event(client, :message).data
  ensure
    client&.close
    server&.close
  end

  def test_bounded_send_queue_and_shutdown_while_receive_queue_is_full
    server = N::TCP.listen(port: 0, queue_limit: 1)
    socket = TCPSocket.new("127.0.0.1", server.port)
    peer = event(server, :accepted).peer
    socket.write([0, 0, 0].pack("N*"))
    wait_until { server.instance_variable_get(:@events).num_waiting.positive? }
    peer.send_message("first")
    assert_raises(N::QueueFull) { peer.send_message("second") }
    server.close
    assert peer.closed?
  ensure
    socket&.close
    server&.close
  end

  private

  def event(endpoint, type)
    result = wait_until { endpoint.poll(limit: 1).first }
    assert_equal type, result.type, result.error&.message
    result
  end

  def wait_until
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3
    loop do
      result = yield
      return result if result
      flunk "network event timed out" if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

      sleep 0.005
    end
  end
end
