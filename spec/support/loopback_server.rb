# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'ipaddr'
require 'net/http'
require 'rbconfig'
require 'socket'
require 'sorbet-runtime'
require 'tempfile'
require 'uri'

# A small HTTP/1.1 server on the loopback interface, for the examples that need a real target or a real proxy. It
# runs in a process of its own, answers every request with an empty 200 on the same connection, and records which
# TCP connection every request came on, so that an example can tell a reused connection from a reopened one. As a
# proxy, it first forwards the request to the target named by the request line.
class LoopbackServer
  extend T::Sig

  # The IPv4 loopback address (INADDR_LOOPBACK) the server listens on.
  LOOPBACK = T.let(IPAddr.new(Socket::INADDR_LOOPBACK, Socket::AF_INET).to_s, String)
  public_constant :LOOPBACK

  # A request the server received: the number of the TCP connection it came on (counted from 1) and its request line.
  class Request < T::Struct
    const :connection, Integer
    const :line, String
  end

  # The serving side, which runs in the child process: one loop over the listening socket and the open connections.
  class Worker
    extend T::Sig

    # An open connection: its number, and the bytes received on it that are not answered yet.
    class Peer < T::Struct
      const :number, Integer
      const :buffer, String
    end

    # The answer to every request.
    RESPONSE = "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: keep-alive\r\n\r\n"
    private_constant :RESPONSE

    # The end of the head of a request. The requests of the client have no body.
    HEAD_END = "\r\n\r\n"
    private_constant :HEAD_END

    # Sends a request line received by a proxy (`GET http://host:port/path HTTP/1.1`) to its target, directly.
    #
    # @param line [String] the request line
    # @return [void]
    sig { params(line: String).void }
    def self.forward(line)
      verb, target = line.split
      uri = URI(T.must(target))
      # The nil proxy address keeps Net::HTTP from taking a proxy from the environment.
      Net::HTTP.new(T.must(uri.host), uri.port, nil).start { |http| http.send_request(T.must(verb), uri.path) }
    end

    # @param record [String] the file every request is appended to, as `connection<TAB>request line`
    # @param proxy [Boolean] whether to forward every request to the target of its request line
    # @return [void]
    sig { params(record: String, proxy: T::Boolean).void }
    def initialize(record, proxy)
      @record = record
      @proxy = proxy
      @server = T.let(TCPServer.new(LOOPBACK, 0), TCPServer)
      @peers = T.let({}, T::Hash[IO, Peer])
    end

    # Prints the port of the server, then serves until the process is killed.
    #
    # @return [void]
    sig { void }
    def run
      $stdout.puts(@server.local_address.ip_port)
      $stdout.flush
      accepted = 0
      loop do
        ready = T.must(IO.select([@server] + @peers.keys)).fetch(0)
        accepted += 1 if ready.include?(@server)
        ready.each { |io| io.equal?(@server) ? accept(accepted) : receive(io) }
      end
    end

    private

    # @param number [Integer] the number of the connection to accept
    # @return [void]
    sig { params(number: Integer).void }
    def accept(number)
      @peers[@server.accept] = Peer.new(number: number, buffer: +'')
    end

    # Reads what arrived on a connection and answers every complete request; forgets a connection the client closed.
    #
    # @param socket [IO] the connection
    # @return [void]
    sig { params(socket: IO).void }
    def receive(socket)
      peer = @peers.fetch(socket)
      buffer = peer.buffer
      buffer << socket.readpartial(4096)
      answer(socket, peer.number, T.must(buffer.slice!(0, T.must(buffer.index(HEAD_END)) + HEAD_END.size))) while
        buffer.include?(HEAD_END)
    rescue EOFError, SystemCallError
      @peers.delete(socket)
      socket.close
    end

    # Records a request, forwards it when the server is a proxy, and answers it.
    #
    # @param socket [IO] the connection
    # @param number [Integer] the number of the connection
    # @param head [String] the head of the request
    # @return [void]
    sig { params(socket: IO, number: Integer, head: String).void }
    def answer(socket, number, head)
      line = T.must(head.lines.first).strip
      File.write(@record, "#{number}\t#{line}\n", mode: 'a')
      Worker.forward(line) if @proxy
      socket.write(RESPONSE)
    end
  end

  # The program of the child process.
  PROGRAM = 'LoopbackServer::Worker.new(ARGV.fetch(0), ARGV.fetch(1) == "proxy").run'
  private_constant :PROGRAM

  # Starts the server and waits until it listens.
  #
  # @param proxy [Boolean] whether to forward every request to the target of its request line
  # @return [void]
  sig { params(proxy: T::Boolean).void }
  def initialize(proxy: false)
    @record = T.let(Tempfile.new('loopback-server'), Tempfile)
    command = [RbConfig.ruby, '-rsorbet-runtime', "-r#{__FILE__}", '-e', PROGRAM, T.must(@record.path)]
    @child = T.let(IO.popen(command + [proxy ? 'proxy' : 'target']), IO)
    @port = T.let(Integer(@child.gets), Integer)
  end

  # @return [Integer] the port the server listens on
  sig { returns(Integer) }
  attr_reader :port

  # @return [String] the address of the server, as `host:port`
  sig { returns(String) }
  def authority
    "#{LOOPBACK}:#{port}"
  end

  # @return [String] the URL of the server
  sig { returns(String) }
  def url
    "http://#{authority}"
  end

  # @return [Array<Request>] the requests received so far, in the order of their arrival
  sig { returns(T::Array[Request]) }
  def requests
    File.foreach(T.must(@record.path), chomp: true).map do |entry|
      connection, line = entry.split("\t", 2)
      Request.new(connection: Integer(connection), line: line)
    end
  end

  # @return [Array<String>] the request lines received so far
  sig { returns(T::Array[String]) }
  def request_lines
    requests.map(&:line)
  end

  # Stops the server, which closes its connections, and removes its record.
  #
  # @return [void]
  sig { void }
  def stop
    Process.kill('KILL', @child.pid)
    @child.close
    @record.close!
  end
end
