# typed: true
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'spec_helper'

RSpec.describe(HttpLoader::Harness::Config) do
  it 'takes the client not to reopen closed connections unless told so' do
    expect(HttpLoader::Harness::Config.new(connections: 1).reopen_closed_connections).to(be(false))
  end

  describe '#validate' do
    it 'accepts a well-formed configuration without raising' do
      expect { ConfigFactory.harness.validate }
        .not_to(raise_error)
    end

    it 'rejects a zero connections count with the exact message' do
      expect { ConfigFactory.harness(connections: 0).validate }
        .to(raise_error(ArgumentError, '--connections_count must be greater than 0 (got 0)'))
    end

    it 'accepts a connections count of 1 (the boundary just above zero)' do
      expect { ConfigFactory.harness(connections: 1).validate }
        .not_to(raise_error)
    end

    it 'rejects a negative target_duration with the exact message' do
      expect { ConfigFactory.harness(target_duration: -1.0).validate }
        .to(raise_error(ArgumentError, '--target_duration must not be negative (got -1.0)'))
    end

    it 'accepts a zero target_duration (the disabled sentinel)' do
      expect { ConfigFactory.harness(target_duration: 0.0).validate }
        .not_to(raise_error)
    end
  end
end
