# Project-line collection

`LineStrategy` is an opt-in MRI collector for the normal RSpec runner. It uses
project-file line events instead of copying global Coverage results for each
example. The default `CoverageStrategy` is unchanged.

```ruby
Crystalball::MapGenerator.start! do |config|
  config.compact_map = false
  config.register Crystalball::MapGenerator::LineStrategy.new(Dir.pwd)
end
```

Register before suite setup. The strategy preserves the existing SimpleCov
session and reuses CoverageStrategy's shared-setup tracking, including updates
to maps flushed before context teardown. It does not infer constant reads;
consumers still need conservative handling for inputs that execution maps do
not represent.

The collector discovers loaded project methods and procs and observes later
project compilations. Each target includes its nested code. Line events from
all threads count toward the active example or shared hook, as with global
Coverage. Paths must be within the configured repository directory boundary.
The collector uses Ruby's absolute instruction-sequence paths for code loaded
through relative paths. Empty code objects need no trace.

MRI instruction sequences and targeted TracePoint support are required. Other
runtimes are unsupported. Registration failures and finalization disable all
owned traces. Callers must treat unavailable or incomplete collection as a full
test fallback rather than accepting a partial baseline.

A private Paid experiment ran 227 identical examples in 30.46 seconds with the
native collector, 5.73 seconds with a targeted-line prototype, and 3.69 seconds
without collection. That sequential small workload establishes neither
whole-suite performance nor complete dependency safety. Validate the pinned
implementation against the consuming application's full shard and coverage
contracts before adoption.
