# typed: true
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'spec_helper'

RSpec.describe(HttpLoader::Client::ProxyEndpoint) do
  let(:not_a_uri) do
    'it is not a URI of the form [http://][user[:password]@]host[:port] (percent-encode the special characters ' \
      'of a user name or password, e.g. %40 for @)'
  end
  let(:unsupported) { 'only HTTP proxies are supported (http://), not' }
  # Invalid entries, each with the way an error names it and with its problem.
  let(:rejections) do
    {
      'user:p@ss@proxy.test:8080' => ['user:***@proxy.test:8080', not_a_uri],
      'user:pa/ss@proxy.test:8080' => ['user:***@proxy.test:8080', not_a_uri],
      'http://user:hunter2@proxy.test:abc' => ['http://user:***@proxy.test:abc', not_a_uri],
      'http://u@h:hunter2@proxy.test' => ['http://u@h:***@proxy.test', not_a_uri],
      'http://user@proxy.test:x' => ['http://user@proxy.test:x', not_a_uri],
      'proxy.test:80a80' => ['proxy.test:80a80', not_a_uri],
      'http://' => ['http://', 'it has no host'],
      'http://user:hunter2@' => ['http://user:***@', 'it has no host'],
      ':hunter2@' => [':***@', 'it has no host'],
      'proxy.test:0' => ['proxy.test:0', 'its port is not between 1 and 65535'],
      'u:hunter2@proxy.test:65536' => ['u:***@proxy.test:65536', 'its port is not between 1 and 65535'],
      'http://proxy.test/p' => ['http://proxy.test/p', 'it has a path, a query or a fragment'],
      'http://proxy.test?query' => ['http://proxy.test?query', 'it has a path, a query or a fragment'],
      'http://proxy.test#fragment' => ['http://proxy.test#fragment', 'it has a path, a query or a fragment'],
      'https://u:hunter2@proxy.test:443' => ['https://u:***@proxy.test:443', "#{unsupported} https://"],
      'socks5://proxy.test:1080' => ['socks5://proxy.test:1080', "#{unsupported} socks5://"]
    }
  end

  describe '.parse' do
    it 'takes a bare host as an HTTP proxy on port 80, without credentials' do
      expect(HttpLoader::Client::ProxyEndpoint.parse('proxy.test').serialize)
        .to(eq('host' => 'proxy.test', 'port' => 80))
    end

    it 'takes the host and the port of an entry without a scheme' do
      expect(HttpLoader::Client::ProxyEndpoint.parse('proxy.test:3128').serialize)
        .to(eq('host' => 'proxy.test', 'port' => 3128))
    end

    it 'takes an http:// entry, whatever the case of the scheme' do
      expect(HttpLoader::Client::ProxyEndpoint.parse('HTTP://proxy.test:8080').serialize)
        .to(eq('host' => 'proxy.test', 'port' => 8080))
    end

    it 'takes an entry that ends with a slash' do
      expect(HttpLoader::Client::ProxyEndpoint.parse('http://proxy.test:8080/').serialize)
        .to(eq('host' => 'proxy.test', 'port' => 8080))
    end

    it 'takes the user name and the password' do
      expect(HttpLoader::Client::ProxyEndpoint.parse('http://user:pass@proxy.test:8080').serialize)
        .to(eq('host' => 'proxy.test', 'port' => 8080, 'user' => 'user', 'pass' => 'pass'))
    end

    it 'takes a user name without a password' do
      expect(HttpLoader::Client::ProxyEndpoint.parse('user@proxy.test').serialize)
        .to(eq('host' => 'proxy.test', 'port' => 80, 'user' => 'user'))
    end

    it 'percent-decodes the user name and the password' do
      expect(HttpLoader::Client::ProxyEndpoint.parse('http://us%3Aer:p%40ss%2Fword@proxy.test').serialize)
        .to(eq('host' => 'proxy.test', 'port' => 80, 'user' => 'us:er', 'pass' => 'p@ss/word'))
    end

    it 'takes a bracketed IPv6 address, without its brackets' do
      expect(HttpLoader::Client::ProxyEndpoint.parse("[#{TestAddresses.ipv6(1)}]:3128").serialize)
        .to(eq('host' => TestAddresses.ipv6(1), 'port' => 3128))
    end

    it 'takes the lowest and the highest port' do
      expect(%w[proxy.test:1 proxy.test:65535].map { |entry| HttpLoader::Client::ProxyEndpoint.parse(entry).port })
        .to(eq([1, 65_535]))
    end

    it 'rejects an invalid entry, naming it without its password and saying what is wrong', :aggregate_failures do
      rejections.each do |entry, (shown, problem)|
        expect { HttpLoader::Client::ProxyEndpoint.parse(entry) }
          .to(raise_error(ArgumentError, "Invalid --proxy_pool entry #{shown.inspect}: #{problem}"))
      end
    end

    it 'replaces every error of the URI parser, whose message quotes the entry' do
      allow(URI).to(receive(:parse).and_raise(URI::InvalidComponentError, 'bad component: hunter2'))
      expect { HttpLoader::Client::ProxyEndpoint.parse('u:hunter2@proxy.test') }
        .to(raise_error(ArgumentError, "Invalid --proxy_pool entry \"u:***@proxy.test\": #{not_a_uri}"))
    end

    it 'does not hide other errors' do
      allow(URI).to(receive(:parse).and_raise(IOError))
      expect { HttpLoader::Client::ProxyEndpoint.parse('proxy.test') }
        .to(raise_error(IOError))
    end
  end

  describe '.pool' do
    it 'parses the entries in order' do
      expect(HttpLoader::Client::ProxyEndpoint.pool(%w[a.test b.test:81]).map(&:serialize))
        .to(eq([{ 'host' => 'a.test', 'port' => 80 }, { 'host' => 'b.test', 'port' => 81 }]))
    end

    it 'is empty without entries' do
      expect(HttpLoader::Client::ProxyEndpoint.pool([])).to(eq([]))
    end

    it 'rejects the pool for one invalid entry' do
      expect { HttpLoader::Client::ProxyEndpoint.pool(%w[a.test https://b.test]) }
        .to(raise_error(ArgumentError, "Invalid --proxy_pool entry \"https://b.test\": #{unsupported} https://"))
    end
  end

  describe '#http_args' do
    it 'gives Net::HTTP the address and the port, and no credentials when there are none' do
      expect(HttpLoader::Client::ProxyEndpoint.new(host: 'proxy.test', port: 80).http_args)
        .to(eq(proxy_address: 'proxy.test', proxy_port: 80))
    end

    it 'gives Net::HTTP the credentials' do
      expect(HttpLoader::Client::ProxyEndpoint.new(host: 'proxy.test', port: 81, user: 'u', pass: 'p@ss').http_args)
        .to(eq(proxy_address: 'proxy.test', proxy_port: 81, proxy_user: 'u', proxy_pass: 'p@ss'))
    end
  end
end
