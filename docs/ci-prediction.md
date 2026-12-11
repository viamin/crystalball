# Prediction without a custom test runner

`Crystalball::CI` exports versioned JSON shards and predicts spec **files** for
explicit baseline/candidate commits. Prediction does not execute tests and has
no example limit. Continue collecting and executing through normal RSpec.

## Export a completed shard

Keep raw example rows so export can check them against RSpec's own report:

```ruby
Crystalball::MapGenerator.start! do |config|
  config.compact_map = false
  config.register Crystalball::MapGenerator::CoverageStrategy.new
end
```

After the normal RSpec command finishes, export the local collector map. Obtain
the source SHA, collection ID, immutable recipe ID and inventories from the
owning CI job; do not infer successful/full verification from a map file.

```ruby
require 'crystalball/ci'

map = Crystalball::MapStorage::YAMLStorage.load(Pathname('tmp/crystalball_data.yml'))
collection = {
  source_sha: verified_checkout_sha,
  collection_id: workflow_run_and_attempt_id,
  recipe: reviewed_collector_and_suite_recipe,
  shard_index: current_shard_index,
  shard_count: expected_shard_count,
  expected_spec_files: complete_baseline_spec_inventory,
  passed_example_ids: actual_runner_passed_example_ids
}
Crystalball::CI::MapArtifact.write(
  path: 'shard.json', map: map, collection: collection,
  executed_spec_files: actual_runner_input_files
)
```

The recipe must identify the immutable fork revision and relevant dependency,
collection, shard and test configuration. Inventories contain normalized
repository-relative `*_spec.rb` paths. The expected inventory spans the complete
collection scope; executed inventories partition it across shards, including
files with no runnable examples. Supply actual runner inputs rather than only
the files that happened to produce map entries.
Take passed example IDs from normal RSpec JSON records (`id` where `status` is
`passed`), not from the collector map. Every pass must have its own raw map row;
missing rows, including within a single file, reject export. Compacted maps
cannot establish this completeness proof. Pending examples remain unverified;
their presence and treatment belong to the producing workflow's acceptance
policy.

The JSON format records its version, source SHA, actual export time, recipe,
collection/run identity, Ruby/RSpec/Crystalball versions, shard index/count,
expected/executed inventories, per-file pass counts and file dependencies. Export checks the map's
source commit and writes atomically. It does not publish a trusted baseline.

## Predict from verified evidence

```ruby
result = Crystalball::CI::Prediction.call(
  repository: checkout_or_linked_worktree,
  baseline_sha: last_verified_green_main_sha,
  candidate_sha: exact_candidate_sha,
  evidence: {
    map_paths: downloaded_shard_paths,
    collection_id: verified_collection_id,
    recipe: expected_recipe,
    shard_count: expected_shard_count,
    expected_spec_files: verified_baseline_spec_inventory,
    max_age_seconds: owner_defined_freshness_limit,
    known_inputs: owner_reviewed_non_traced_paths
  }
)
```

Both revisions are full 40-character lowercase Git SHAs. Git compares their
trees directly, so the delta includes every candidate/integration change since
the verified baseline and ignores working-tree edits. Linked worktrees work for
both collection and prediction. Rename detection, external diff commands and
text conversion are disabled; NUL-delimited paths preserve spaces.

The caller supplies expected identity and inventory independently of the
downloaded files. The loader rejects missing, duplicate, overlapping, corrupt,
stale, future, mixed-revision, mixed-run, incompatible-version or incomplete
shards. It uses primitive JSON, regular files and bounded reads: at most 128
shards and 64 MiB total. Paths stored inside artifacts must be repository-relative
and contain no traversal, backslashes or control characters. Metadata cannot
request object construction.

