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

## Phase 3 and 4 draft builds

The menu-bar agent uses a native monthly worker, SQLite spending holds and Keychain-backed transport. Keep the agent stopped during evaluation. No paid or live-library validation was performed. Historical spending tests use synthetic ledgers because the private backup used in the first catalog rehearsal lacked monthly runs. Two additive upgrade rehearsals preserved the original tables. Full post-cutover reverse export and reconciliation remain open.

In Library, select multiple photos with Command-click or Shift. Save Collection stores ordered references in the selected month. Reopening excludes changed revisions and keeps their saved references. Best Picks sends up to 60 hash-verified, re-rendered 384-pixel previews after confirmation and returns up to 25 suggestions. Review the reasons and uncheck unwanted picks. Saving the selection retains the accepted reasons. Create Album requests a separate native confirmation before accessing Photos.

AI Search sends the typed question and fixed instructions after confirmation. Review proposed keywords and Favorites before applying. Names or locations typed into a question are part of the outgoing text. The model picker is for native text searches. Visual review uses GLM 5.3 Flash. Estimates use published Standard rates and approximate input sizes. Viewer requests are recorded separately in viewer-usage.sqlite, including unknown outcomes. Avoid resubmitting uncertain requests until billing is reconciled.

Run CoreChecks with --ui-checks in a macOS graphical session to open an isolated synthetic Library. Checks cover grid loading, minimum-size action visibility in both appearances, empty and matching searches, cancellation of AI Search and Best Picks, saving and reopening a collection, and cancelling album creation. CoreChecks without that flag exercises synthetic transport and ledger faults. Neither run needs an API key. These tests do not establish real provider compatibility, successful Photos writes, full accessibility or parity with legacy saved browser state.
