# frozen_string_literal: true

require 'yaml'

module Crystalball
  class MapStorage
    # Exception class for missing map files
    class NoFilesFoundError < StandardError; end

    # YAML persistence adapter for execution map storage
    class YAMLStorage
      attr_reader :path

      class << self
        # Loads map from given path
        #
        # @param [String] path to map
        # @return [Crystalball::ExecutionMap]
        def load(path, map_class: nil)
          meta, example_groups = *read_files(path).transpose

          guard_metadata_consistency(meta)

          resolve_map_class(meta.first[:type], map_class).new(metadata: meta.first, example_groups: example_groups.compact.inject(&:merge!))
        end

        private

        def resolve_map_class(type, custom)
          classes = [Crystalball::ExecutionMap]
          classes << Crystalball::Rails::TablesMap if defined?(Crystalball::Rails::TablesMap)
          resolved = custom || classes.find { |klass| klass.name == type }
          raise ArgumentError, 'Unsupported execution map type' unless resolved.is_a?(Class) && resolved.name == type

          resolved
        end

        def read_files(path)
          map_paths(path).map { |file| read_file(file) }
        end

        def map_paths(path)
          paths = path.directory? ? path.each_child.select(&:file?) : [path]
          raise NoFilesFoundError, "No files or folder exists #{path}" unless paths.any?(&:exist?)

          paths
        end

        def read_file(file)
          metadata, *example_groups = yaml_documents(file)
          [metadata, example_groups.inject(&:merge!)]
        end

        def yaml_documents(file)
          file.read.split("---\n").reject(&:empty?).map do |yaml|
            YAML.safe_load(yaml, permitted_classes: [Symbol])
          end
        end

        def guard_metadata_consistency(metadata)
          uniq = metadata.uniq
          raise "Can't load execution maps with different metadata. Metadata: #{uniq}" if uniq.size > 1
        end
      end

      # @param [String] path to store execution map
      def initialize(path)
        @path = path
      end

      # Removes storage file
      def clear!
        path.delete if path.exist?
      end

      # Writes data to storage file
      #
      # @param [Hash] data to write to storage file
      def dump(data)
        path.dirname.mkpath
        path.open('a') { |f| f.write YAML.dump(data) }
      end
    end
  end
end
