# Project-call collection

`CallStrategy` is an experimental opt-in MRI collector for the normal RSpec
runner. The default `CoverageStrategy` remains unchanged.

```ruby
Crystalball::MapGenerator.start! do |config|
  config.compact_map = false
  config.register Crystalball::MapGenerator::CallStrategy.new(Dir.pwd)
end
```

Register before suite setup. The collector preserves an existing SimpleCov
session and reuses the example and shared-hook lifecycle, including updates to
maps flushed before context teardown. It does not read or reset global Coverage
snapshots for dependency collection.

Targeted events record project methods, blocks and class bodies across threads.
Discovery includes preloaded methods, procs and retained script instruction
sequences. Later compilations add conservative file dependencies. Script entry
uses a targeted source line where available. Bytecode without a positive script
entry location remains a dependency of every example; VM offsets must not cause
silent omissions. All owned traces and conservative state are released after
finalization or failed registration.

Paths are normalized and must remain within the repository directory boundary.
MRI instruction sequences and targeted TracePoint support are required. Other
runtimes are unsupported.

Execution maps do not establish constant-read, passive-data or source-inspection
dependencies. Consumers still need conservative input policy and full fallback
for unavailable evidence. Validate a complete consumer shard, application
coverage, shared-fixture regressions and collection cost before adoption. Small
probes do not establish full-suite performance or executed CI savings.