`status: 'selected'` returns sorted, unique `spec_files`, plus the exact commit
pair, changed paths and content-hashed shard provenance. Changed/new specs are
included; deleted specs are removed. An empty selection is valid only when
`status` is `selected`. `status: 'fallback'` means run the full consumer scope:
`reasons` and `unknown_paths` explain unavailable evidence or unmapped inputs.
Never interpret a fallback's empty file list as permission to skip tests. Pass
selected files as an argument array after RSpec's `--` separator; do not
interpolate repository paths into a shell command.

### Reviewed known inputs

Trusted consumer policy may supply `evidence[:known_inputs]`, an array of audited
repository-relative paths whose non-traced consumers are covered separately. It
is an explicit caller-owned allowlist, not map metadata: do not derive it from
downloaded maps or candidate-controlled policy.

Every entry must be a unique, non-empty repository-relative string (at most
4,096 bytes) with no absolute path, empty, `.`, or `..` segment, backslash, or
control character. A non-array is rejected as `invalid_paths`; unsafe entries
are rejected as `invalid_path`; duplicates are rejected as `duplicate_paths`.
Those validation failures produce the usual conservative `fallback` result.

Declared paths remain in `changed_paths`. They still select every mapped
consumer; the declaration only suppresses the `unknown_inputs` fallback for
that exact changed path. Changed specs remain selected and every other unknown
path still produces a full-scope fallback. This API neither validates the audit
nor changes the consumer's required full-suite policy.

## Consumer policy

This API validates structure and compatibility, not artifact authenticity or
test results. The CI owner must authenticate the producing repository/workflow,
require every full-suite/system/coverage check to pass, bind the manifest to the
source SHA and collection attempt, and preserve the previous trusted baseline
when collection or verification fails. Recipe changes require new evidence.

Inspect `changed_paths` and apply conservative broad/full policy for schema,
migrations, dependencies, configuration, support/factories/shared setup,
JavaScript/assets and other untraced inputs. Ruby traces do not establish native,
subprocess, passive-file-read or external-data dependency completeness. The API
does not override that policy, authorize merges, refresh trusted maps or claim
selected runs satisfy full-suite coverage. Paid's integration remains shadow
mode until its measurements and recovery acceptance justify promotion.

Legacy YAML loading permits the built-in execution/tables map classes. A custom
class must be supplied explicitly by trusted caller code using
`YAMLStorage.load(path, map_class: MyMap)`; never derive this argument from an
artifact. Remote CI prediction consumes the versioned JSON format, not legacy
YAML without run/provenance/completeness evidence.

## Verification and related forks

Current validation is recorded in the [repository CI workflow](../.github/workflows/ci.yml)
and the [unreleased changelog](../CHANGELOG.md). On 2026-11-28, an isolated Ruby
3.4.13 container passed `bundle exec rspec spec features` (345 examples), RuboCop
(212 files), and the installed-gem smoke, including a JSON artifact round trip.
Focused tests cover real Git commit ranges,
linked-worktree collection, shuffled shards, invalid evidence, more than 1,000
selected files and a normal-RSpec shared-setup regression caught by selected tests.
Paid's application-level shadow measurements remain separate acceptance work.

The Git/YAML components in
[`stephenbinns/crystalball-slim` at `46b3376`](https://github.com/stephenbinns/crystalball-slim/tree/46b3376af848094aa4d1ae9fe9293ca7656b9461)
and [`sartsing/crystalball` at `b213d20`](https://github.com/sartsing/crystalball/tree/b213d20f4627e3f869dd997440a6ae703af08611)
were inspected. Both still require a `.git` directory and construct YAML map
classes through metadata-driven constant lookup. Sartsing's predictor retains
the HEAD/working-tree defaults; the same predictor path was unavailable in slim.
These components did not supply the required worktree or shard-evidence fixes.
The new CI API is an independent implementation under this repository's MIT
license; the earlier Psych keyword compatibility fix remains credited separately.

The [Paid compatibility probe](paid-compatibility.md) records JSON 2/3 checks,
real Paid shared-fixture mapping and counterbalanced local timing samples.
