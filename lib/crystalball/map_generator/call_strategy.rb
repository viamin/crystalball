# frozen_string_literal: true

require 'crystalball/map_generator/coverage_strategy'

module Crystalball
  class MapGenerator
    # Opt-in project entry tracking without global Coverage snapshots.
    class CallStrategy < CoverageStrategy
      def initialize(root = Dir.pwd)
        root = File.expand_path(root)
        @project_calls = ProjectCalls.new(root)
        super(ExecutionDetector.new(root), snapshots: @project_calls)
      end

      # @spec TEST-SUITE-041
      def after_register
        @project_calls.start
        ::RSpec.configuration.reporter.register_listener(@shared_setup, :start, :example_group_started, :example_group_finished)
      rescue StandardError
        @project_calls.stop
        raise
      end

      def before_finalize
        super
      ensure
        @project_calls.stop
      end

      # @spec TEST-SUITE-041
      def call(example_map, example)
        super
        example_map.push(*execution_detector.filter(@project_calls.conservative_files))
      end
    end
  end
end

require 'crystalball/map_generator/call_strategy/project_calls'
