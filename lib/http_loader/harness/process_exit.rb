# typed: strong
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'sorbet-runtime'

# Primary namespace for the load testing framework.
module HttpLoader
  class Harness
    # The exit of a child process of the harness: which child it was, and how it ended.
    class ProcessExit < T::Struct
      extend T::Sig

      # The child: :server or :client.
      const :role, Symbol
      # Whether the child exited with status 0.
      const :success, T::Boolean
      # The exit as `Process::Status#to_s` words it, e.g. "pid 123 exit 1" or "pid 123 SIGKILL (signal 9)".
      const :detail, String

      # Collects the exit status of a child without blocking, reaping the child when it has exited.
      #
      # @param role [Symbol] the child: :server or :client
      # @param pid [Integer] its process id
      # @return [ProcessExit, nil] the exit, or nil while the child is running
      sig { params(role: Symbol, pid: Integer).returns(T.nilable(ProcessExit)) }
      def self.collect(role, pid)
        status = Process.waitpid2(pid, Process::WNOHANG)&.last
        new(role: role, success: status.success? == true, detail: status.to_s) if status
      rescue Errno::ECHILD
        new(role: role, success: false, detail: "pid #{pid} is gone, exit status unknown")
      end

      # What the harness prints for the exit. A client that exits with status 0 ran every connection to its end,
      # which is the normal end of a run; a server never exits by itself, and any other client exit is a crash.
      #
      # @return [String] the message
      sig { returns(String) }
      def message
        return "[Harness] Client finished its run (#{detail})." if role == :client && success

        "\n[Harness] ⚠️ #{role.upcase} PROCESS DIED (#{detail})!"
      end
    end
  end
end
