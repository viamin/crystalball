# frozen_string_literal: true

require 'crystalball/map_generator/coverage_strategy'

module Crystalball
  class MapGenerator
    # Opt-in project line tracing independent of the global Coverage session.
    class LineStrategy < CoverageStrategy
      def initialize(root = Dir.pwd)
        root = File.expand_path(root)
        @project_lines = ProjectLines.new(root)
        super(ExecutionDetector.new(root), snapshots: @project_lines)
      end

      def after_register
        @project_lines.start
        ::RSpec.configuration.reporter.register_listener(@shared_setup, :start, :example_group_started, :example_group_finished)
      rescue StandardError
        @project_lines.stop
        raise
      end

      def before_finalize
        super
      ensure
        @project_lines.stop
      end
    end
  end
end

require 'crystalball/map_generator/line_strategy/project_lines'
