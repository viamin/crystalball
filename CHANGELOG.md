## master (not released yet)

- Use patched Rails 8.0 dependencies for development and tests.
- Require ruby-git `~> 5.7.2` at runtime; this is incompatible with ruby-git 3.x.
- Raise `Crystalball::Predictor::NoCommonAncestorError` when requested revisions have no common ancestor.
- Add experimental opt-in `CallStrategy`; `CoverageStrategy` remains the default.
- Add the caller-owned `evidence[:known_inputs]` allowlist for audited CI inputs;
  unsafe or duplicate paths retain conservative fallback. See
  [CI prediction](docs/ci-prediction.md#reviewed-known-inputs).
- Map storing structure reworked. Map size should be times smaller.

## Version 0.6.0

- Add ModifiedSupportSpecs predictor
- add support of schema changes for Rails apps via TablesMapGenerator
- add ParserStrategy
- Allow config values overriding with ENV variables
- Rework map expiration check to use timestamp stored in metadata
- Switch to MIT license
- Change prediction limit behavior. Now it prunes prediction to fit the limit
- Improve logging.
- Add separate strategy for FactoryBot
- Minor bugfixes

## Version 0.5.0

- initial release.
