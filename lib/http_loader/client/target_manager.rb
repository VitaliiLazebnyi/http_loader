# typed: strong
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'openssl'
require 'socket'
require 'sorbet-runtime'
require 'uri'
require_relative 'pacing'
require_relative 'proxy_endpoint'

# Primary namespace for the load testing framework.
module HttpLoader
  class Client
    # Manages URI contexts, IPs, proxies, and HTTPS resolution.
    class TargetManager
      extend T::Sig

      # The keyword options passed to Net::HTTP.start (timeouts, resolved address, TLS, proxy, bind address).
      HttpArgs = T.type_alias { T::Hash[Symbol, Object] }
      public_constant :HttpArgs

      # A resolved endpoint: its parsed URI plus the Net::HTTP start options for it.
      class Target < T::Struct
        const :uri, URI::Generic
        const :http_args, HttpArgs
      end

      # The resolved endpoints, one per target URL. A static type, checked by `srb tc`.
      TargetList = T.type_alias { T::Array[Target] }
      private_constant :TargetList

      # The proxies of `--proxy_pool`. A static type, checked by `srb tc`.
      Proxies = T.type_alias { T::Array[ProxyEndpoint] }
      private_constant :Proxies

      # Seconds a connection may stay idle beyond the longest interval between two of its requests before Net::HTTP
      # replaces it. The slack covers a request sent late by a busy reactor.
      KEEP_ALIVE_SLACK = 60.0
      private_constant :KEEP_ALIVE_SLACK

      # Pre-queries native operating system DNS to capture IPv4 IP maps proactively.
      #
      # @param uri [URI::Generic] the formulated host domain specifier
      # @return [String, nil] pure textual Internet protocol network target coordinates
      sig { params(uri: URI::Generic).returns(T.nilable(String)) }
      def self.resolve_ip(uri)
        addresses = T.cast(Addrinfo.getaddrinfo(T.must(uri.host), uri.port, nil, :STREAM), T::Array[Addrinfo])
        address = addresses.find(&:ipv4?) || addresses.first
        T.cast(address&.ip_address, T.nilable(String))
      rescue SocketError
        nil
      end

      # The TLS options of an HTTPS target; none for plain HTTP.
      #
      # @param uri [URI::Generic] the target
      # @param verify_mode [Integer] how to verify the certificate of the target: OpenSSL::SSL::VERIFY_PEER, or
      #   VERIFY_NONE to accept any certificate
      # @return [Hash{Symbol => Object}] the TLS options
      sig { params(uri: URI::Generic, verify_mode: Integer).returns(HttpArgs) }
      def self.secure_opts(uri, verify_mode)
        uri.scheme == 'https' ? { use_ssl: true, verify_mode: verify_mode } : {}
      end

      # The element of a non-empty list for a worker, round-robin.
      #
      # @param list [Array<String>] the list
      # @param client_index [Integer] the worker index
      # @return [String] the worker's element
      sig { params(list: T::Array[String], client_index: Integer).returns(String) }
      def self.round_robin(list, client_index)
        list.fetch(client_index % list.size)
      end

      # Parses the proxy pool and resolves the targets, once, up front.
      #
      # @param config [Config] configuration object from parsing orchestrator
      # @return [void]
      # @raise [ArgumentError] if an entry of `--proxy_pool` or a `--url` is invalid
      sig { params(config: Config).void }
      def initialize(config)
        @config = config
        @proxies = T.let(ProxyEndpoint.pool(config.proxy_pool), Proxies)
        @target_contexts = T.let(build_target_contexts, TargetList)
      end

      # Yields a formatted terminal label classifying protocol usage logic.
      #
      # @return [String] text representation denoting HTTP or HTTPS routing logic
      sig { returns(String) }
      def protocol_label
        count = @config.target_urls.size
        if count > 1
          "MULTIPLE TARGETS (#{count})"
        elsif count == 1
          "EXTERNAL #{T.must(@target_contexts.first).uri.scheme&.upcase}"
        else
          @config.use_https ? 'HTTPS' : 'HTTP'
        end
      end

      # Retrieves specific connection settings distributing nodes evenly using deterministic boundaries.
      #
      # @param client_index [Integer] integer value unique per generated fiber worker
      # @return [Target] the endpoint this worker connects to
      sig { params(client_index: Integer).returns(Target) }
      def context_for(client_index)
        @target_contexts.fetch(client_index % @target_contexts.size)
      end

      # The Net::HTTP start options of a worker: the target's, plus the worker's bind address and proxy.
      #
      # @param client_index [Integer] fiber worker ID enabling round-robin balancing
      # @param args [Hash] the start options of the worker's target
      # @return [Hash] the start options with the worker's bind address and proxy
      sig { params(client_index: Integer, args: HttpArgs).returns(HttpArgs) }
      def http_opts_for(client_index, args)
        args.merge(bind_opts(client_index), proxy_opts(client_index))
      end

      private

      # The bind address of a worker, round-robin over `--bind_ips`; none when the list is empty.
      #
      # @param client_index [Integer] the worker index
      # @return [Hash{Symbol => Object}] the bind option
      sig { params(client_index: Integer).returns(HttpArgs) }
      def bind_opts(client_index)
        ips = @config.bind_ips
        ips.empty? ? {} : { local_host: TargetManager.round_robin(ips, client_index) }
      end

      # The proxy of a worker, round-robin over `--proxy_pool`; none when the pool is empty.
      #
      # @param client_index [Integer] the worker index
      # @return [Hash{Symbol => Object}] the proxy options
      sig { params(client_index: Integer).returns(HttpArgs) }
      def proxy_opts(client_index)
        @proxies.empty? ? {} : @proxies.fetch(client_index % @proxies.size).http_args
      end

      # Resolves every target URL (or the local server when there is none) once, up front.
      #
      # @return [Array<Target>] one resolved endpoint per target URL
      sig { returns(TargetList) }
      def build_target_contexts
        urls = @config.target_urls
        (urls.empty? ? [nil] : urls).map { |url| target(parse_uri(url)) }
      end

      # The resolved endpoint of a URI: its address, read timeout and TLS options, plus the options of every
      # target. With a proxy pool the address is left to the proxy: Net::HTTP would otherwise put the address
      # resolved here, instead of the host name, into the `CONNECT` request of an HTTPS target.
      #
      # @param uri [URI::Generic] the target
      # @return [Target] the endpoint
      sig { params(uri: URI::Generic).returns(Target) }
      def target(uri)
        timeout = @config.read_timeout
        args = T.let({ read_timeout: (timeout if timeout > 0.0), ipaddr: resolved_address(uri) }, HttpArgs)
        Target.new(
          uri: uri,
          http_args: args.merge(session_opts, TargetManager.secure_opts(uri, @config.tls_verify_mode))
        )
      end

      # The address to connect to for a target; none with a proxy pool, where the proxy resolves the host name.
      #
      # @param uri [URI::Generic] the target
      # @return [String, nil] the address
      sig { params(uri: URI::Generic).returns(T.nilable(String)) }
      def resolved_address(uri)
        TargetManager.resolve_ip(uri) if @proxies.empty?
      end

      # The options every connection starts with, whatever its target:
      # - Net::HTTP never retries a request on its own (`max_retries: 0`), so every request the tool counts is sent
      #   once;
      # - it keeps an idle connection open for longer than the longest interval between two requests. Its default
      #   of 2 seconds made it close the connection and open a new one before every ping that came later;
      # - it takes no proxy from the environment (`http_proxy`): the connections go where the flags say, directly
      #   or through `--proxy_pool`.
      #
      # @return [Hash{Symbol => Object}] the options
      sig { returns(HttpArgs) }
      def session_opts
        { max_retries: 0, keep_alive_timeout: keep_alive_timeout, proxy_from_env: false }
      end

      # How long Net::HTTP keeps an idle connection open: the longest interval the jitter can put between two
      # requests (pings, or the requests of a QPS rate), plus KEEP_ALIVE_SLACK.
      #
      # @return [Float] the seconds
      sig { returns(Float) }
      def keep_alive_timeout
        Pacing.longest_interval(@config.request_interval, @config.jitter) + KEEP_ALIVE_SLACK
      end

      # Resolves unmapped domain string patterns against standardized URI protocol libraries.
      #
      # @param url [String, nil] textual endpoint target
      # @return [URI::Generic] instantiated parsed reference object
      sig { params(url: T.nilable(String)).returns(URI::Generic) }
      def parse_uri(url)
        uri =
          if url
            URI(url)
          else
            @config.use_https ? URI('https://localhost:8443') : URI('http://localhost:8080')
          end
        raise(ArgumentError, "Invalid --url (missing host): #{url.inspect}") if uri.host.to_s.empty?

        uri
      end
    end
  end
end
