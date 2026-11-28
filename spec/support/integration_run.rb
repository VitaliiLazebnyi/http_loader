# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'English'
require 'rbconfig'
require 'shellwords'
require 'socket'
require 'tempfile'

# Runs bin/http_loader as a subprocess for the integration examples and reads what it leaves behind.
module IntegrationRun
  extend T::Sig

  # The executable under test.
  BIN = T.let(File.expand_path('../../bin/http_loader', __dir__), String)
  private_constant :BIN

  # Where the harness and its children write their logs.
  LOG_DIR = T.let(File.expand_path('../../logs', __dir__), String)
  public_constant :LOG_DIR

  # @param argv [Array<String>] the subcommand and its flags
  # @return [Array(String, String, Process::Status)] stdout, stderr and the exit status
  sig { params(argv: T::Array[String]).returns([String, String, Process::Status]) }
  def self.run(argv)
    Tempfile.create('stderr') do |stderr|
      stdout = IO.popen([RbConfig.ruby, BIN, *argv], err: stderr.path, &:read)
      [stdout, File.read(stderr.path), T.let($CHILD_STATUS, Process::Status)]
    end
  end

  # Starts the gem's own test server as an external target and waits until it accepts connections: plain HTTP on
  # port 8080, or HTTPS (with its self-signed certificate) on port 8443.
  #
  # @param https [Boolean] whether to serve HTTPS
  # @return [Integer] the server's pid
  sig { params(https: T::Boolean).returns(Integer) }
  def self.start_server(https: false)
    flags, port = https ? [['--https'], 8443] : [[], 8080]
    command = Shellwords.join([RbConfig.ruby, BIN, 'server'] + flags)
    pid = Process.spawn(command, out: File::NULL, err: File::NULL)
    deadline = Time.now + 15.0
    sleep(0.1) until port_open?(port) || Time.now > deadline
    pid
  end

  # @param port [Integer] a local TCP port
  # @return [Boolean] whether something accepts connections on it
  sig { params(port: Integer).returns(T::Boolean) }
  def self.port_open?(port)
    TCPSocket.new('localhost', port).close
    true
  rescue SystemCallError
    false
  end

  # Reads a client log, polling up to `timeout` for `await` to appear. The client flushes its logs
  # asynchronously as the harness tears it down, so a fixed sleep races the flush onto disk under load;
  # waiting for the expected line makes the assertion deterministic.
  #
  # @param await [String] the text to wait for
  # @param timeout [Float] the longest wait in seconds
  # @param file [String] the log to read: client.log, or client.err for the errors
  # @return [String] the log content (possibly without `await` once the timeout passes)
  sig { params(await: String, timeout: Float, file: String).returns(String) }
  def self.client_log(await:, timeout: 15.0, file: 'client.log')
    path = File.join(LOG_DIR, file)
    deadline = Time.now + timeout
    loop do
      content = File.exist?(path) ? File.read(path) : ''
      return content if content.include?(await) || Time.now >= deadline

      sleep(0.1)
    end
  end
end
