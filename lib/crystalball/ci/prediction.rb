# frozen_string_literal: true

require 'open3'

module Crystalball
  module CI
    # Selection evidence only: this API never starts RSpec or truncates results.
    class Prediction
      def self.call(**args)
        new(**args).call
      end

      def initialize(repository:, baseline_sha:, candidate_sha:, evidence:, now: Time.now)
        @repository = repository.to_s
        @baseline = baseline_sha
        @candidate = candidate_sha
        @evidence = evidence.is_a?(Hash) ? evidence : {}
        @now = now
      end

      def call
        [@baseline, @candidate].each { |revision| MapValidation.sha(revision) }
        artifacts = load_artifacts
        present = git_paths('ls-tree', '-r', '--name-only', '-z', @candidate, '--').to_set
        @changed = changed_paths
        dependencies = artifacts.each_with_object({}) { |(data, _), all| all.merge!(data.fetch('spec_dependencies')) }
        select(@changed, present, dependencies, artifacts)
      rescue InvalidEvidence => e
        result('fallback', [], [e.code])
      rescue SystemCallError
        result('fallback', [], ['repository_unavailable'])
      end

      private

      def load_artifacts
        MapArtifact.read_all(paths: @evidence[:map_paths], collection: @evidence.merge(source_sha: @baseline),
                             now: @now, max_age_seconds: @evidence[:max_age_seconds])
      end

      def select(changed, present, dependencies, artifacts)
        changed_set = changed.to_set
        mapped = dependencies.values.flatten.to_set
        known = MapValidation.paths(@evidence.fetch(:known_inputs, [])).to_set
        unknown = changed.reject { |file| file.end_with?('_spec.rb') || mapped.include?(file) || known.include?(file) }
        return result('fallback', [], ['unknown_inputs'], unknown) unless unknown.empty?

        affected = affected_specs(dependencies, changed_set)
        specs = (affected + changed.grep(/_spec\.rb\z/)).select { |file| present.include?(file) }.uniq.sort
        result('selected', specs, [], [], artifacts.map { |data, digest| data.slice('source_sha', 'recipe', 'collection_id', 'tools', 'collected_at', 'shard_index', 'shard_count').merge('sha256' => digest) })
      end

      def affected_specs(dependencies, changed)
        dependencies.filter_map { |file, inputs| file if inputs.any? { |input| changed.include?(input) } }
      end

      def changed_paths
        git_paths('diff', '--no-ext-diff', '--no-textconv', '--no-renames', '--name-only', '-z', @baseline, @candidate, '--')
          .map { |file| MapValidation.path(file) }.sort
      end

      def git_paths(*arguments)
        git(*arguments).b.split("\0").map { |file| file.force_encoding(Encoding::UTF_8) }
      end

      def result(status, files, reasons, unknown = [], provenance = [])
        {status: status, spec_files: files, reasons: reasons, unknown_paths: unknown,
         baseline_sha: @baseline, candidate_sha: @candidate, changed_paths: @changed || [], provenance: provenance}
      end

      def git(*arguments)
        stdout, _, status = Open3.capture3('git', '-C', @repository, *arguments)
        raise InvalidEvidence, 'repository_unavailable' unless status.success?

        stdout
      end
    end
  end
end
