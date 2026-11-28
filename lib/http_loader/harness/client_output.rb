# typed: strong
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'sorbet-runtime'
require_relative '../client/startup'

# Primary namespace for the load testing framework.
module HttpLoader
  class Harness
    # The standard output of the client, which the harness redirects to a file of its log directory.
    module ClientOutput
      extend T::Sig

      # The name of the file.
      FILE = 'client.stdout.log'
      public_constant :FILE

      # Whether the client has started every connection of the run: it says so on its standard output
      # (Client::ALL_STARTED). False while it is still ramping up, or holding connections back for a free slot.
      #
      # @param log_dir [String] the log directory of the harness
      # @return [Boolean] true once the client has reported it
      sig { params(log_dir: String).returns(T::Boolean) }
      def self.all_started?(log_dir)
        File.read(File.join(log_dir, FILE)).include?(Client::ALL_STARTED)
      rescue SystemCallError
        false
      end
    end
  end
end
