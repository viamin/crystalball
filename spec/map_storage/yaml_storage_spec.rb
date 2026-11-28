# frozen_string_literal: true

require 'spec_helper'

describe Crystalball::MapStorage::YAMLStorage do
  subject { described_class.new(path) }

  let(:path) { Pathname('map.yml') }

  def allow_path_exists(bool)
    allow(path).to receive(:exist?).with(no_args).and_return(bool)
  end

  describe '.load' do
    subject(:map) { described_class.load(path) }

    it 'safely loads a map written by YAMLStorage with modern Psych' do
      Dir.mktmpdir do |directory|
        generated_path = Pathname(directory).join('crystalball_data.yml')
        storage = described_class.new(generated_path)

        storage.dump(type: 'Crystalball::ExecutionMap', commit: '123')
        storage.dump('UID1' => %w[1 2 3])

        loaded_map = described_class.load(generated_path)
        expect(loaded_map).to be_a(Crystalball::ExecutionMap)
        expect(loaded_map.commit).to eq('123')
        expect(loaded_map.example_groups).to eq('UID1' => %w[1 2 3])
      end
    end

    it 'loads yaml metadata and example_groups from file if it exists' do
      allow_path_exists true
      allow(path).to receive(:read).with(no_args).and_return({commit: '123', type: 'Crystalball::ExecutionMap'}.to_yaml + {'UID1' => %w[1 2 3]}.to_yaml + {'UID100' => %w[a b c]}.to_yaml)
      expect(map).to be_a Crystalball::ExecutionMap
      expect(map.example_groups).to eq('UID1' => %w[1 2 3], 'UID100' => %w[a b c])
      expect(map.commit).to eq '123'
    end

    it 'does not construct an arbitrary class named by artifact metadata' do
      payload = stub_const('PayloadMap', Class.new do
        def initialize(**); end
      end)
      allow_path_exists true
      allow(path).to receive(:read).and_return({commit: '123', type: 'PayloadMap'}.to_yaml + {}.to_yaml)
      expect(payload).not_to receive(:new)
      expect { map }.to raise_error(ArgumentError, 'Unsupported execution map type')
    end

    it 'accepts a custom map class only when explicitly supplied by trusted caller code' do
      custom = stub_const('TrustedExecutionMap', Class.new(Crystalball::ExecutionMap))
      allow_path_exists true
      allow(path).to receive(:read).and_return({commit: '123', type: custom.name}.to_yaml + {}.to_yaml)
      expect(described_class.load(path, map_class: custom)).to be_a(custom)
    end

    context 'when path is a directory' do
      let(:path) { instance_double('Pathname', directory?: true) }
      let(:file1) { instance_double('Pathname', file?: true, exist?: true, read: file_content1) }
      let(:file_content1) do
        {commit: '123', type: 'Crystalball::ExecutionMap'}.to_yaml + {'UID1' => %w[1 2 3]}.to_yaml
      end
      let(:file2) { instance_double('Pathname', file?: true, exist?: true, read: file_content2) }
      let(:file_content2) do
        {commit: '123', type: 'Crystalball::ExecutionMap'}.to_yaml + {'UID100' => %w[a b c]}.to_yaml
      end
      let(:subdir) { instance_double('Pathname', directory?: true, file?: false) }

      before do
        allow_path_exists true
        allow(path).to receive(:each_child).and_return [file1, file2, subdir]
      end

      it 'load every file in directory' do
        expect(map).to be_a Crystalball::ExecutionMap
        expect(map.example_groups).to eq('UID1' => %w[1 2 3], 'UID100' => %w[a b c])
        expect(map.commit).to eq '123'
      end

      context 'when one file has no example groups' do
        let(:file_content2) { {commit: '123', type: 'Crystalball::ExecutionMap'}.to_yaml }

        it 'ignores that file' do
          expect(map.example_groups).to eq('UID1' => %w[1 2 3])
        end
      end

      context 'when metadata info is inconsistent' do
        let(:file_content2) do
          {commit: '456', type: 'Crystalball::ExecutionMap'}.to_yaml + {'UID100' => %w[a b c]}.to_yaml
        end

        specify do
          expect { subject }.to raise_error("Can't load execution maps with different metadata. Metadata: [{commit: \"123\", type: \"Crystalball::ExecutionMap\"}, {commit: \"456\", type: \"Crystalball::ExecutionMap\"}]")
        end
      end
    end

    context 'when path is empty' do
      let(:path) { instance_double('Pathname', directory?: false, exist?: false) }

      it 'fails with NoFilesFoundError' do
        expect { map }.to raise_error Crystalball::MapStorage::NoFilesFoundError
      end

      context 'and is a directory' do
        let(:path) { instance_double('Pathname', directory?: true, each_child: []) }
        it 'fails with NoFilesFoundError' do
          expect { map }.to raise_error Crystalball::MapStorage::NoFilesFoundError
        end
      end
    end
  end

  describe '#clear!' do
    it 'does nothing when file does not exist' do
      allow_path_exists(false)
      subject.clear!
    end

    it 'deletes file when it exists' do
      allow_path_exists(true)
      expect(path).to receive(:delete).with(no_args)
      subject.clear!
    end
  end

  describe '#dump' do
    let(:data) { {'metadata' => 'world', 'example_groups' => 'hello'} }
    let(:file) { instance_double(File) }

    before { allow(path).to receive(:open).with('a').and_yield(file) }
    it 'appends map to file' do
      expect(file).to receive(:write).with("---\nmetadata: world\nexample_groups: hello\n")
      subject.dump(data)
    end
  end
end
