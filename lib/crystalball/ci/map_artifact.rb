# frozen_string_literal: true

require 'digest'
require 'json'
require 'tempfile'
require 'crystalball/ci/map_validation'

module Crystalball
  module CI
    # Primitive, bounded artifacts for file-level prediction through normal RSpec runners.
    module MapArtifact
      FORMAT_VERSION = 1
      MAX_BYTES = 64 * 1024 * 1024
      MAX_SHARDS = 128

      module_function

      def write(path:, map:, collection:, executed_spec_files:, now: Time.now)
        MapValidation.check(map.commit == MapValidation.sha(collection[:source_sha]), 'source_mismatch')
        executed = MapValidation.paths(executed_spec_files)
        artifact = metadata(collection, now).merge(
          'executed_spec_files' => executed, 'spec_dependencies' => dependencies(map, executed)
        )
        MapValidation.validate(artifact, collection, now, 1)
        atomic_write(path, JSON.generate(artifact))
      end

      def dependencies(map, executed)
        result = executed.to_h { |file| [file, []] }
        map.example_groups.each do |uid, files|
          file = MapValidation.spec_file(uid)
          MapValidation.check(result.key?(file), 'undeclared_spec')
          result[file].concat(MapValidation.paths(files.uniq))
        end
        result.transform_values { |files| files.uniq.sort }
      end

      def metadata(collection, now)
        {'format_version' => FORMAT_VERSION, 'source_sha' => collection[:source_sha],
         'recipe' => collection[:recipe], 'collection_id' => collection[:collection_id], 'tools' => MapValidation.tools,
         'collected_at' => now.getutc.iso8601(6), 'shard_index' => collection[:shard_index],
         'shard_count' => collection[:shard_count],
         'expected_spec_files' => MapValidation.paths(collection[:expected_spec_files])}
      end

      def atomic_write(path, contents)
        MapValidation.check(contents.bytesize <= MAX_BYTES, 'artifact_too_large')
        Tempfile.create(['crystalball-map', '.json'], File.dirname(path)) do |file|
          file.write(contents)
          file.flush
          File.rename(file.path, path)
        end
        path
      end

      def read_all(paths:, collection:, now:, max_age_seconds:)
        count = collection[:shard_count]
        MapValidation.check(count.is_a?(Integer) && count.between?(1, MAX_SHARDS), 'invalid_shard_count')
        MapValidation.check(paths.is_a?(Array) && paths.size == count, 'incomplete_shards')
        artifacts = read_records(paths, collection, now, max_age_seconds)
        MapValidation.check_complete(artifacts.map(&:first), collection)
        artifacts.sort_by { |data, _| data.fetch('shard_index') }
      end

      def read_records(paths, collection, now, max_age)
        remaining = MAX_BYTES
        paths.map do |filename|
          raw = read_bounded(filename, remaining)
          remaining -= raw.bytesize
          data = parse(raw)
          MapValidation.validate(data, collection, now, max_age)
          [data, Digest::SHA256.hexdigest(raw)]
        end
      end

      def parse(raw)
        JSON.parse(raw)
      rescue JSON::ParserError, EncodingError
        raise InvalidEvidence, 'invalid_json'
      end

      def read_bounded(filename, remaining)
        MapValidation.check(filename.is_a?(String) && !filename.include?("\0"), 'invalid_artifact_file')
        MapValidation.check(!File.symlink?(filename), 'invalid_artifact_file')
        raw = read_file(filename, remaining + 1)
        MapValidation.check(raw.bytesize <= remaining, 'artifact_too_large')
        raw
      rescue Errno::ENOENT, Errno::EACCES, Errno::EISDIR
        raise InvalidEvidence, 'map_unavailable'
      rescue Errno::ELOOP
        raise InvalidEvidence, 'invalid_artifact_file'
      end

      def read_file(filename, limit)
        flags = File::RDONLY | File::NONBLOCK
        flags |= File::NOFOLLOW if File.const_defined?(:NOFOLLOW)
        File.open(filename, flags) do |file|
          MapValidation.check(file.stat.file?, 'invalid_artifact_file')
          file.read(limit) || ''
        end
      end
    end
  end
end
