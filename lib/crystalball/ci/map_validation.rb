# frozen_string_literal: true

require 'time'

module Crystalball
  module CI
    # Structured validation failure for conservative full-suite fallback.
    class InvalidEvidence < StandardError
      attr_reader :code

      def initialize(code)
        @code = code
        super(code)
      end
    end

    # Validates artifact identity, completeness and repository paths.
    module MapValidation
      module_function

      def tools
        {'ruby' => RUBY_VERSION, 'rspec' => ::RSpec::Core::Version::STRING, 'crystalball' => Crystalball::VERSION}
      end

      def check(condition, code)
        raise InvalidEvidence, code unless condition
      end

      def sha(value)
        check(value.is_a?(String) && value.match?(/\A[0-9a-f]{40}\z/), 'invalid_revision')
        value
      end

      def path(value)
        check(value.is_a?(String) && value.valid_encoding? && value.encoding.ascii_compatible? && !value.empty? && value.bytesize <= 4096, 'invalid_path')
        check(!value.match?(/[\x00-\x1f\\]/) && !value.start_with?('/'), 'invalid_path')
        check(value.split('/', -1).none? { |part| ['', '.', '..'].include?(part) }, 'invalid_path')
        value
      end

      def paths(values)
        check(values.is_a?(Array), 'invalid_paths')
        normalized = values.map { |value| path(value) }
        check(normalized.uniq.size == normalized.size, 'duplicate_paths')
        normalized.sort
      end

      def recipe(value)
        check(value.is_a?(String) && !value.empty? && value.bytesize <= 512, 'invalid_recipe')
        value
      end

      def spec_file(uid)
        check(uid.is_a?(String), 'invalid_example_id')
        file = path(uid.sub(/\[[\d:]*\]\z/, '').delete_prefix('./'))
        check(file.end_with?('_spec.rb'), 'invalid_spec_file')
        file
      end

      def validate(data, expected, now, max_age)
        check(data.is_a?(Hash) && data['format_version'] == MapArtifact::FORMAT_VERSION, 'incompatible_format')
        check(data['source_sha'] == sha(expected[:source_sha]), 'source_mismatch')
        check(expected[:collection_id].is_a?(String) && !expected[:collection_id].empty? && expected[:collection_id].bytesize <= 512, 'invalid_collection')
        check(data['collection_id'] == expected[:collection_id], 'incompatible_collection')
        check(data['recipe'] == recipe(expected[:recipe]) && data['tools'] == tools, 'incompatible_recipe')
        validate_shard(data, expected)
        validate_time(data['collected_at'], now, max_age)
        validate_dependencies(data)
      end

      def validate_shard(data, expected)
        count = expected[:shard_count]
        check(count.is_a?(Integer) && count.between?(1, MapArtifact::MAX_SHARDS), 'invalid_shard_count')
        index = data['shard_index']
        check(data['shard_count'] == count && index.is_a?(Integer) && index.between?(0, count - 1), 'incompatible_shards')
        check(paths(data['expected_spec_files']) == paths(expected[:expected_spec_files]), 'incompatible_inventory')
        check((paths(data['executed_spec_files']) - paths(expected[:expected_spec_files])).empty?, 'undeclared_spec')
      end

      def validate_time(value, now, max_age)
        check(max_age.is_a?(Numeric) && max_age.positive? && max_age.finite?, 'invalid_max_age')
        collected = Time.iso8601(value)
        check(collected <= now, 'future_map')
        check(now - collected <= max_age, 'stale_map')
      rescue ArgumentError, TypeError
        raise InvalidEvidence, 'invalid_collection_time'
      end

      def validate_dependencies(data)
        dependencies = data['spec_dependencies']
        check(dependencies.is_a?(Hash), 'invalid_dependencies')
        check(paths(dependencies.keys) == paths(data['executed_spec_files']), 'incomplete_specs')
        dependencies.each do |file, files|
          check(spec_file(file) == file, 'invalid_spec_file')
          paths(files)
        end
        validate_counts(data)
      end

      def validate_counts(data)
        counts = data['passed_example_counts']
        check(counts.is_a?(Hash), 'missing_execution_evidence')
        check(paths(counts.keys) == paths(data['executed_spec_files']), 'incomplete_examples')
        check(counts.values.all? { |value| value.is_a?(Integer) && value >= 0 }, 'invalid_example_counts')
      end

      def check_complete(artifacts, expected)
        check(artifacts.map { |data| data['shard_index'] }.sort == (0...expected[:shard_count]).to_a, 'duplicate_shards')
        executed = artifacts.flat_map { |data| data['executed_spec_files'] }
        check(executed.uniq.size == executed.size, 'overlapping_shards')
        check(executed.sort == paths(expected[:expected_spec_files]), 'incomplete_specs')
      end
    end
  end
end
