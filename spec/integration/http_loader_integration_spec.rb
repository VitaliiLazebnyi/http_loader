# typed: true
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'fileutils'
require 'json'
require 'spec_helper'

RSpec.describe(HttpLoader, type: :integration) do
  let(:telemetry_file) { File.join(IntegrationRun::LOG_DIR, 'telemetry.json') }

  before do
    FileUtils.mkdir_p(IntegrationRun::LOG_DIR)
    FileUtils.rm_f(
      %w[client.log client.err server.log telemetry.json].map do |name|
        File.join(IntegrationRun::LOG_DIR, name)
      end
    )
  end

  after do
    system('pkill', '-9', '-f', 'http_loader server')
    system('pkill', '-9', '-f', 'http_loader client')
  end

  describe 'Mode 1: Fundamental HTTP Plaintext Mode' do
    it 'spawns HTTP Server and Client natively mapping successfully', :aggregate_failures do
      out, _err, status = IntegrationRun.run(%w[harness --connections_count=2 --target_duration=3.0 --verbose])
      expect(status.exitstatus).to(eq(0))
      expect(out.include?('Starting test with 2 connections to **HTTP**')).to(be(true))
      expect(IntegrationRun.client_log(await: 'Starting 2 HTTP connections').include?('Starting 2 HTTP')).to(be(true))
    end
  end

  describe 'Mode 2: Encrypted HTTPS TLS Architecture' do
    it 'bootstraps secure contexts actively avoiding TLS handshaking drops seamlessly', :aggregate_failures do
      out, _err, status = IntegrationRun.run(
        %w[
          harness
          --connections_count=2
          --target_duration=6.0
          --reopen_closed_connections
          --reopen_interval=0.5
          --https
          --verbose
        ]
      )
      expect(status.exitstatus).to(eq(0))
      expect(out).to(match(/to \*\*HTTPS\*\*.*Target duration mathematically reached/m))
      expect(IntegrationRun.client_log(await: 'Starting 2 HTTPS connections').include?('Starting 2 HTTPS')).to(be(true))
    end
  end

  describe 'Mode 3: QPS Payload Active Simulation' do
    it 'maps rhythmic GET payloads cleanly across active tunnels', :aggregate_failures do
      args = %w[harness --connections_count=2 --target_duration=3.0 --qps_per_connection=5 --no-ping --verbose]
      _out, _err, status = IntegrationRun.run(args)
      expect(status.exitstatus).to(eq(0))
      expect(IntegrationRun.client_log(await: 'Starting 2 HTTP connections').include?('Starting 2 HTTP')).to(be(true))
    end
  end

  describe 'Mode 4: Resilience Slowloris Thread Simulator' do
    it 'allocates and drops byte gap writes elegantly securely', :aggregate_failures do
      args = %w[harness --connections_count=2 --target_duration=3.0 --slowloris_delay=0.1 --verbose]
      _out, _err, status = IntegrationRun.run(args)
      expect(status.exitstatus).to(eq(0))
      expect(IntegrationRun.client_log(await: 'Starting 2 HTTP connections').include?('Starting 2 HTTP')).to(be(true))
    end
  end

  describe 'Mode 5: External Target Mapping Logs' do
    before { IntegrationRun.start_server }

    it 'targets an external URL and exports JSON telemetry (against a local server, no network)', :aggregate_failures do
      out, _err, status = IntegrationRun.run(
        %w[
          harness
          --connections_count=2
          --target_duration=2.0
          --url=http://localhost:8080
          --export_json=logs/telemetry.json
          --verbose
        ]
      )
      expect([status.exitstatus, out.include?('**EXTERNAL URL**')]).to(eq([0, true]))
      expect(JSON.parse(File.read(telemetry_file)).keys).to(
        contain_exactly(
          'peak_connections',
          'test_duration_seconds',
          'errors'
        )
      )
    end
  end

  describe 'External target: connections that all close at once and reopen' do
    before { IntegrationRun.start_server }

    it 'keeps running while the client has no connection, until the target duration', :aggregate_failures do
      out, _err, status = IntegrationRun.run(
        %w[
          harness
          --connections_count=2
          --url=http://localhost:8080
          --http_loader_timeout=1.0
          --reopen_closed_connections
          --reopen_interval=5.0
          --jitter=0
          --target_duration=11.0
        ]
      )
      expect(status.exitstatus).to(eq(0))
      expect(out.include?('EXTERNAL SERVER DISCONNECTED')).to(be(false))
      expect(out.include?('Target duration mathematically reached')).to(be(true))
    end
  end

  describe 'External target: a client that finishes its run' do
    before { IntegrationRun.start_server }

    it 'ends the run, reporting the exit of the client as its normal end', :aggregate_failures do
      out, _err, status = IntegrationRun.run(
        %w[
          harness
          --connections_count=2
          --url=http://localhost:8080
          --http_loader_timeout=1.0
          --jitter=0
          --target_duration=30.0
        ]
      )
      expect(status.exitstatus).to(eq(0))
      expect(out).to(match(/^\[Harness\] Client finished its run \(pid \d+ exit 0\)\.$/))
      expect(out.include?('PROCESS DIED')).to(be(false))
    end
  end

  describe 'External HTTPS target with a certificate that cannot be verified' do
    let(:client_flags) { %w[client --connections_count=1 --url=https://localhost:8443 --http_loader_timeout=1.0] }

    before { IntegrationRun.start_server(https: true) }

    it 'refuses the connection, pointing to --insecure', :aggregate_failures do
      _out, _err, status = IntegrationRun.run(client_flags + ['--verbose'])
      expect(status.exitstatus).to(eq(0))
      expect(IntegrationRun.client_log(await: '--insecure', file: 'client.err'))
        .to(match(/ERROR_OTHER: .*certificate verify failed.*--insecure skips certificate verification/))
      expect(IntegrationRun.client_log(await: 'Starting 1').include?('Connection established')).to(be(false))
    end

    it 'connects with --insecure' do
      IntegrationRun.run(client_flags + ['--insecure', '--verbose'])
      expect(IntegrationRun.client_log(await: 'Connection established').include?('Connection established')).to(be(true))
    end
  end

  describe 'External target: short-lived connections opened over a ramp-up (BUG-NET-006)' do
    let(:target) { LoopbackServer.new }

    after { target.stop }

    # The connections last 3 seconds and start 8 seconds apart, so the client has none for several samples.
    it 'keeps running between two connections, until the client has finished', :aggregate_failures do
      out, _err, status = IntegrationRun.run(
        [
          'harness',
          '--connections_count=2',
          "--url=#{target.url}",
          '--ramp_up=16',
          '--http_loader_timeout=3.0',
          '--no-ping',
          '--jitter=0',
          '--target_duration=40.0'
        ]
      )
      expect(status.exitstatus).to(eq(0))
      expect(out.include?('EXTERNAL SERVER DISCONNECTED')).to(be(false))
      expect(out).to(match(/^\[Harness\] Client finished its run \(pid \d+ exit 0\)\.$/))
      expect(target.request_lines).to(eq(['GET / HTTP/1.1'] * 2))
    end
  end

  describe 'An invalid proxy pool (BUG-CLI-006)' do
    let(:flags) { %w[--connections_count=1 --url=http://localhost:8080 --proxy_pool=u:hunter2@proxy.test,http://] }
    let(:error) { "Configuration Error: Invalid --proxy_pool entry \"http://\": it has no host\n" }

    it 'stops the client before it connects, with exit status 1 and a message', :aggregate_failures do
      out, err, status = IntegrationRun.run(['client'] + flags)
      expect([out, err, status.exitstatus]).to(eq(['', error, 1]))
      expect(File.exist?(File.join(IntegrationRun::LOG_DIR, 'client.err'))).to(be(false))
    end

    it 'stops the harness before it starts a client, with exit status 1 and a message' do
      out, err, status = IntegrationRun.run(['harness'] + flags)
      expect([out, err, status.exitstatus]).to(eq(['', error, 1]))
    end

    it 'never shows the password of the entry it names' do
      _out, err, = IntegrationRun.run(['client', '--proxy_pool=u:hunter2@proxy.test:0'])
      expect(err.strip)
        .to(eq(
              'Configuration Error: Invalid --proxy_pool entry "u:***@proxy.test:0": its port is not between ' \
                '1 and 65535'
            ))
    end
  end

  describe 'Pings further apart than the idle timeout of Net::HTTP (BUG-NET-004)' do
    let(:target) { LoopbackServer.new }

    after { target.stop }

    it 'sends every ping on the connection the client opened', :aggregate_failures do
      IntegrationRun.run(
        [
          'client',
          '--connections_count=1',
          "--url=#{target.url}",
          '--ping_period=2.5',
          '--jitter=0',
          '--http_loader_timeout=6.0'
        ]
      )
      expect(target.request_lines.count { |line| line.start_with?('HEAD') }).to(be >= 2)
      expect(target.requests.to_set(&:connection)).to(eq(Set[1]))
    end
  end

  describe 'A proxy pool (BUG-CLI-005)' do
    let(:target)  { LoopbackServer.new                               }
    let(:proxies) { Array.new(2) { LoopbackServer.new(proxy: true) } }

    after { [target, *proxies].each(&:stop) }

    it 'sends the connections through the proxies in turn, and none directly', :aggregate_failures do
      IntegrationRun.run(
        [
          'client',
          '--connections_count=4',
          "--url=#{target.url}",
          "--proxy_pool=#{proxies.map(&:authority).join(',')}",
          '--no-ping',
          '--jitter=0',
          '--http_loader_timeout=1.0'
        ]
      )
      through_proxy = "GET #{target.url}/ HTTP/1.1"
      expect(proxies.map(&:request_lines)).to(eq([[through_proxy, through_proxy], [through_proxy, through_proxy]]))
      expect(target.request_lines).to(eq(['GET / HTTP/1.1'] * 4))
    end
  end

  describe 'Errors a previous run left in the client logs (BUG-NET-005)' do
    let(:stale_errors) { "ERROR_EMFILE: stale\n" * 3 }

    before do
      %w[client.log client.err].each { |name| File.write(File.join(IntegrationRun::LOG_DIR, name), stale_errors) }
    end

    it 'are not counted for this run', :aggregate_failures do
      out, _err, status = IntegrationRun.run(
        %w[harness --connections_count=2 --target_duration=3.0 --export_json=logs/telemetry.json]
      )
      expect(status.exitstatus).to(eq(0))
      expect(out.include?('BOTTLENECK ACTIVE')).to(be(false))
      expect(JSON.parse(File.read(telemetry_file)).fetch('errors'))
        .to(eq('emfile' => 0, 'eaddrnotavail' => 0, 'thread_limit' => 0))
    end
  end

  describe 'CLI validation (REQ-CLI-023)' do
    it 'fast-fails with a Configuration Error on connections_count=0 instead of deadlocking', :aggregate_failures do
      _out, err, status = IntegrationRun.run(%w[client --connections_count=0])
      expect(status.exitstatus).to(eq(1))
      expect(err.include?('Configuration Error')).to(be(true))
    end

    it 'fast-fails on a non-numeric flag value', :aggregate_failures do
      _out, err, status = IntegrationRun.run(%w[client --connections_count=abc])
      expect(status.exitstatus).to(eq(1))
      expect(err.include?('Configuration Error')).to(be(true))
    end

    it 'fast-fails on a malformed target URL', :aggregate_failures do
      _out, err, status = IntegrationRun.run(['client', '--connections_count=1', '--url=http://bad host/'])
      expect(status.exitstatus).to(eq(1))
      expect(err.include?('Configuration Error')).to(be(true))
    end
  end
end
