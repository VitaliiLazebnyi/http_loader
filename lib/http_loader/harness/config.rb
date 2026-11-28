# typed: strong
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'sorbet-runtime'
require_relative '../client/proxy_endpoint'

# Primary namespace for the load testing framework.
module HttpLoader
  # Harness orchestrates the entire load testing lifecycle seamlessly and securely.
  class Harness
    # Config parameters for Harness manager execution natively validated structurally via Sorbet.
    class Config < T::Struct
      extend T::Sig

      const :connections, Integer
      const :target_urls, T::Array[String], default: []
      const :use_https, T::Boolean, default: false
      const :client_args, T::Array[String], default: []
      const :export_json, T.nilable(String), default: nil
      const :target_duration, Float, default: 0.0
      # Whether the client reopens the connections that close (`--reopen_closed_connections`).
      const :reopen_closed_connections, T::Boolean, default: false
      # The entries of `--proxy_pool`, which the client uses; the harness only checks them before it starts
      # anything.
      const :proxy_pool, T::Array[String], default: []

      # Enforces REQ-CLI-023 numeric bounds for the orchestrator and checks the proxy pool, raising ArgumentError
      # so the CLI entrypoint renders a clean "Configuration Error".
      #
      # @raise [ArgumentError] if connections or target_duration are out of bounds, or a proxy entry is invalid
      # @return [void]
      sig { void }
      def validate
        unless connections.positive?
          raise(ArgumentError, "--connections_count must be greater than 0 (got #{connections})")
        end
        raise(ArgumentError, "--target_duration must not be negative (got #{target_duration})") if target_duration < 0.0

        Client::ProxyEndpoint.pool(proxy_pool)
      end
    end
  end
end
