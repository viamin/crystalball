# Paid compatibility probe

The prediction API supports JSON 2.21.2 through 3.x. JSON 3 removed the
`create_additions` option; `JSON.parse` keeps object construction disabled
without that option. See the [JSON 3 release notes](https://github.com/ruby/json/releases/tag/v3.0.0).
The prediction tests retain a payload with a `json_class` constructor trap.
The locked gem suite uses JSON 2; the installed-gem CI smoke explicitly uses
JSON 3 and exercises artifact export and loading.

## Environment and source

The 2026-11-28 local probe used Paid source from
`1ec9486d734f5d3d2f300390bd74fe660389c30c` and Crystalball library source at
`cf6848584b4eba149dc4e6b81591bc22aa5e9686`. A SHA-256 manifest verified the
unpacked library files against that fork revision. The isolated Rails container
had two CPUs, 3 GiB memory and a private PostgreSQL 16.15 database; it had no
operating database, host credentials or Docker socket mounted.

The bundle used Ruby 3.4.13, JSON 3.1.0, SimpleCov 1.3.2, TestProf 1.6.4,
FactoryBot 6.6.0 and git 3.1.1. Only the temporary container's dependency files
and an external collection hook changed. Git metadata was omitted from the
copied Paid source; the hook explicitly supplied the source revision.

The existing `spec/services/containers/git_operations_spec.rb` ran through
normal RSpec, with its existing TestProf shared project context, FactoryBot
records, transactional fixtures and tenant handling. Collection used raw example
rows and `dump_threshold = 1`. All 168 examples passed with seeds 493 and 17
in both modes. All 168 map rows included `app/models/project.rb` and
`spec/factories/projects.rb`. Export verified the actual RSpec JSON passed IDs
and round-tripped a 5,453-byte scoped JSON artifact. The prediction API's 38
examples also passed against the Paid bundle with JSON 3.1.

## Timing

[Raw measurements](paid-compatibility-measurements.json) retain execution order
and the available timing precision. Each elapsed sample includes Bundler,
boot, tests and finalization. Both modes retain SimpleCov and load Crystalball;
only map collection changes. The same private database is reused with normal
transactional test cleanup.

| Order | Seed | Collection | Elapsed seconds | RSpec seconds |
| --- | --- | --- | --- | --- |
| 1 | 493 | Enabled | 64 | 51.88 |
| 2 | 493 | Disabled | 52 | 40.20 |
| 3 | 17 | Disabled | 55.03 | 40.56 |
| 4 | 17 | Enabled | 49.83 | 41.84 |

The first pair used whole-second timestamps; the second used a monotonic clock.
The opposite elapsed differences show substantial warm-up/contention noise.
These four samples establish scoped compatibility, without establishing Paid
full-suite overhead, CI latency savings or a selection rollout decision.

For a repeat, use a disposable Paid checkout and private test database, keep
coverage enabled, register `CoverageStrategy` after Paid's `spec_helper` starts
SimpleCov, disable compaction, and retain the normal RSpec JSON formatter. Run
the same spec file and seed with collection enabled and disabled in reversed
order. Supply the actual passed reporter IDs when exporting. Full CI remains
authoritative; a scoped compatibility map cannot serve as its trusted baseline.
