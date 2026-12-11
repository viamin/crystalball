# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'fileutils'
require 'open3'
require 'rbconfig'

RSpec.describe 'project call collection' do
  around do |example|
    Dir.mktmpdir('call-strategy') do |directory|
      @root = directory
      @strategy = nil
      example.run
    ensure
      @strategy&.before_finalize
      Object.send(:remove_const, :CrystalballCallFixture) if Object.const_defined?(:CrystalballCallFixture)
    end
  end

  before { allow(::RSpec.configuration.reporter).to receive(:register_listener) }

  def start
    @strategy = Crystalball::MapGenerator::CallStrategy.new(@root)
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

  # @spec TEST-SUITE-041
  it 'loads CallStrategy after its project-call collector is required directly' do
    library = File.expand_path('../../lib', __dir__)
    command = "require 'crystalball/map_generator/call_strategy/project_calls'; require 'crystalball/map_generator/call_strategy'"

    output, status = Open3.capture2e(RbConfig.ruby, '-I', library, '-e', command)

    expect(status).to be_success, output
  end

  # @spec TEST-SUITE-041
  it 'traces methods and procs loaded before registration, including another thread' do
    load source('preloaded.rb', <<~RUBY)
      module CrystalballCallFixture
        def self.value
          BLOCK.call
        end
      end
    RUBY
    load source('preloaded_block.rb', 'CrystalballCallFixture::BLOCK = proc { 42 }')
    start

    expect(collect { Thread.new { CrystalballCallFixture.value }.value }).to include('preloaded.rb', 'preloaded_block.rb')
  end

  # @spec TEST-SUITE-041
  it 'retains preloaded relative paths after the working directory changes' do
    source('relative.rb', 'module CrystalballCallFixture; def self.value; 42; end; end')
    Dir.chdir(@root) { load 'relative.rb' }
    start

    expect(collect { CrystalballCallFixture.value }).to include('relative.rb')
  end

  # @spec TEST-SUITE-041
  it 'records retained precompiled top-level execution without method or block entries' do
    sequence = RubyVM::InstructionSequence.compile_file(source('precompiled.rb', '21 * 2'))
    start

    expect(collect { sequence.eval }).to include('precompiled.rb')
  end

  [0, -2].each do |offset|
    # @spec TEST-SUITE-041
    it "retains untraceable precompiled scripts conservatively at offset #{offset}" do
      name = "untraceable-#{offset}.rb"
      path = source(name, '21 * 2')
      sequence = RubyVM::InstructionSequence.compile('21 * 2', path, path, offset)
      start

      expect(collect { sequence.eval }).to include(name)
      expect(collect {}).to include(name)
    end
  end

  # @spec TEST-SUITE-041
  it 'excludes precompiled paths that traverse outside the repository' do
    path = File.join(@root, '..', "#{File.basename(@root)}-outside.rb")
    sequence = RubyVM::InstructionSequence.compile('21 * 2', path, path)
    start

    expect(collect { sequence.eval }).to eq([])
  end

  # @spec TEST-SUITE-041
  it 'discovers methods without executing project reflection overrides' do
    load source('reflection.rb', <<~RUBY)
      module CrystalballCallFixture
        def self.value
          42
        end

        def self.singleton_class
          raise 'project singleton_class was called'
        end

        def self.instance_methods(*)
          raise 'project instance_methods was called'
        end
      end
    RUBY
    start

    expect(collect { CrystalballCallFixture.value }).to include('reflection.rb')
  end

  # @spec TEST-SUITE-041
  it 'accepts a relative repository root' do
    path = source('relative_root.rb', '42')
    Dir.chdir(@root) do
      @strategy = Crystalball::MapGenerator::CallStrategy.new('.')
      @strategy.after_register
      expect(collect { load path }).to include('relative_root.rb')
    end
  end

  # @spec TEST-SUITE-041
  it 'traces later compilations and nested blocks without changing SimpleCov counters' do
    start
    expect(Coverage).not_to receive(:start)
    expect(Coverage).not_to receive(:result)
    expect(Coverage).not_to receive(:peek_result)
    path = source('dynamic.rb', '[1, 2].map { |n| n + 1 }')

    expect(collect { load path }).to include('dynamic.rb')
    expect(Coverage).to be_running
  end

  # @spec TEST-SUITE-041
  it 'records project compilation and excludes paths sharing only the directory prefix' do
    start
    empty = source('empty.rb', '# no executable lines')
    sibling = "#{@root}-outside.rb"
    File.write(sibling, '42')

    expect(collect do
      load empty
      load sibling
    end).to eq(['empty.rb'])
  ensure
    FileUtils.rm_f(sibling) if sibling
  end

  # @spec TEST-SUITE-041
  it 'releases traces when listener registration fails' do
    path = source('failed.rb', '42')
    allow(::RSpec.configuration.reporter).to receive(:register_listener).and_raise('registration failed')

    expect { start }.to raise_error('registration failed')
    expect(collect { load path }).to eq([])
  end

  # @spec TEST-SUITE-041
  it 'rejects unsupported runtimes without touching global coverage' do
    hide_const('RubyVM::InstructionSequence')
    expect(Coverage).not_to receive(:start)
    expect { start }.to raise_error(/requires MRI instruction sequences/)
    expect(Coverage).to be_running
  end

  # @spec TEST-SUITE-041
  it 'stops recording after finalization and starts fresh in a new session' do
    path = source('session.rb', '42')
    start
    expect(collect { load path }).to include('session.rb')
    @strategy.before_finalize
    expect(collect { load path }).to eq([])
    start
    expect(collect { load path }).to include('session.rb')
  end

  # @spec TEST-SUITE-041
  it 'releases project-call collection when finalization happens before suite start' do
    generator = Crystalball::MapGenerator.new do |configuration|
      configuration.register(@strategy = Crystalball::MapGenerator::CallStrategy.new(@root))
    end

    generator.finalize!

    expect(collect { load source('after-finalize.rb', '# no executable coverage') }).to eq([])
  end
end
