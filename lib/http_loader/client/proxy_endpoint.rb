# typed: strong
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'sorbet-runtime'
require 'uri'

# Primary namespace for the load testing framework.
module HttpLoader
  class Client
    # An HTTP proxy of `--proxy_pool`, parsed from an entry of the form `[http://][user[:password]@]host[:port]`.
    # The entry is read as a URI (RFC 3986), so a user name or password is percent-decoded and one that contains
    # `@`, `:` or `/` has to be percent-encoded. Only plain HTTP proxies exist for Net::HTTP as the client uses it:
    # any other scheme is refused instead of being spoken to in cleartext HTTP.
    class ProxyEndpoint < T::Struct
      extend T::Sig

      const :host, String
      const :port, Integer
      const :user, T.nilable(String), default: nil
      const :pass, T.nilable(String), default: nil

      # The scheme and `://` of a URI.
      SCHEME = %r{[a-z][a-z0-9+.-]*://}i
      private_constant :SCHEME

      # An entry that names its scheme; any other entry is an `http://` one.
      WITH_SCHEME = /\A#{SCHEME}/
      private_constant :WITH_SCHEME

      # What can be a password in an entry, valid or not: everything between the first colon after the scheme and
      # the last `@`. An error message shows `***` in its place.
      SECRET = /\A((?>#{SCHEME}?)[^:]*):.*@/
      private_constant :SECRET

      # The valid TCP ports.
      PORTS = T.let(1..65_535, T::Range[Integer])
      private_constant :PORTS

      # The problem of an entry that is not a URI at all.
      NOT_A_URI = 'it is not a URI of the form [http://][user[:password]@]host[:port] (percent-encode the special ' \
        'characters of a user name or password, e.g. %40 for @)'
      private_constant :NOT_A_URI

      # Parses every entry of a proxy pool.
      #
      # @param entries [Array<String>] the entries of `--proxy_pool`
      # @return [Array<ProxyEndpoint>] the proxies, in the order of the entries
      # @raise [ArgumentError] if an entry is not a valid HTTP proxy; the message never shows a password
      sig { params(entries: T::Array[String]).returns(T::Array[ProxyEndpoint]) }
      def self.pool(entries)
        entries.map { |entry| parse(entry) }
      end

      # Parses an entry of a proxy pool.
      #
      # @param entry [String] the entry
      # @return [ProxyEndpoint] the proxy
      # @raise [ArgumentError] if the entry is not a valid HTTP proxy; the message never shows a password
      sig { params(entry: String).returns(ProxyEndpoint) }
      def self.parse(entry)
        uri = uri(entry)
        problem = problem(uri)
        raise(invalid(entry, problem)) if problem

        new(host: T.must(uri.hostname), port: T.must(uri.port), user: decoded(uri.user), pass: decoded(uri.password))
      end

      # The Net::HTTP start options of the proxy; the credentials only when the entry has them.
      #
      # @return [Hash{Symbol => Object}] the proxy options
      sig { returns(T::Hash[Symbol, Object]) }
      def http_args
        T.cast(
          { proxy_address: host, proxy_port: port, proxy_user: user, proxy_pass: pass }.compact,
          T::Hash[Symbol, Object]
        )
      end

      # The entry as a URI. The error of the URI parser quotes the whole entry, password included, so it is
      # replaced.
      #
      # @param entry [String] the entry
      # @return [URI::Generic] the URI
      # @raise [ArgumentError] if the entry is not a URI
      sig { params(entry: String).returns(URI::Generic) }
      def self.uri(entry)
        URI.parse(entry.match?(WITH_SCHEME) ? entry : "http://#{entry}")
      rescue URI::Error
        raise(invalid(entry, NOT_A_URI))
      end

      # What keeps a URI from naming an HTTP proxy.
      #
      # @param uri [URI::Generic] the URI of an entry
      # @return [String, nil] the problem, or nil for a valid proxy
      sig { params(uri: URI::Generic).returns(T.nilable(String)) }
      def self.problem(uri)
        scheme = uri.scheme
        return "only HTTP proxies are supported (http://), not #{scheme}://" unless scheme == 'http'
        return 'it has no host' if T.must(uri.hostname).empty?
        return 'its port is not between 1 and 65535' unless PORTS.cover?(uri.port)

        'it has a path, a query or a fragment' if T.must(uri.path).size > 1 || uri.query || uri.fragment
      end

      # The error for an invalid entry, which names the entry with its password masked.
      #
      # @param entry [String] the entry
      # @param problem [String] what is wrong with it
      # @return [ArgumentError] the error
      sig { params(entry: String, problem: String).returns(ArgumentError) }
      def self.invalid(entry, problem)
        ArgumentError.new("Invalid --proxy_pool entry #{entry.sub(SECRET, '\1:***@').inspect}: #{problem}")
      end

      # A percent-decoded user name or password.
      #
      # @param component [String, nil] the user name or password as written in the URI
      # @return [String, nil] the decoded value, or nil when the URI has none
      sig { params(component: T.nilable(String)).returns(T.nilable(String)) }
      def self.decoded(component)
        component && URI.decode_uri_component(component)
      end
      private_class_method :uri, :problem, :invalid, :decoded
    end
  end
end
