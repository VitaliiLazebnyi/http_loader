# typed: strict
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'http_loader/client'

# Sends a request the way a connection of the client does: to the first target of a configuration, with the start
# options the target manager gives its first worker.
module RouteProbe
  extend T::Sig

  # @param overrides [Hash{Symbol => Object}] client option values that differ from the CLI defaults
  # @param ipaddr [String, nil] the address to connect to instead of the resolved one of the target
  # @return [void]
  sig { params(overrides: T::Hash[Symbol, Object], ipaddr: T.nilable(String)).void }
  def self.head(overrides, ipaddr: nil)
    manager = HttpLoader::Client::TargetManager.new(ConfigFactory.client(overrides))
    endpoint = manager.context_for(0)
    args = endpoint.http_args.merge({ ipaddr: ipaddr }.compact)
    HttpLoader::Client.start_http(endpoint.uri, manager.http_opts_for(0, args)) { |http| http.head('/') }
  end
end
