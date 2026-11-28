# typed: true
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

require 'fileutils'
require 'spec_helper'
require 'tmpdir'

RSpec.describe(HttpLoader::Harness::ClientOutput) do
  let(:log_dir) { Dir.mktmpdir('client-output') }

  after { FileUtils.remove_entry(log_dir) }

  it 'is the file the harness redirects the standard output of the client to' do
    expect(HttpLoader::Harness::ClientOutput::FILE).to(eq('client.stdout.log'))
  end

  describe '.all_started?' do
    it 'is false before the client has written anything' do
      expect(HttpLoader::Harness::ClientOutput.all_started?(log_dir)).to(be(false))
    end

    it 'is false while the client has only announced its start' do
      File.write(File.join(log_dir, 'client.stdout.log'), "[Client] Starting 12 EXTERNAL HTTP connections\n")
      expect(HttpLoader::Harness::ClientOutput.all_started?(log_dir)).to(be(false))
    end

    it 'is true once the client has said that every connection has been started' do
      File.write(
        File.join(log_dir, 'client.stdout.log'),
        "[Client] Starting 12 connections\n#{HttpLoader::Client::ALL_STARTED}\n"
      )
      expect(HttpLoader::Harness::ClientOutput.all_started?(log_dir)).to(be(true))
    end

    it 'does not hide errors other than those of reading the file' do
      allow(File).to(receive(:read).and_raise(ArgumentError))
      expect { HttpLoader::Harness::ClientOutput.all_started?(log_dir) }
        .to(raise_error(ArgumentError))
    end
  end
end
