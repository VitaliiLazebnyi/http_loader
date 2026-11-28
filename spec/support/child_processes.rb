# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'http_loader/harness'
require 'rbconfig'

# Starts short-lived child processes for the examples of the harness, and waits for their exit.
module ChildProcesses
  extend T::Sig

  # @param code [String] the Ruby program of the child
  # @return [Integer] the pid of a child running it
  sig { params(code: String).returns(Integer) }
  def self.spawn(code)
    Process.spawn(RbConfig.ruby, '-e', code)
  end

  # Collects the exit of a child, waiting for it for up to 15 seconds.
  #
  # @param pid [Integer] the child
  # @param role [Symbol] the role the exit is collected under
  # @return [HttpLoader::Harness::ProcessExit, nil] the exit; nil when the child is still running after the wait
  sig { params(pid: Integer, role: Symbol).returns(T.nilable(HttpLoader::Harness::ProcessExit)) }
  def self.exit_of(pid, role: :client)
    deadline = Time.now + 15.0
    loop do
      ended = HttpLoader::Harness::ProcessExit.collect(role, pid)
      return ended if ended || Time.now > deadline

      sleep(0.01)
    end
  end
end
