# frozen_string_literal: true

require 'json'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require 'spec_helper'
require 'crystalball/ci'

RSpec.describe Crystalball::CI::Prediction do
  around do |example|
    Dir.mktmpdir('crystalball-ci') do |directory|
      @directory = directory
      example.run
    end
  end

  before do
    @repo = File.join(@directory, 'repo')
    Dir.mkdir(@repo)
    git('init', '-q')
    git('config', 'user.name', 'Crystalball tests')
    git('config', 'user.email', 'tests@example.invalid')
    %w[spec/a_spec.rb spec/b_spec.rb lib/a.rb lib/b.rb lib/shared.rb].each { |file| write(file, "# #{file}\n") }
    commit(%w[spec/a_spec.rb spec/b_spec.rb lib/a.rb lib/b.rb lib/shared.rb])
    @baseline = @candidate
    @now = Time.now.utc
    @inventory = %w[spec/a_spec.rb spec/b_spec.rb]
    @maps = %w[a b].each_with_index.map { |name, index| write_map(name, index) }
  end

  def git(*args)
    output, error, status = Open3.capture3('git', '-C', @repo, *args)
    raise error unless status.success?

    output.strip
  end

  def write(file, contents)
    path = File.join(@repo, file)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, contents)
  end

  def commit(files)
    git('add', '--', *files)
    git('commit', '-qm', 'fixture revision')
    @candidate = git('rev-parse', 'HEAD')
  end

  def write_map(name, index)
    map = Crystalball::ExecutionMap.new(metadata: {commit: @baseline},
                                        example_groups: {"./spec/#{name}_spec.rb[1:1]" => ["lib/#{name}.rb", 'lib/shared.rb']})
    path = File.join(@directory, "shard-#{index}.json")
    collection = {source_sha: @baseline, recipe: 'fixture-v1', collection_id: 'fixture-run-1', shard_index: index, shard_count: 2, expected_spec_files: @inventory, passed_example_ids: ["./spec/#{name}_spec.rb[1:1]"]}
    Crystalball::CI::MapArtifact.write(path: path, map: map, collection: collection,
                                       executed_spec_files: ["spec/#{name}_spec.rb"], now: @now)
    path
  end

  def predict(**overrides)
    evidence = {map_paths: @maps, recipe: 'fixture-v1', collection_id: 'fixture-run-1', shard_count: 2, expected_spec_files: @inventory, max_age_seconds: 86_400}
    options = {repository: @repo, baseline_sha: @baseline, candidate_sha: @candidate, now: @now}
    described_class.call(**options.merge(overrides.slice(*options.keys)), evidence: evidence.merge(overrides.except(*options.keys)))
  end

  def mutate_map
    data = JSON.parse(File.read(@maps.first))
    yield data
    File.write(@maps.first, JSON.generate(data))
  end

  def expect_fallback(code, **overrides)
    expect(predict(**overrides)).to include(status: 'fallback', spec_files: [], reasons: [code])
  end

  it 'distinguishes a complete valid empty selection from unavailable evidence' do
    result = predict
    expect(result).to include(status: 'selected', spec_files: [], reasons: [])
    expect(result.fetch(:provenance).size).to eq(2)
    expect_fallback('incomplete_shards', map_paths: [])
  end

  it 'collects the cumulative delta from verified baseline to the exact candidate' do
    write('lib/a.rb', 'changed a')
    commit(['lib/a.rb'])
    write('lib/b.rb', 'changed b')
    commit(['lib/b.rb'])
    expect(predict).to include(status: 'selected', spec_files: @inventory)
  end

  it 'ignores uncommitted changes and supports linked worktrees' do
    write('lib/a.rb', 'committed a')
    commit(['lib/a.rb'])
    worktree = File.join(@directory, 'worktree')
    git('worktree', 'add', '--detach', worktree, @candidate)
    File.write(File.join(worktree, 'lib/b.rb'), 'uncommitted b')
    expect(File).to be_file(File.join(worktree, '.git'))
    generator = Dir.chdir(worktree) { Crystalball::MapGenerator.new }
    expect(generator.map.commit).to eq(@candidate)
    expect(predict(repository: worktree)).to include(status: 'selected', spec_files: ['spec/a_spec.rb'])
  end

  it 'includes changed and newly added specs even without a dependency map entry' do
    write('spec/a_spec.rb', '# changed')
    write('spec/new_spec.rb', '# new')
    commit(%w[spec/a_spec.rb spec/new_spec.rb])
    expect(predict).to include(status: 'selected', spec_files: %w[spec/a_spec.rb spec/new_spec.rb])
  end

  it 'handles a renamed spec without retaining the deleted path' do
    git('mv', 'spec/a_spec.rb', 'spec/renamed_spec.rb')
    commit(['spec/renamed_spec.rb'])
    expect(predict).to include(status: 'selected', spec_files: ['spec/renamed_spec.rb'])
  end

  it 'preserves spaces in spec filenames' do
    write('spec/with spaces_spec.rb', '# new spec')
    commit(['spec/with spaces_spec.rb'])
    expect(predict).to include(status: 'selected', spec_files: ['spec/with spaces_spec.rb'])
  end

  it 'returns a structured fallback for invalid UTF-8 Git paths' do
    filename = "spec/invalid-\xFF_spec.rb".b
    write(filename, '# invalid path')
    commit([filename])
    expect_fallback('invalid_path')
  end

  it 'does not schedule deleted specs' do
    File.unlink(File.join(@repo, 'spec/a_spec.rb'))
    commit(['spec/a_spec.rb'])
    expect(predict).to include(status: 'selected', spec_files: [])
  end

  it 'retains dependencies on deleted application files' do
    File.unlink(File.join(@repo, 'lib/a.rb'))
    commit(['lib/a.rb'])
    expect(predict).to include(status: 'selected', spec_files: ['spec/a_spec.rb'])
  end

  it 'selects every spec sharing a dependency without an examples limit' do
    write('lib/shared.rb', 'changed shared setup')
    commit(['lib/shared.rb'])
    expect(predict).to include(status: 'selected', spec_files: @inventory)
  end

  it 'does not truncate file selections exceeding one thousand specs' do
    additions = Array.new(1001) { |index| "spec/generated/#{index}_spec.rb" }
    additions.each { |file| write(file, '# fixture') }
    commit(additions)
    @baseline = @candidate
    @inventory += additions
    groups = @inventory.to_h { |file| ["./#{file}[1:1]", ['lib/shared.rb']] }
    map = Crystalball::ExecutionMap.new(metadata: {commit: @baseline}, example_groups: groups)
    collection = {source_sha: @baseline, recipe: 'fixture-v1', collection_id: 'fixture-run-1', shard_index: 0, shard_count: 1, expected_spec_files: @inventory, passed_example_ids: groups.keys}
    Crystalball::CI::MapArtifact.write(path: @maps.first, map: map, collection: collection, executed_spec_files: @inventory, now: @now)
    write('lib/shared.rb', '# changed')
    commit(['lib/shared.rb'])
    expect(predict(map_paths: [@maps.first], shard_count: 1)).to include(status: 'selected', spec_files: @inventory.sort)
  end

  it 'returns explicit unknown inputs for conservative consumer fallback' do
    write('config/settings.yml', 'changed')
    commit(['config/settings.yml'])
    expect(predict).to include(status: 'fallback', spec_files: [], reasons: ['unknown_inputs'], unknown_paths: ['config/settings.yml'])
  end

  it 'accepts caller-audited inputs without removing them from the committed delta' do
    write('docs/intent/example-specs.md', '# reviewed intent')
    write('lib/a.rb', '# changed source')
    commit(%w[docs/intent/example-specs.md lib/a.rb])

    expect(predict(known_inputs: ['docs/intent/example-specs.md']))
      .to include(status: 'selected', spec_files: ['spec/a_spec.rb'],
                  changed_paths: %w[docs/intent/example-specs.md lib/a.rb])
  end

  it 'retains mapped consumers of caller-audited inputs' do
    mutate_map { |data| data.fetch('spec_dependencies').each_value { |inputs| inputs << 'docs/intent/example-specs.md' } }
    write('docs/intent/example-specs.md', '# changed intent')
    commit(['docs/intent/example-specs.md'])

    expect(predict(known_inputs: ['docs/intent/example-specs.md']))
      .to include(status: 'selected', spec_files: ['spec/a_spec.rb'])
  end

  it 'retains fallback for other unknown inputs alongside caller-audited inputs' do
    write('docs/intent/example-specs.md', '# intent')
    write('config/settings.yml', 'changed')
    commit(%w[docs/intent/example-specs.md config/settings.yml])

    expect(predict(known_inputs: ['docs/intent/example-specs.md']))
      .to include(status: 'fallback', reasons: ['unknown_inputs'], unknown_paths: ['config/settings.yml'])
  end

  it 'rejects unsafe caller-audited paths' do
    expect_fallback('invalid_path', known_inputs: ['../outside.md'])
  end

  it 'is deterministic for shuffled shard order and reports content-bound provenance' do
    write('lib/shared.rb', 'changed')
    commit(['lib/shared.rb'])
    expect(predict(map_paths: @maps.reverse)).to eq(predict)
    expect(predict.fetch(:provenance).first).to include('sha256' => Digest::SHA256.file(@maps.first).hexdigest)
  end

  it 'rejects a partial map even when every spec file is declared executed' do
    map = Crystalball::ExecutionMap.new(metadata: {commit: @baseline},
                                        example_groups: {'./spec/a_spec.rb[1:1]' => ['lib/a.rb']})
    collection = {source_sha: @baseline, recipe: 'fixture-v1', collection_id: 'fixture-run-1', shard_index: 0, shard_count: 1,
                  expected_spec_files: @inventory, passed_example_ids: ['./spec/a_spec.rb[1:1]', './spec/b_spec.rb[1:1]']}
    previous_digest = Digest::SHA256.file(@maps.first).hexdigest
    expect do
      Crystalball::CI::MapArtifact.write(path: @maps.first, map: map, collection: collection, executed_spec_files: @inventory, now: @now)
    end.to raise_error(Crystalball::CI::InvalidEvidence, 'incomplete_examples')
    expect(Digest::SHA256.file(@maps.first).hexdigest).to eq(previous_digest)
  end

  it 'detects missing examples within a spec file' do
    map = Crystalball::ExecutionMap.new(metadata: {commit: @baseline}, example_groups: {'./spec/a_spec.rb[1:1]' => ['lib/a.rb']})
    collection = {source_sha: @baseline, recipe: 'fixture-v1', collection_id: 'fixture-run-1', shard_index: 0, shard_count: 1,
                  expected_spec_files: ['spec/a_spec.rb'], passed_example_ids: ['./spec/a_spec.rb[1:1]', './spec/a_spec.rb[1:2]']}
    expect do
      Crystalball::CI::MapArtifact.write(path: @maps.first, map: map, collection: collection, executed_spec_files: ['spec/a_spec.rb'], now: @now)
    end.to raise_error(Crystalball::CI::InvalidEvidence, 'incomplete_examples')
  end

  it 'rejects compacted maps that cannot prove complete individual pass records' do
    map = Crystalball::ExecutionMap.new(metadata: {commit: @baseline}, example_groups: {'./spec/a_spec.rb[1]' => ['lib/a.rb']})
    collection = {source_sha: @baseline, recipe: 'fixture-v1', collection_id: 'fixture-run-1', shard_index: 0, shard_count: 1,
                  expected_spec_files: ['spec/a_spec.rb'], passed_example_ids: ['./spec/a_spec.rb[1:1]']}
    expect do
      Crystalball::CI::MapArtifact.write(path: @maps.first, map: map, collection: collection, executed_spec_files: ['spec/a_spec.rb'], now: @now)
    end.to raise_error(Crystalball::CI::InvalidEvidence, 'incomplete_examples')
  end

  it 'collects with normal RSpec and selects an injected shared-setup regression' do
    write('lib/a.rb', "module AProbe; def self.value; 'original'; end; end\n")
    write('spec/a_spec.rb', <<~'RUBY')
      require 'simplecov'
      SimpleCov.coverage_dir(ENV.fetch('PROBE_COVERAGE'))
      SimpleCov.start
      require 'crystalball'
      Crystalball::MapGenerator.start! do |config|
        config.map_storage_path = ENV.fetch('PROBE_MAP')
        config.compact_map = false
        config.register Crystalball::MapGenerator::CoverageStrategy.new
      end
      require_relative '../lib/a'
      RSpec.describe 'shared setup' do
        before(:context) { @value = AProbe.value }
        it('consumes only shared state') { expect(@value).to eq('original') }
      end
    RUBY
    commit(%w[lib/a.rb spec/a_spec.rb])
    @baseline = @candidate
    env = {'PROBE_MAP' => File.join(@directory, 'local.yml'), 'PROBE_COVERAGE' => File.join(@directory, 'coverage')}
    report_path = File.join(@directory, 'rspec.json')
    command = [RbConfig.ruby, '-I', File.expand_path('../../lib', __dir__), '-S', 'rspec', '--format', 'progress', '--format', 'json', '--out', report_path]
    output, status = Open3.capture2e(env, *command, 'spec', chdir: @repo)
    expect(status).to be_success, output
    map = Crystalball::MapStorage::YAMLStorage.load(Pathname(env.fetch('PROBE_MAP')))
    report = JSON.parse(File.read(report_path))
    passed = report.fetch('examples').select { |example| example.fetch('status') == 'passed' }.map { |example| example.fetch('id') }
    collection = {source_sha: @baseline, recipe: 'fixture-v1', collection_id: 'fixture-run-1', shard_index: 0, shard_count: 1, expected_spec_files: @inventory, passed_example_ids: passed}
    Crystalball::CI::MapArtifact.write(path: @maps.first, map: map, collection: collection, executed_spec_files: @inventory)
    @now = Time.now.utc
    write('lib/a.rb', "module AProbe; def self.value; 'regression'; end; end\n")
    commit(['lib/a.rb'])
    selection = predict(map_paths: [@maps.first], shard_count: 1)
    expect(selection).to include(status: 'selected', spec_files: ['spec/a_spec.rb'])
    output, status = Open3.capture2e(env, *command, *selection.fetch(:spec_files), chdir: @repo)
    expect(status).not_to be_success
    expect(output).to include('regression', '1 example, 1 failure')
  end

  it 'uses actual collection time rather than the source commit timestamp' do
    data = JSON.parse(File.read(@maps.first))
    expect(Time.iso8601(data.fetch('collected_at'))).to be_within(0.000001).of(@now)
  end

  it 'falls back when a shard is missing' do
    expect_fallback('incomplete_shards', map_paths: @maps.first(1))
  end

  it 'rejects duplicated shards' do
    expect_fallback('duplicate_shards', map_paths: [@maps.first, @maps.first])
  end

  it 'rejects mixed source revisions' do
    mutate_map { |data| data['source_sha'] = '0' * 40 }
    expect_fallback('source_mismatch')
  end

  it 'rejects an incompatible collector recipe' do
    mutate_map { |data| data['recipe'] = 'different-recipe' }
    expect_fallback('incompatible_recipe')
  end

  it 'rejects shards mixed across collection runs or attempts' do
    mutate_map { |data| data['collection_id'] = 'another-run' }
    expect_fallback('incompatible_collection')
  end

  it 'rejects incompatible tool versions' do
    mutate_map { |data| data['tools']['ruby'] = 'different' }
    expect_fallback('incompatible_recipe')
  end

  it 'rejects incompatible format versions' do
    mutate_map { |data| data['format_version'] = 99 }
    expect_fallback('incompatible_format')
  end

  it 'rejects stale evidence' do
    expect_fallback('stale_map', now: @now + 86_401)
  end

  it 'rejects future collection timestamps' do
    mutate_map { |data| data['collected_at'] = (@now + 3600).iso8601 }
    expect_fallback('future_map')
  end

  it 'does not trust a shard that self-declares a smaller complete inventory' do
    mutate_map { |data| data['expected_spec_files'] = ['spec/a_spec.rb'] }
    expect_fallback('incompatible_inventory')
  end

  it 'rejects an incomplete executed inventory' do
    mutate_map do |data|
      data['executed_spec_files'] = []
      data['spec_dependencies'] = {}
      data['passed_example_counts'] = {}
    end
    expect_fallback('incomplete_specs')
  end

  it 'rejects dependency paths outside the repository' do
    mutate_map { |data| data['spec_dependencies']['spec/a_spec.rb'] = ['../outside.rb'] }
    expect_fallback('invalid_path')
  end

  it 'refuses arbitrary object deserialization' do
    File.write(@maps.first, "--- !ruby/object:Object {}\n")
    expect_fallback('invalid_json')
  end

  it 'does not activate JSON object-creation tags' do
    payload = stub_const('JsonPayload', Class.new do
      def self.json_create(*)
        raise 'Object creation must not run'
      end
    end)
    expect(payload).not_to receive(:json_create)
    mutate_map { |data| data['json_class'] = 'JsonPayload' }
    expect(predict).to include(status: 'selected', spec_files: [])
  end

  it 'requires per-file execution counts from the producer' do
    mutate_map { |data| data.delete('passed_example_counts') }
    expect_fallback('missing_execution_evidence')
  end

  it 'rejects invalid per-file execution counts' do
    mutate_map { |data| data['passed_example_counts']['spec/a_spec.rb'] = -1 }
    expect_fallback('invalid_example_counts')
  end

  it 'rejects corrupt JSON and unavailable artifacts' do
    File.write(@maps.first, '{')
    expect_fallback('invalid_json')
    File.unlink(@maps.first)
    expect_fallback('map_unavailable')
  end

  it 'bounds total artifact input across all shards' do
    size = @maps.sum { |file| File.size(file) }
    stub_const('Crystalball::CI::MapArtifact::MAX_BYTES', size - 1)
    expect_fallback('artifact_too_large')
  end

  it 'rejects symbolic-link artifacts' do
    link = File.join(@directory, 'link.json')
    File.symlink(@maps.first, link)
    expect_fallback('invalid_artifact_file', map_paths: [link, @maps.last])
  end

  it 'rejects invalid revisions without executing shell fragments' do
    expect_fallback('invalid_revision', candidate_sha: 'HEAD; exit 0')
  end
end
