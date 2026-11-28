# typed: strong
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'sorbet-runtime'

# Primary namespace for the load testing framework.
module HttpLoader
  class Harness
    # What the samples of the client's established connections amount to so far, one sample per tick of the
    # harness.
    class ConnectionSamples < T::Struct
      extend T::Sig

      # The highest connection count of any sample.
      prop :peak, Integer, default: 0
      # How many of the latest samples in a row found no connection.
      prop :idle, Integer, default: 0

      # Records a sample.
      #
      # @param connections [Integer] the established connections of the client now
      # @return [void]
      sig { params(connections: Integer).void }
      def record(connections)
        self.peak = [peak, connections].max
        self.idle = connections.zero? ? idle + 1 : 0
      end
    end
  end
end
