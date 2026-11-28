# typed: true
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'spec_helper'

RSpec.describe(HttpLoader::Harness::ConnectionSamples) do
  subject(:samples) { HttpLoader::Harness::ConnectionSamples.new }

  it 'starts without a peak or a sample' do
    expect(samples.serialize).to(eq('peak' => 0, 'idle' => 0))
  end

  describe '#record' do
    it 'keeps the highest connection count' do
      [3, 7, 5].each { |count| samples.record(count) }
      expect(samples.peak).to(eq(7))
    end

    it 'counts the latest samples in a row without a connection' do
      [4, 0, 0].each { |count| samples.record(count) }
      expect(samples.serialize).to(eq('peak' => 4, 'idle' => 2))
    end

    it 'starts that count again after a sample with a connection', :aggregate_failures do
      [0, 0, 1].each { |count| samples.record(count) }
      expect(samples.idle).to(eq(0))
      samples.record(0)
      expect(samples.idle).to(eq(1))
    end
  end
end
