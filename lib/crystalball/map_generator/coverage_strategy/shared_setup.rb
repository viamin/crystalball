# frozen_string_literal: true

module Crystalball
  class MapGenerator
    class CoverageStrategy
      # RSpec group notifications bracket shared setup without replacing its hooks.
      class SharedSetup
        attr_writer :example_map_updates

        def initialize(detector, snapshots: Coverage)
          @detector = detector
          @snapshots = snapshots
          @groups = []
          @dependencies = Hash.new { |hash, group| hash[group] = [] }
          @example_maps = Hash.new { |hash, group| hash[group] = [] }
        end

        def start(_notification)
          @groups.clear
          @dependencies.clear
          @example_maps.clear
          @recording = true
          @pending = true
          @snapshot = @snapshots.peek_result
        end

        def example_group_started(notification)
          return unless @recording

          current = @snapshots.peek_result
          capture(current)
          @groups << notification.group
          @snapshot = current
          @pending = true
        end

        def example_group_finished(notification)
          return unless @recording

          raise 'Unbalanced RSpec group notifications' unless @groups.last == notification.group

          capture_teardown(@snapshots.peek_result)
          @groups.pop
          @pending = false
        end

        def capture(current)
          return unless @recording && @pending

          @dependencies[@groups.last].concat(@detector.detect(@snapshot, current))
          @pending = false
        end

        def track(example_map, example)
          return unless @recording

          example.example_group.parent_groups.each { |group| @example_maps[group] << example_map }
        end

        def checkpoint(current)
          @snapshot = current if @recording
        end

        def files_for(example)
          return [] unless @recording

          @dependencies[nil] + example.example_group.parent_groups.flat_map { |group| @dependencies[group] }
        end

        def close
          @recording = false
          @pending = false
          @snapshot = nil
          @groups.clear
          @dependencies.clear
          @example_maps.clear
        end

        private

        def capture_teardown(current)
          files = @detector.detect(@snapshot, current)
          @dependencies[@groups.last].concat(files)
          @example_maps[@groups.last].each do |example_map|
            example_map.push(*files)
            example_map.used_files.uniq!
          end
          @example_map_updates&.call(@example_maps[@groups.last]) unless files.empty?
          @snapshot = current
        end
      end
    end
  end
end
