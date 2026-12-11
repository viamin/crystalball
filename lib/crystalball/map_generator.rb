# frozen_string_literal: true

require 'forwardable'

module Crystalball
  # Class to generate execution map during RSpec build execution
  class MapGenerator
    extend Forwardable

    attr_reader :configuration

    delegate %i[map_storage strategies dump_threshold map_class] => :configuration

    class << self
      # Registers Crystalball handlers to generate execution map during specs execution
      #
      # @param [Proc] block to configure MapGenerator and Register strategies
      def start!(&block)
        generator = new(&block)

        ::RSpec.configure do |c|
          c.before(:suite) { generator.start! }

          c.around(:each) { |e| generator.refresh_for_case(e) }

          c.after(:suite) { generator.finalize! }
        end
      end
    end

    def initialize
      @configuration = Configuration.new
      @configuration.commit = repo.gcommit('HEAD') if repo
      yield @configuration if block_given?
    end

    # Registers strategies and prepares metadata for execution map
    def start!
      self.map = nil
      map_storage.clear!
      map_storage.dump(map.metadata.to_h)

      strategies.each do |strategy|
        strategy.example_map_updates = method(:persist_late_maps) if strategy.respond_to?(:example_map_updates=)
      end
      strategies.reverse.each(&:after_start)
      self.started = true
    end

    # Runs example and collects execution map for it
    def refresh_for_case(example)
      map << strategies.run(ExampleGroupMap.new(example), example) { example.run }
      check_dump_threshold
    end

    # Finalizes strategies and saves map
    def finalize!
      strategies.each(&:before_finalize)

      return unless started

      return unless map.size.positive?

      example_groups = (configuration.compact_map? ? MapCompactor.compact_map!(map) : map).example_groups
      map_storage.dump(example_groups)
    end

    def map
      @map ||= map_class.new(metadata: {commit: configuration.commit&.sha, timestamp: configuration.commit&.date&.to_i, version: configuration.version})
    end

    private

    attr_writer :map
    attr_accessor :started

    def repo
      @repo = GitRepo.open('.') unless defined?(@repo)
      @repo
    end

    # Group teardown runs after an example may have crossed the streaming threshold.
    def persist_late_maps(example_maps)
      updates = example_maps.each_with_object({}) do |example_map, result|
        next if map.example_groups.key?(example_map.uid)

        result[example_map.uid] = example_map.used_files
      end
      map_storage.dump(updates) unless updates.empty?
    end

    def check_dump_threshold
      return if configuration.compact_map
      return unless dump_threshold.positive? && map.size >= dump_threshold

      map_storage.dump(map.example_groups)
      map.clear!
    end
  end
end
