# frozen_string_literal: true

require 'crystalball/map_generator/coverage_strategy'

module Crystalball
  class MapGenerator
    class CallStrategy < CoverageStrategy
      # File counters include calls, blocks, classes and top-level script entry.
      class ProjectCalls
        ENTRY_EVENTS = %i[call b_call class].freeze

        def initialize(root)
          @root = "#{File.expand_path(root).delete_suffix('/')}/"
          @counts = Hash.new(0)
          @conservative_files = {}
          @traces = []
          @sequences = {}
        end

        def start
          raise 'Project call collection requires MRI instruction sequences' unless defined?(RubyVM::InstructionSequence)

          stop
          @counts.clear
          start_compiler
          attach_existing_code
        rescue StandardError
          stop
          raise
        end

        def peek_result
          @counts.dup
        end

        def conservative_files
          @conservative_files.keys
        end

        def stop
          @compiler&.disable
          @traces.each(&:disable)
          @traces.clear
          @sequences.clear
          @conservative_files.clear
        end

        private

        def start_compiler
          @compiler = TracePoint.new(:script_compiled) { |event| record_compilation(event.instruction_sequence) }
          @compiler.enable
        end

        def record_compilation(sequence)
          path = project_path(sequence)
          @counts[path] += 1 if path
          attach(sequence)
        end

        def attach_existing_code
          existing = ObjectSpace.each_object(RubyVM::InstructionSequence).to_a
          ObjectSpace.each_object(Module) do |mod|
            singleton = Object.instance_method(:singleton_class).bind_call(mod)
            [mod, singleton].each { |owner| attach_methods(owner) }
          end
          ObjectSpace.each_object(Proc) { |block| attach_callable(block) }
          existing.each { |sequence| attach(sequence) }
        end

        def attach_methods(owner)
          names = %i[instance_methods private_instance_methods protected_instance_methods].flat_map do |visibility|
            Module.instance_method(visibility).bind_call(owner, false)
          end
          names.uniq.each { |name| attach_callable(Module.instance_method(:instance_method).bind_call(owner, name)) }
        end

        def attach_callable(callable)
          location = callable.source_location
          return unless location
          return if location.first.start_with?('/') && !location.first.start_with?(@root)

          attach(RubyVM::InstructionSequence.of(callable))
        end

        def project_path(sequence)
          return unless sequence

          path = sequence.absolute_path || sequence.path
          return unless path&.start_with?(@root)

          path = File.expand_path(path)
          path if path.start_with?(@root)
        end

        def attach(sequence)
          path = project_path(sequence)
          return unless path
          return if @sequences[sequence]

          @sequences[sequence] = true
          enable_trace(TracePoint.new(*ENTRY_EVENTS) { @counts[path] += 1 }, target: sequence) if entry_events?(sequence)
          attach_script_entry(sequence, path)
        end

        def attach_script_entry(sequence, path)
          return if sequence.trace_points.any? { |_, event| ENTRY_EVENTS.include?(event) }

          line = sequence.trace_points.find { |_, event| event == :line }&.first
          if line&.positive?
            enable_trace(TracePoint.new(:line) { @counts[path] += 1 }, target: sequence, target_line: line)
          else
            @conservative_files[path] = true
          end
        end

        def enable_trace(trace, **options)
          @traces << trace
          trace.enable(**options)
        end

        def entry_events?(sequence)
          return true if sequence.trace_points.any? { |_, event| ENTRY_EVENTS.include?(event) }

          found = false
          sequence.each_child { |child| found ||= entry_events?(child) }
          found
        end
      end
    end
  end
end
