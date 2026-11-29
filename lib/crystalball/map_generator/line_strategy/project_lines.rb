# frozen_string_literal: true

module Crystalball
  class MapGenerator
    class LineStrategy
      # Scalar per-file snapshots avoid copying every gem's line counters.
      class ProjectLines
        def initialize(root)
          @root = "#{File.expand_path(root).delete_suffix('/')}/"
          @counts = Hash.new(0)
          @traces = []
          @sequences = {}
        end

        def start
          raise 'Project line collection requires MRI instruction sequences' unless defined?(RubyVM::InstructionSequence)

          stop
          @counts.clear
          @sequences.clear
          @compiler = TracePoint.new(:script_compiled) { |event| attach(event.instruction_sequence) }
          @compiler.enable
          attach_existing_code
        rescue StandardError
          stop
          raise
        end

        def peek_result
          @counts.dup
        end

        def stop
          @compiler&.disable
          @traces.each(&:disable)
          @traces.clear
          @sequences.clear
        end

        private

        def attach_existing_code
          ObjectSpace.each_object(Module) do |mod|
            [mod, mod.singleton_class].each { |owner| attach_methods(owner) }
          end
          ObjectSpace.each_object(Proc) { |block| attach_callable(block) }
        end

        def attach_methods(owner)
          names = owner.instance_methods(false) + owner.private_instance_methods(false) + owner.protected_instance_methods(false)
          names.uniq.each { |name| attach_callable(owner.instance_method(name)) }
        end

        def attach_callable(callable)
          location = callable.source_location
          return unless location
          return if location.first.start_with?('/') && !location.first.start_with?(@root)

          attach(RubyVM::InstructionSequence.of(callable))
        end

        def attach(sequence)
          return unless sequence

          path = sequence.absolute_path || sequence.path
          return unless path&.start_with?(@root)
          return if @sequences[sequence]

          @sequences[sequence] = true
          return unless line_events?(sequence)

          trace = TracePoint.new(:line) { @counts[path] += 1 }
          trace.enable(target: sequence)
          @traces << trace
        end

        def line_events?(sequence)
          return true if sequence.trace_points.any? { |_, event| event == :line }

          found = false
          sequence.each_child { |child| found ||= line_events?(child) }
          found
        end
      end
    end
  end
end
