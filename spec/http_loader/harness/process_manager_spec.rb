# typed: true
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'ipaddr'
require 'spec_helper'

RSpec.describe(HttpLoader::Harness::ProcessManager) do
  let(:overrides)   { {} }
  let(:client_args) { [] }
  let(:manager) do
    config = ConfigFactory.harness({ target_urls: ['http://local'], connections: 1 }.merge(overrides), client_args)
    HttpLoader::Harness::ProcessManager.new(config)
  end
  # The pid map a spawn fills in; examples record pids in it directly.
  let(:pids) { manager.instance_variable_get(:@pids) }

  describe '#initialize' do
    it 'keeps the config' do
      expect(manager.instance_variable_get(:@config).connections).to(eq(1))
    end

    it 'starts with no server or client pid recorded' do
      expect([manager.server_pid, manager.client_pid]).to(eq([nil, nil]))
    end

    it 'resolves the log directory to the absolute project logs path' do
      # spec/http_loader/harness -> repo root
      expect(manager.instance_variable_get(:@log_dir)).to(eq(File.expand_path('../../../logs', __dir__)))
    end
  end

  describe '#ended_process' do
    let(:client_exit) { HttpLoader::Harness::ProcessExit.new(role: :client, success: true, detail: 'pid 20 exit 0') }

    before { allow(HttpLoader::Harness::ProcessExit).to(receive(:collect).and_return(nil)) }

    it 'is nil, collecting nothing, when no child was started', :aggregate_failures do
      expect(manager.ended_process.nil?).to(be(true))
      expect(HttpLoader::Harness::ProcessExit).not_to(have_received(:collect))
    end

    it 'is nil while both children are running, and keeps their pids', :aggregate_failures do
      pids.merge!(server: 10, client: 20)
      expect(manager.ended_process.nil?).to(be(true))
      expect([manager.server_pid, manager.client_pid]).to(eq([10, 20]))
    end

    it 'returns the exit of the client and forgets only its pid', :aggregate_failures do
      pids.merge!(server: 10, client: 20)
      allow(HttpLoader::Harness::ProcessExit).to(receive(:collect).with(:client, 20).and_return(client_exit))
      expect(manager.ended_process).to(be(client_exit))
      expect([manager.server_pid, manager.client_pid]).to(eq([10, nil]))
    end

    it 'returns one exit per call when both children exited, collecting each once', :aggregate_failures do
      pids.merge!(server: 10, client: 20)
      server_exit = HttpLoader::Harness::ProcessExit.new(role: :server, success: false, detail: 'pid 10 exit 1')
      allow(HttpLoader::Harness::ProcessExit).to(receive(:collect).and_return(server_exit, client_exit))
      expect(Array.new(3) { manager.ended_process }).to(eq([server_exit, client_exit, nil]))
      expect(HttpLoader::Harness::ProcessExit).to(have_received(:collect).twice)
    end
  end

  describe '#client_started_all?' do
    # The standard output of the client, as the harness redirects it into its log directory.
    let(:output) { File.join(Dir.mktmpdir('process-manager'), 'client.stdout.log') }

    before { manager.instance_variable_set(:@log_dir, File.dirname(output)) }

    after { FileUtils.remove_entry(File.dirname(output)) }

    it 'is false before the client has written anything' do
      expect(manager.client_started_all?).to(be(false))
    end

    it 'is true once the client has said so in the file its standard output goes to' do
      File.write(output, "[Client] Starting 12 connections\n[Client] Every connection has been started.\n")
      expect(manager.client_started_all?).to(be(true))
    end
  end

  describe '.dead?' do
    it 'is false for a nil (not started) pid' do
      expect(HttpLoader::Harness::ProcessManager.dead?(nil)).to(be(false))
    end

    it 'asks ProcessControl about a started pid', :aggregate_failures do
      allow(HttpLoader::Harness::ProcessControl).to(receive(:dead?).with(7).and_return(true))
      expect(HttpLoader::Harness::ProcessManager.dead?(7)).to(be(true))
      expect(HttpLoader::Harness::ProcessControl).to(have_received(:dead?).with(7))
    end
  end

  describe '#spawn_processes' do
    let(:calls) { [] }

    before do
      allow(FileUtils).to(receive(:mkdir_p) { calls << :mkdir })
      allow(HttpLoader::Harness::ErrorTally).to(receive(:clear) { calls << :clear })
      allow(manager).to(receive(:spawn_server) { calls << :server })
      allow(manager).to(receive(:spawn_client) { calls << :client })
      manager.spawn_processes
    end

    it 'creates the log directory before spawning' do
      expect(FileUtils).to(have_received(:mkdir_p).with(manager.instance_variable_get(:@log_dir)))
    end

    it 'empties the client logs of that directory, so that the errors of an earlier run are not counted' do
      expect(HttpLoader::Harness::ErrorTally).to(have_received(:clear).with(manager.instance_variable_get(:@log_dir)))
    end

    it('creates the directory, then empties the logs, then spawns') { expect(calls).to(eq(%i[mkdir clear client])) }

    it('spawns only the client when target URLs are configured') { expect(calls.last(2)).to(eq(%i[clear client])) }

    context 'when no target URLs are configured' do
      let(:overrides) { { target_urls: [] } }

      it('spawns the server before the client') { expect(calls.last(2)).to(eq(%i[server client])) }
    end
  end

  describe '#cleanup' do
    it 'terminates both the server and client pids', :aggregate_failures do
      pids.merge!(server: 10, client: 20)
      allow(HttpLoader::Harness::ProcessControl).to(receive(:terminate))
      manager.cleanup
      expect(HttpLoader::Harness::ProcessControl).to(have_received(:terminate).with(10).ordered)
      expect(HttpLoader::Harness::ProcessControl).to(have_received(:terminate).with(20).ordered)
    end
  end

  describe '#spawn_server' do
    before do
      allow(manager).to(receive_messages(spawn_child: 998, wait_for_server: nil, puts: nil))
      manager.__send__(:spawn_server)
    end

    it 'spawns the plain server subcommand into server.log/server.err' do
      expect(manager).to(have_received(:spawn_child).with(['server'], 'server.log', 'server.err'))
    end

    it('records the server pid') { expect(manager.server_pid).to(eq(998)) }
    it('waits for readiness') { expect(manager).to(have_received(:wait_for_server)) }

    it 'announces the server pid' do
      expect(manager).to(have_received(:puts).with('[Harness] Started server with PID 998'))
    end

    context 'when HTTPS is enabled' do
      let(:overrides) { { use_https: true } }

      it 'appends --https to the server args' do
        expect(manager).to(have_received(:spawn_child).with(%w[server --https], 'server.log', 'server.err'))
      end
    end
  end

  describe '#spawn_client' do
    before do
      allow(manager).to(receive_messages(spawn_child: 999, puts: nil))
      manager.__send__(:spawn_client)
    end

    it 'defaults the client args to the configured connection count when none are given' do
      expect(manager).to(
        have_received(:spawn_child)
                .with(['client', '--connections_count=1'], 'client.stdout.log', 'client.stderr.log')
      )
    end

    it 'announces the client pid' do
      expect(manager).to(have_received(:puts).with('[Harness] Started client with PID 999'))
    end

    context 'with explicit client args' do
      let(:client_args) { ['--verbose'] }

      it 'forwards them verbatim instead of the default' do
        expect(manager).to(
          have_received(:spawn_child)
                    .with(['client', '--verbose'], 'client.stdout.log', 'client.stderr.log')
        )
      end
    end
  end

  describe '#spawn_child' do
    before { allow(Process).to(receive(:spawn).and_return(777)) }

    it 'returns the spawned pid' do
      expect(manager.__send__(:spawn_child, %w[server], 'o.log', 'e.log')).to(eq(777))
    end

    it 'spawns the resolved interpreter and absolute bin path with the args, redirecting both streams' do
      manager.__send__(:spawn_child, %w[server --https], 'o.log', 'e.log')
      log_dir = manager.instance_variable_get(:@log_dir)
      expect(Process).to(
        have_received(:spawn).with(
          Shellwords.join(
            [
              RbConfig.ruby,
              HttpLoader::Harness::ProcessManager::BIN_PATH,
              'server',
              '--https'
            ]
          ),
          out: File.join(log_dir, 'o.log'),
          err: File.join(log_dir, 'e.log')
        )
      )
    end
  end

  describe '#wait_for_server' do
    before do
      allow(HttpLoader::Harness::ProcessManager).to(receive_messages(port_open?: false, dead?: false))
      allow(manager).to(receive(:sleep))
    end

    context 'when the HTTP port is open' do
      before do
        allow(HttpLoader::Harness::ProcessManager).to(receive(:port_open?).and_return(true))
        manager.__send__(:wait_for_server)
      end

      it('probes port 8080') { expect(HttpLoader::Harness::ProcessManager).to(have_received(:port_open?).with(8080)) }
      it('returns before any backoff sleep') { expect(manager).not_to(have_received(:sleep)) }
    end

    context 'when HTTPS is enabled' do
      let(:overrides) { { use_https: true } }

      it 'probes port 8443' do
        allow(HttpLoader::Harness::ProcessManager).to(receive(:port_open?).and_return(true))
        manager.__send__(:wait_for_server)
        expect(HttpLoader::Harness::ProcessManager).to(have_received(:port_open?).with(8443))
      end
    end

    context 'when the server dies before binding' do
      before do
        pids[:server] = 111
        allow(HttpLoader::Harness::ProcessManager).to(receive(:dead?).and_return(true))
      end

      it 'warns' do
        expect { manager.__send__(:wait_for_server) }
          .to(output(/did not become ready/).to_stderr)
      end

      it 'probes the server pid and stops without a backoff sleep', :aggregate_failures do
        expect { manager.__send__(:wait_for_server) }
          .to(output.to_stderr)
        expect(HttpLoader::Harness::ProcessManager).to(have_received(:dead?).with(111).once)
        expect(manager).not_to(have_received(:sleep))
      end
    end

    context 'when the port never opens' do
      before { pids[:server] = 111 }

      it 'warns, naming the port and the timeout' do
        expect { manager.__send__(:wait_for_server) }
          .to(output("[Harness] Warning: server did not become ready on port 8080 within 15.0s.\n").to_stderr)
      end

      it 'polls every 0.1s for 15s', :aggregate_failures do
        expect { manager.__send__(:wait_for_server) }
          .to(output.to_stderr)
        expect(HttpLoader::Harness::ProcessManager).to(have_received(:port_open?).exactly(150).times)
        expect(manager).to(have_received(:sleep).with(0.1).exactly(150).times)
      end
    end
  end

  describe '.port_open?' do
    it 'opens and closes a TCP connection to the IPv4 loopback address and returns true', :aggregate_failures do
      socket = instance_double(TCPSocket, close: nil)
      loopback = satisfy { |host| IPAddr.new(host).loopback? }
      allow(TCPSocket).to(receive(:new).with(loopback, 8080).and_return(socket))
      expect(HttpLoader::Harness::ProcessManager.port_open?(8080)).to(be(true))
      expect(socket).to(have_received(:close))
    end

    it 'returns false when the connection is refused' do
      allow(TCPSocket).to(receive(:new).and_raise(Errno::ECONNREFUSED))
      expect(HttpLoader::Harness::ProcessManager.port_open?(8080)).to(be(false))
    end
  end
end
