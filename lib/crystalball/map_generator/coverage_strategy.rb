# frozen_string_literal: true

require 'coverage'
require 'crystalball/map_generator/base_strategy'
require 'crystalball/map_generator/coverage_strategy/execution_detector'
require 'crystalball/map_generator/coverage_strategy/shared_setup'

module Crystalball
  class MapGenerator
    # Map generator strategy based on harvesting Coverage information during example execution
    class CoverageStrategy
      include BaseStrategy

      attr_reader :execution_detector

      def initialize(execution_detector = ExecutionDetector.new, snapshots: Coverage)
        @execution_detector = execution_detector
        @snapshots = snapshots
        @shared_setup = SharedSetup.new(execution_detector, snapshots: snapshots)
      end

      def after_register
        Coverage.start unless Coverage.running?
        ::RSpec.configuration.reporter.register_listener(@shared_setup, :start, :example_group_started, :example_group_finished)
      end

      def example_map_updates=(callback)
        @shared_setup.example_map_updates = callback
      end

      def before_finalize
        @shared_setup.close
      end

      # Adds to the example_map's used files the ones the ones in which
      # the coverage has changed after the tests runs.
      # @param [Crystalball::ExampleGroupMap] example_map - object holding example metadata and used files
      # @param [RSpec::Core::Example] example - a RSpec example
      def call(example_map, example)
        before = @snapshots.peek_result
        @shared_setup.capture(before)
        yield example_map, example
        after = @snapshots.peek_result
        example_map.push(*execution_detector.detect(before, after))
        example_map.push(*@shared_setup.files_for(example))
        @shared_setup.track(example_map, example)
        @shared_setup.checkpoint(after)
      end
    end
  end
end
