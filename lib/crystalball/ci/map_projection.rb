# frozen_string_literal: true

module Crystalball
  module CI
    # Checks raw map coverage against independent normal-RSpec pass records.
    module MapProjection
      module_function

      def example_id(value)
        MapValidation.check(value.is_a?(String), 'invalid_example_id')
        normalized = value.delete_prefix('./')
        MapValidation.check(normalized.match?(/\A.+_spec\.rb\[\d+(?::\d+)*\]\z/), 'invalid_example_id')
        MapValidation.spec_file(normalized)
        normalized
      end

      def passed_ids(values)
        MapValidation.check(values.is_a?(Array), 'missing_execution_evidence')
        normalized = values.map { |value| example_id(value) }
        MapValidation.check(normalized.uniq.size == normalized.size, 'duplicate_examples')
        normalized
      end

      def build(map, executed, reported_passes)
        passed = passed_ids(reported_passes)
        mapped = map.example_groups.keys.map { |uid| example_id(uid) }
        MapValidation.check((passed - mapped).empty?, 'incomplete_examples')
        dependencies = project_files(map, executed)
        counts = executed.to_h { |file| [file, 0] }
        passed.each { |uid| counts[MapValidation.spec_file(uid)] += 1 }
        {'spec_dependencies' => dependencies, 'passed_example_counts' => counts}
      end

      def project_files(map, executed)
        result = executed.to_h { |file| [file, []] }
        map.example_groups.each do |uid, files|
          file = MapValidation.spec_file(uid)
          MapValidation.check(result.key?(file), 'undeclared_spec')
          result[file].concat(MapValidation.paths(files.uniq))
        end
        result.transform_values { |files| files.uniq.sort }
      end
    end
  end
end
