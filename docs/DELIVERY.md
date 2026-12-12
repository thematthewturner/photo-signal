# Rebuild verification log

## Safety and packaging

The pre-rewrite tree is preserved on `wip/pre-rewrite-snapshot`. Phase 0 changes the paid worker to one in-flight request and an unconditional $35 maximum including prior reservations. It pauses on the first uncertain or failed request. An explicit resume skips unknown versions. A clean quit preserves watch and an interrupted session reopens paused. The viewer maps temporary ordinal picks back to its local allowlist. It strips image metadata and records search usage before parsing replies.

The package has two application entry points, a Swift 6 core, a temporary compatibility target and a synthetic check executable. Build output is external. Packaging uses explicit resources, fresh staging, one signing pass and signature verification. Existing inventory, OCR, browse, filters, saved collections, album confirmation, profile, feedback, training, ranking, proof and Mpix paths remain in the tree. The live concurrency benchmark now serializes requests. Parallel workload comparisons need mocked transport.

Settings can save a key to the existing service, preview a fixed-field diagnostic report and inspect a copied catalog for SQLite consistency and billing gaps. Inspection is preliminary. It does not migrate data, modify the source or authorize spending.

### Repeatable checks

- Run the commands in the README checks section. CoreChecks exercises malformed and missing preferences, clean and interrupted exits, stale callbacks, failed settings writes, diagnostic fields, valid and broken synthetic ledgers and read-only inspection.
- Python coverage includes reservation visibility before dispatch, a conflicting worker, historical cap, timeout quarantine across changed JPEGs, usage on invalid search replies, preview metadata stripping, scoped picks, resource declarations and the original tests.
- Run `/usr/bin/python3 -B scripts/benchmark_search.py` on macOS to repeat the 50,000-item fixture. While the release build was running, the existing command returned medians of 112 and 222 ms versus 104 and 216 ms at review. The queries are unchanged. Repeat on an idle host before interpreting differences.

### Release boundary

No live-library or Keychain mutation, paid calls, installation, or login changes during verification. Keep installed products in place. Before any later trial, drain both products and verify offline backups of both apps, browser state and the complete catalog. Do not run two agent versions. Retain holds and user edits made after any backup. The reverse migration and real-copy rehearsal in ARCHITECTURE remain release gates. A previous app bundle alone is insufficient for rollback.

## Native Library preview

Choose Library from the viewer or press Command-1. The new window supports per-month local FTS, favorites, zoom, keyboard selection, Space to inspect, hash-checked previews and background decoding. The original viewer retains collections, AI and album actions. This is an opt-in read-only view of compatible catalogs. It depends on the current jobs schema and pages through live query results, so refresh after concurrent indexing.

The optimized Swift first-page benchmark used a synthetic 50,000-item month, 200 returned records, one warm-up and 20 iterations. Median / p95 in milliseconds were 0.96 / 1.28 unfiltered, 6.82 / 7.98 for 5,000 matches and 23.47 / 27.40 for 45,000 matches. Reproduce with `swift run -c release --scratch-path "$HOME/Library/Caches/PhotoSignalBuild/swift" CoreChecks --benchmark`. This excludes display time, totals and preview decoding. It is a different workload from the legacy full command. UI targets remain unverified.
