# frozen_string_literal: true

require 'spec_helper'

describe Crystalball::ExecutionMap do
  subject { described_class.new }
  let(:used_files) { [] }
  let(:example_group_map) { instance_double(Crystalball::ExampleGroupMap, uid: 'file_spec.rb:1', used_files: used_files) }

  describe '#<<' do
    it 'adds case to data' do
      expect do
        subject << example_group_map
      end.to change { subject.example_groups }.to('file_spec.rb:1' => used_files)
    end

    it 'retains later shared teardown dependencies' do
      subject << example_group_map
      used_files << 'after_context.rb'

      expect(subject.example_groups.fetch('file_spec.rb:1')).to include('after_context.rb')
    end
  end

  describe 'clear!' do
    it 'wipes out all example_groups' do
      subject << example_group_map
      expect do
        subject.clear!
      end.to change { subject.example_groups.size }.by(-1)
    end
  end
end
