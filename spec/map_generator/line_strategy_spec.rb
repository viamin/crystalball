# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'fileutils'

RSpec.describe 'project line collection' do
  # @spec TEST-SUITE-039
  around do |example|
    Dir.mktmpdir('line-strategy') do |directory|
      @root = directory
      @strategy = nil
      example.run
    ensure
      @strategy&.before_finalize
      Object.send(:remove_const, :CrystalballLineFixture) if Object.const_defined?(:CrystalballLineFixture)
    end
  end

  before { allow(::RSpec.configuration.reporter).to receive(:register_listener) }

  def start
    @strategy = Crystalball::MapGenerator::LineStrategy.new(@root)
    @strategy.after_register
  end

  def collect(&block)
    files = []
    @strategy.call(files, nil, &block)
    files.uniq
  end

  def source(name, code)
    path = File.join(@root, name)
    File.write(path, code)
    path
  end

  it 'traces methods and procs loaded before registration, including another thread' do
    load source('preloaded.rb', <<~RUBY)
      module CrystalballLineFixture
        def self.value
          BLOCK.call
        end
      end
    RUBY
    load source('preloaded_block.rb', 'CrystalballLineFixture::BLOCK = proc { 42 }')
    start

    expect(collect { Thread.new { CrystalballLineFixture.value }.value }).to include('preloaded.rb', 'preloaded_block.rb')
  end

  it 'retains preloaded relative paths after the working directory changes' do
    source('relative.rb', 'module CrystalballLineFixture; def self.value; 42; end; end')
    Dir.chdir(@root) { load 'relative.rb' }
    start

    expect(collect { CrystalballLineFixture.value }).to include('relative.rb')
  end

  it 'accepts a relative repository root' do
    path = source('relative_root.rb', '42')
    Dir.chdir(@root) do
      @strategy = Crystalball::MapGenerator::LineStrategy.new('.')
      @strategy.after_register
      expect(collect { load path }).to include('relative_root.rb')
    end
  end

  it 'traces later compilations and nested blocks without changing SimpleCov counters' do
    start
    expect(Coverage).not_to receive(:start)
    expect(Coverage).not_to receive(:result)
    expect(Coverage).not_to receive(:peek_result)
    path = source('dynamic.rb', '[1, 2].map { |n| n + 1 }')

    expect(collect { load path }).to include('dynamic.rb')
    expect(Coverage).to be_running
  end

  it 'ignores empty code and paths sharing only the directory prefix' do
    start
    empty = source('empty.rb', '# no executable lines')
    sibling = "#{@root}-outside.rb"
    File.write(sibling, '42')

    expect(collect do
      load empty
      load sibling
    end).to eq([])
  ensure
    FileUtils.rm_f(sibling)
  end

  it 'releases traces when listener registration fails' do
    path = source('failed.rb', '42')
    allow(::RSpec.configuration.reporter).to receive(:register_listener).and_raise('registration failed')

    expect { start }.to raise_error('registration failed')
    expect(collect { load path }).to eq([])
  end

  it 'rejects unsupported runtimes without touching global coverage' do
    hide_const('RubyVM::InstructionSequence')
    expect(Coverage).not_to receive(:start)
    expect { start }.to raise_error(/requires MRI instruction sequences/)
    expect(Coverage).to be_running
  end

  it 'stops recording after finalization and starts fresh in a new session' do
    path = source('session.rb', '42')
    start
    expect(collect { load path }).to include('session.rb')
    @strategy.before_finalize
    expect(collect { load path }).to eq([])
    start
    expect(collect { load path }).to include('session.rb')
  end
end
