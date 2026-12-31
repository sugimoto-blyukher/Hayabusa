# frozen_string_literal: true

require_relative "../lib/hayabusa/network"

protocol, role, host, port_string = ARGV
unless %w[tcp udp].include?(protocol) && %w[server client].include?(role) && host && port_string
  abort "Usage: ruby examples/phase4_network.rb tcp|udp server|client IP PORT"
end

port = Integer(port_string)
network = Hayabusa::Network
endpoint = if protocol == "tcp"
             role == "server" ? network::TCP.listen(host: host, port: port) : network::TCP.connect(host: host, port: port)
           else
             role == "server" ? network::UDP.new(host: host, port: port) : network::UDP.new
           end

begin
  STDOUT.sync = true
  puts "Listening on port #{endpoint.port}" if role == "server"
  endpoint.send_message("ping", to: [host, port]) if protocol == "udp" && role == "client"
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30 if role == "client"
  loop do
    abort "Timed out" if deadline && Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

    endpoint.poll.each do |event|
      case event.type
      when :connected
        event.peer.send_message("ping")
      when :message
        puts "Received: #{event.data}"
        if role == "server"
          if protocol == "tcp"
            event.peer.send_message("pong")
          else
            endpoint.send_message("pong", to: event.peer)
          end
        else
          exit(event.data == "pong" ? 0 : 1)
        end
      when :error
        abort "Network error: #{event.error.message}"
      end
    end
    sleep 0.01
  end
ensure
  endpoint.close
end
