# typed: true
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'spec_helper'

RSpec.describe(HttpLoader::Harness::ProcessExit) do
  describe '.collect' do
    it 'asks for the exit of the child without blocking' do
      allow(Process).to(receive(:waitpid2).and_return(nil))
      HttpLoader::Harness::ProcessExit.collect(:client, 5)
      expect(Process).to(have_received(:waitpid2).with(5, Process::WNOHANG))
    end

    it 'reports a child that exited with status 0 as a success, in the words of its status' do
      expect(T.must(ChildProcesses.exit_of(ChildProcesses.spawn('exit(0)'))).serialize)
        .to(match('role' => :client, 'success' => true, 'detail' => /\Apid \d+ exit 0\z/))
    end

    it 'reports a child that exited with another status as a failure' do
      expect(T.must(ChildProcesses.exit_of(ChildProcesses.spawn('exit(3)'))).serialize)
        .to(match('role' => :client, 'success' => false, 'detail' => /\Apid \d+ exit 3\z/))
    end

    it 'keeps the role it is given' do
      expect(T.must(ChildProcesses.exit_of(ChildProcesses.spawn('exit(0)'), role: :server)).role).to(eq(:server))
    end

    context 'with a child that keeps running' do
      let(:pid) { ChildProcesses.spawn('sleep') }

      after do
        Process.kill('KILL', pid)
        ChildProcesses.exit_of(pid)
      end

      it('is nil') { expect(HttpLoader::Harness::ProcessExit.collect(:client, pid).nil?).to(be(true)) }
    end

    it 'reports a child killed by a signal as a failure' do
      pid = ChildProcesses.spawn('sleep')
      Process.kill('KILL', pid)
      expect(T.must(ChildProcesses.exit_of(pid)).serialize)
        .to(match('role' => :client, 'success' => false, 'detail' => /\Apid \d+ SIGKILL \(signal 9\)\z/))
    end

    it 'reports a child that was reaped already as a failure of unknown status' do
      pid = ChildProcesses.spawn('exit(0)')
      Process.wait(pid)
      expect(T.must(HttpLoader::Harness::ProcessExit.collect(:client, pid)).serialize)
        .to(eq('role' => :client, 'success' => false, 'detail' => "pid #{pid} is gone, exit status unknown"))
    end
  end

  describe '#message' do
    let(:role)    { :client }
    let(:success) { true                                                                                               }
    let(:message) { HttpLoader::Harness::ProcessExit.new(role: role, success: success, detail: 'pid 5 exit N').message }

    context 'with a client that exited with status 0' do
      it 'reads as the normal end of the run' do
        expect(message).to(eq('[Harness] Client finished its run (pid 5 exit N).'))
      end
    end

    context 'with a client that exited otherwise' do
      let(:success) { false }

      it('reads as a crash') { expect(message).to(eq("\n[Harness] ⚠️ CLIENT PROCESS DIED (pid 5 exit N)!")) }
    end

    context 'with a server, whatever its status' do
      let(:role) { :server }

      it('reads as a crash') { expect(message).to(eq("\n[Harness] ⚠️ SERVER PROCESS DIED (pid 5 exit N)!")) }
    end
  end
end
