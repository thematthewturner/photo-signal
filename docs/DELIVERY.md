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

## Phase 5 candidate a713b2d

The [push workflow](https://github.com/thematthewturner/photo-signal/actions/runs/49163625041) passed. On macOS 27.2.1, the release build passed CoreChecks and the synthetic Library window checks through opening Highlights. Both bundles passed strict deep signature verification after copying to a private local build directory. These are ad hoc signatures for local evaluation. No installation, automatic indexing, paid requests or real photo changes are part of this verification. The full products still target the normal application support location and should only be exercised with an isolated account and copied data.

Highlights offers a two-column yearly Top 25, a dark appearance, variety controls, keeper feedback and personalized ranking. Ratings can be imported from a training JSON or exported to a new file. Review unversioned matches carefully. Missing and conflicting references are skipped. Keep the original file for reconciliation. On synthetic examples, default scores were 92, 63 and 51 and fitted scores were 77.5, 48.55 and 25, matching the reference script. This does not establish matching results on the entire collection.

Select Print from the grid or gallery. iCloud retrieval is opt-in per batch. The native proof uses the current render, checks for detected faces and offers full-frame fit. A verified 8×10 sRGB JPEG is written after approval. The summary reports skips, borders and resolution. Offline checks cover synthetic framing, missing or invalid data, insufficient resolution, color profile, exact duplicate output and cancellation. The native proof does not yet reproduce the optional RawTherapee edit, Smartcrop composition, or near-duplicate workflow. Keep the legacy tools. No real photo render was requested.

### Search and window measurements

Apple M2, macOS 27.2.1, 60 Hz maximum reported refresh, optimized CoreChecks. The synthetic benchmark now uses a real SHA-256 digest and a shared 16×8 JPEG. Run CoreChecks with --benchmark for query timing and --grid-benchmark in a graphical session for each window trial. Database creation precedes timing. Filesystem caches were not flushed. All measurements use 50,000 rows and a first page of 200.

| Workload | Legacy command p95 | Native query median / p95 | Native input to first decoded result, range of ten p95s |
|---|---:|---:|---:|
| 5,000 matches | 126.0 ms | 5.71 / 5.89 ms | 15.64–22.00 ms |
| 45,000 matches | 260.8 ms | 21.01 / 22.58 ms | 31.49–37.74 ms |

Each window trial alternates queries, discards one warm-up per term and times 20 samples per term. The UI timer includes assigning search text, notifying the delegate, populating the grid and flushing the first decoded cell to Core Animation. It excludes physical display scanout. The legacy command includes different schema, synchronization, count and JSON work. These measurements are not an end-to-end speedup ratio.

From Library show to first decoded cell, ten separate processes measured 270.51, 99.41, 95.88, 106.25, 94.78, 88.62, 90.95, 94.09, 93.01 and 88.45 ms. AppKit was initialized before timing. Full cold launch, realistic preview workloads, missed frames, RSS plateau, idle CPU and wakeups remain unverified.

## Expanded private rehearsal

Run `python3 -B scripts/rehearse_catalog.py --local-backup /path/to/CoreChecks` against the fixed, quiescent local backup. It opens SQLite only on disposable copies outside the synced workspace. It stages WAL and journal data, creates SQLite backups, and checkpoints the staged destinations so the read-only reader does not need to create a missing WAL index. It suppresses native output and keeps comparison material inside the temporary directory.

Two cycles passed on the private backup. Existing catalog tables including FTS and vector data matched. The monthly databases were shadow-read and their logical dumps compared before and after each catalog cycle. Independent Python and Swift checks agreed on per-ledger and global attempt counts, settled charges and pending reservations, using outward rounding to nanodollars. This extends the earlier catalog-only test. It does not exercise paid dispatch, the live catalog or a production switch.

The offline reverse-copy test in `tests/test_rehearsal.py` covers an additive catalog with post-upgrade writes, current monthly ledgers, legacy collection membership plus native ordering and reasons, and separate ratings and viewer databases. It checks failure before publication, retry, and rejection of a reduced historical charge. The disposable result is marked READ_ONLY_RECOVERY and paused. Both current indexing implementations reject this marker. Older external binaries may ignore it. Never install this directory or use it to resume spending. Browser state, external artifacts, full app and launcher restoration, and real post-cutover changes are still outside this rehearsal.

## Viewer archive transfer

With the original local viewer open, use Export Viewer Archive in the Photo Signal menu to save private JSON to a new file. Import Open Viewer Collections previews the same data directly. Import Viewer Archive reads the exported format. Only recognized Photo Signal keys visible to the open viewer are included. Storage from other browsers or origins is separate. Keep the original storage and any independently exported feedback.

Review the count of references before confirming. The older viewer saved identifiers without a per-photo revision. Import binds available identifiers to the current indexed revision and preview hash. Unavailable references stay unresolved and cannot be selected for a Photos operation. Selections appear as named collections. Ordered membership and available selection reasons are retained. The full storage values including recipes, prompt drafts and grading records are archived locally. Import never executes a recipe. Reimporting the same archive is a no-op.

The native tests use an ephemeral WebKit store and synthetic catalog. They verify origin checks, exclusion of unrelated storage, preservation of opaque fields, prior key formats, duplicate import and stale review rejection. Recovery copies retain the archive bytes. Rewriting the original WebKit store is outside this test and no real browser state was opened or replaced.

## Recovery billing checks

The offline reverse exporter preserves the monthly inventory alongside the native billing guard. On drained copies it checks exact monthly counts and reconstructs the identity and state of each guarded attempt before export and again on the staged output. A mismatch requires manual reconciliation. The synthetic rehearsal rejects a missing guard, a reduced post-upgrade charge and a deleted unknown hold before publishing recovery files. The 37 local Python tests passed. This check cannot detect a coordinated rollback of every record to the same older generation without an independent newer baseline. Keep both generations and leave recovery paused.

## Private legacy recovery rehearsal

The private backup passed two catalog upgrade and downgrade cycles followed by offline reverse export into a fresh recovery directory. The recovered catalog matched the baseline table digests, and all 229 monthly ledger dumps matched. Native inspection agreed with the independent Python totals for attempts, settled spending and holds on recovery. The script checked the read-only marker and paused settings with backfill disabled. Temporary generations were discarded.

This run used a pre-native backup without an inventory or billing guard. The legacy rehearsal now rejects either file to prevent incomplete staging. The local suite passed 38 tests. Post-upgrade changes and native guard failures have synthetic coverage only. The private run did not restore apps, login items or external viewer state.

## Offline product rollback

Run `python3 -B scripts/rehearse_products.py "/path/to/candidate-products"` on macOS. The candidate directory must contain both signed products. The rehearsal stages the installed pair, substitutes the candidate pair in temporary storage, retains the candidate, then restores both previous apps. It verifies bundle identifiers, executables, strict deep signatures, file hashes and modes. The installed legacy Indexer failed strict verification due to an added Python bytecode cache. Only temporary copies omit generated __pycache__ directories. Their original signatures verified without re-signing. The installed Indexer still has the extra file.

The rehearsal passed with candidate 46abbbb and the existing legacy LaunchAgent. The original plist bytes were archived temporarily. The recovered launcher pointed to the isolated pair with Disabled true and RunAtLoad and KeepAlive false. It stayed outside LaunchAgents. No apps launched, no login services changed and temporary files were discarded. All 41 Python tests passed. This separate rehearsal does not establish that macOS login registration, process draining, or a combined catalog and app cutover works. Keep startup disabled and spending paused pending verified handover.

## Library workspace and organization

The Library now has a dark sidebar, photo grid and selection inspector. New Folder and New Tag include the selection or create an empty group. Folders & Tags shows global counts, adds or removes selected asset references and filters within the displayed month. All in Month clears the filter, favorites and search. Groups are flat and local. They never move originals. Recovery snapshots organization.sqlite. Groups created on a private copy stay there and are not automatically imported elsewhere.

Launch only the viewer with `open -n "/path/to/Photo Signal.app" --args --private-library` for the fixed PhotoSignalLocal private Library copy. This bypasses the legacy launcher and disables Highlights, printing, paid tools and Photos album creation. The inspector reads existing captions. The release core checks, synthetic UI checks including group creation and inspector caption, and 41 Python tests passed. Both bundles verified with local ad hoc signatures.

The pre-redesign release test `CoreChecks --grid-benchmark --scroll` advanced by 25 positions per display callback across 50,000 synthetic entries three times. The first pass waited 470 callbacks for pagination, later passes zero. The maximum callback gap was 16 ms and no skipped display intervals were inferred. RSS after each pass was 309, 370 and 224 MiB with a 415 MiB process peak. This measures callback timing with a repeated tiny JPEG. It does not verify compositor presentation, realistic decoding, idle behavior or performance of the redesigned workspace.

## Sidebar and inspector verification

The sidebar lists folders and tags independently, including groups with identical names. Selecting one filters the current month. All in Month clears it. The inspector shows local memberships for a single selected photo. Release core and UI checks passed, including creation, inspector display and sidebar navigation at compact size.

One redesigned release run on macOS 27.2.1 at 60 Hz measured 238.08 ms from Library show to first decoded cell after AppKit initialization. Warm input to first decoded cell p95 was 18.11 ms selective and 33.08 ms broad. Three passes of the same 50,000-entry repeated-JPEG scroll replay measured 440, 394 and 394 MiB resident after settling, with a 456 MiB peak throughout. Pagination waited 468 callbacks on pass one and zero thereafter. Maximum callback gap was 16 ms with zero inferred missed intervals. This is a synthetic grid measurement. Full cold launch, first complete page, realistic image decoding and actual frame presentation remain unverified.

## Progressive grid previews

On Mac14,2 running macOS 27.2.1 at 60 Hz, run release CoreChecks with `--grid-benchmark --textured` and again with `--scroll` added. Each fresh process creates 50,000 synthetic entries sharing 127 JPEGs averaging 288,578 bytes, alternating 768 × 512 and 512 × 768. Generation warms filesystem caches. The scroll advances 25 positions per callback. Readiness counts visible cell samples with image contents at callback time, including pagination waits. The optimized probe also verifies actual image dimensions after settling.

| Measurement | Single 480 px decode | 192 px then 480 px |
|---|---:|---:|
| Library show to first decoded cell | 262.22 ms | 195.06 ms |
| Selective input to first cell p95 | 31.84 ms | 19.11 ms |
| Broad input to first cell p95 | 40.83 ms | 34.64 ms |
| Ready cell samples by pass | 47%, 38%, 38% | 99%, 99%, 99% |
| First pass pagination wait callbacks | 465 | 414 |
| RSS after each pass in MiB | 264, 291, 291 | 152, 170, 134 |
| Peak RSS in MiB | 302 | 176 |

Both runs inferred zero missed callback intervals. The new grid schedules refinement after 80 ms, checking generation and reuse token before displaying results. Only the refined images enter the grid cache. All 16 visible cells reached 480 px within the one-second settling period after each optimized pass. These are single-process comparisons per mode with synthetic textures. They do not measure real-photo presentation, a full cold launch or the complete first page. Both signed products, native checks, synthetic UI and 41 Python tests passed.

## Local filters and native profile

Use Filters beside the Library search field to combine image type, orientation, exact person and exact camera model with the current month, keywords, favorites and group. The People field only accepts matches from confirmed or Apple Photos sources. Image type uses the saved classification. Reset Filters preserves the other search controls. All in Month clears all constraints. Local fields are never appended to remote requests. AI Search still transmits the explicitly reviewed text typed into the search field.

The chart button opens a local read-only profile across active photos in the whole catalog. Coverage counts recognized image types matching the stored modification revision. It does not validate preview files or prove that the index covers every asset in Apple Photos. The existing detailed legacy report remains available.

The release core, UI and 41 Python checks passed locally. The previous GitHub debug run stopped on a saved collection assertion. The UI harness now explicitly commits dialog text, verifies the selection and separately checks count and title. The filter test waits for the filtered response before reset. Three successive local debug UI runs passed after these changes. Hosted results are tracked on the draft PR.

## Held request review

Pause the Indexer, allow active work to drain, then choose Review held requests. The menu lists unresolved reservations by ledger and attempt number, including retained decisions. Review Selected and Keep Hold record an explicit decision to retain the full reservation indefinitely. Close or Cancel leaves the review unchanged. This action never releases funds, retries, changes consent or changes the job status. Provider reconciliation and paid retry are unavailable in this flow.

The review uses the global worker lock while reading and rechecks the identity, amount and pending decision before committing to a separate hold-review.sqlite. Recovery snapshots that database. The native crash test exercises cancellation, explicit retention, stale decision rejection, persisted hold amount, worker contention, recovery refusal and continued quarantine. Local release core and Library UI tests, 41 Python tests and both product signatures passed. The menu itself has not been exercised against a running Indexer.

## Indexer menu verification

The same AppKit menu controller used in the Indexer now runs in the synthetic UI suite independent of startup, scheduling, login and Photos. The release suite exercised cancellation, confirmation, unchanged reservation amount and reopening a retained request. Three successive debug UI runs also verified that review becomes unavailable during an active dialog and that confirming after the coordinator leaves the paused state records no decision. Both products verified and all 41 Python tests passed. This isolates the menu and ledger, without exercising a live menu bar agent.

## Print comparison and packaged Indexer

Native print proofs compare 32 × 32 sRGB render samples before framing. The maximum mean channel difference must be at most 4 on the same dated day or 1.5 otherwise, with aspect ratio difference below 0.02. Matches warn by default. Opt into skipping before choosing a destination. Only successful saves participate. The report includes duplicate skips, white borders and below-optimal counts. Synthetic tests cover color thresholds, date and aspect differences. Core Graphics high-quality sampling can differ from Pillow BOX. No real Photos export or RawTherapee comparison was performed.

The signed Indexer executable now accepts `--offline-self-check`. This path bypasses the menu delegate, scheduling, login and Photos access. It generates one synthetic JPEG and manifest in a disposable directory and uses the packaged contract and a non-networking transport. Two passes through the native worker with missing consent settings returned paused. Catalog inspection confirmed one asset and zero attempts, spending and holds. The local release checks, UI and 41 Python tests passed. CI also runs the signed executable after packaging.

## Never-run-only handover

The native worker excludes prior attempts and successful jobs across all monthly ledgers, including inactive entries. Both matching asset identifiers and matching preview hashes block another reservation, including within a batch. A catalog classification blocks a fresh request even if the revision and preview changed. Verified unchanged results remain reusable. Mismatches stay out of paid dispatch and may appear as gaps. An attempt without a corresponding job prevents indexing. The viewer directs legacy worker launches to the standalone Indexer. Its separate new-items consent file prevents inheriting a previous generation’s Watch choice. First launch stays paused. Watch or Backfill is a separate spending decision.

The default viewer opens the native Library. The existing legacy viewer remains available. The user-authorized replacement preserved both original bundles and a verified private file backup of the application data, WebKit and launcher. Backup copies were checked with WALs. Both replacement apps passed strict signature checks. The installed Indexer passed its offline self-check. No live indexing or paid requests were started. Native tests include a changed revision with regenerated preview, cross-month asset and hash checks, and eligibility of an unseen item. Do not restore a historical catalog over newer spending records.

## Menu bar dashboard

Open the Indexer normally or left-click the stacked photo icon to see the month ring, queue, estimated budget and actions. Right-click or choose the ellipsis for the full menu. Dashboard opens the larger status view with technical details. The compact view uses monthly progress snapshots, which can lag the authoritative SQLite spending checks. Backfill still requires explicit confirmation. The offline preview uses sample figures and bypasses the coordinator, login and network. Right-click Demo to quit the preview.

Release checks verified the signed popover rendered in sample mode, the packaged Indexer remained paused, and the native and Python suites passed. The prior analysis hash is now excluded from new reservations alongside the current preview hash. A synthetic alternate-asset test verifies this exclusion.

## Reservation exclusion audit

Use `python3 -B scripts/check_exclusions.py --synthetic /path/to/CoreChecks` for CI. On the private Mac only, replace `--synthetic` with a pre-install backup directory under Library/Developer/PhotoSignal/Backups. The helper stages each monthly SQLite file with its sidecars. It never reads the active catalog or supplies a transport. The test opens a new disposable probe month and denies authorization unconditionally.

The private run passed across 229 monthly histories. Each historical job with a recorded attempt, a prior classification or an attempted status was challenged with a new revision and preview, then its preview and available original analysis hash were challenged under a new asset ID. The native reservation gate rejected these requests for review. A new random pair tested the consent or budget boundary. Python and Swift agreed on attempts, spending and holds. The probe month remained empty and every original monthly logical dump matched after testing. This verifies exclusion against the backed-up ledgers. It does not identify photos newly added since the backup or authorize a live scan.

## Library position

The Library saves the unfiltered month, first visible grid index and thumbnail size in library-position-v1.json at scroll end, close or termination. The file excludes photo identifiers, captions and search terms. Reopening restores the grid row by ordinal, so a changed sort order can put a different photo there. A missing month falls back to the latest available month. Corrupt preferences are ignored.

The synthetic UI test opened a 50,000-entry month, scrolled to a second page, changed thumbnail size and closed. After adding a newer month it reopened to the original month with the target visible. Native release, UI, offline signed Indexer and 41 Python checks passed. No live replacement was performed for this change.

## Saved reports and current activity

The percentage is the displayed month’s saved count divided by its total, rounded to a whole percentage. It is independent of the current worker state. The menu, tooltip and dashboard label the saved monthly report with its own timestamp. The activity label comes from the coordinator. Missing or malformed timestamps never default to the launch time. Offline tests cover paused, watching, scanning, indexing and draining states, both timestamp formats and absent reports. The signed popover rendered in preview mode.

### One-photo menu action

Click the stacked-photo icon and choose **Index one new photo**. This checks recent months, including months with unchanged fingerprints. Preparing a month can update local metadata and download missing previews from iCloud. The action allows up to one paid Fireworks preview request under the existing cumulative cap. It returns to Pause after a save, an error, or exhausting eligible photos. It does not schedule Watch or Backfill. Reopen the menu for status, then refresh the corresponding month in Library.

The release worker test used two synthetic records and three invocations. Monthly progress, attempts and mock dispatch counts showed one new request, one more, then zero. Both assets had local metadata after the first pass. The signed offline popover rendered, native and UI checks passed, and all 41 Python tests passed. The user-authorized Indexer replacement was backed up and relaunched paused. A live classification has not been verified.

### Library refresh recovery

Refreshing a populated month keeps the current results visible while reading replacement rows. The viewer reselects unchanged photos and keeps the current search. A failed read leaves the previous results visible with a retry message. The synthetic AppKit test selected a search result, moved the fixture catalog offline, verified failure and selection preservation, restored the catalog and refreshed successfully before creating a folder and tag. Release core and UI checks, 41 Python tests and both offline Indexer checks passed. This build was staged separately from the installed apps.

### Viewer usage during offline recovery

The reverse exporter now verifies Library AI requests separately from the monthly Indexer ledgers. Every baseline request must retain its identity, status, token counts and estimated amount. The staged recovery must match all current records, including unresolved requests and responses that failed validation. Changed baseline records require manual reconciliation. An absent record from both supplied generations cannot be detected.

The synthetic post-upgrade test rejected a missing database, a reduced estimate, a deleted unresolved request, a negative estimate and loss of a newly added unresolved request during staging. A clean retry preserved all four fixture rows. All 41 Python tests passed. The recovery remains read-only. This check does not establish a combined app and data rollback or authorize paid execution.

### Combined offline recovery

Run `python3 -B scripts/rehearse_catalog.py "$CHECKS" --local-backup --products "$BACKUP" "$CANDIDATE"` with a release CoreChecks binary, the archived pre-replacement directory containing Applications and Library/LaunchAgents, and a signed candidate pair. Use local private storage. This takes several minutes and creates disposable copies only.

Candidate c349afb passed two upgrade cycles and combined recovery against the local catalog backup and 229 monthly ledgers. The archived Indexer contained a generated Python bytecode cache that caused raw signature verification to fail. The copy routine excludes generated caches. Both restored copies passed strict macOS signature verification and matched the archived manifests excluding caches. The archived launcher was retargeted with startup disabled. Both settings files were checked paused after the temporary directory switch. The catalog inventory, monthly ledger hashes and independently calculated charges and holds matched. A synthetic rating, a validated viewer request and an unresolved viewer request added after the upgrade survived recovery. All 42 Python tests passed including rejection of missing read-only markers and active settings.

This is a read-only recovery rehearsal using a legacy catalog backup and a separately archived app pair. It does not exercise production switching, crash recovery between directory renames, launching the restored apps, login registration, or replay of new paid Indexer attempts on private data. Synthetic monthly ledger changes remain covered by the separate exporter test. Keep paid execution disabled on recovery copies.

### Fresh Library processes and idle scheduling

On Mac14,2 with macOS 27.2.1, run `python3 -B scripts/measure_launch.py "$CHECKS"` with release CoreChecks in a graphical session. The parent starts the clock before spawning each process. The child starts AppKit, opens the native Library, waits for the first decoded cell, displays the window and flushes the transaction. The 50,000-row fixture uses 127 textured JPEGs averaging 288,578 bytes. The first run took 1,051.27 ms, above the 1 s target. The other nine had median 213.94 ms. A second ten started at 208.46 ms with subsequent median 215.33 ms. All 19 subsequent launches fell between 201.22 and 220.68 ms. No OS cache purge or reboot occurred. This measures the Library test executable, excluding Finder, the installed viewer delegate and physical display presentation.

The Indexer's five-second progress timer now exists only during work. Watch uses a single deadline between scans. Pause and quit cancel timers. Synthetic AppKit checks cover a due Watch timer, cancellation and transitions to idle. The signed apps, native checks, UI checks, 42 Python tests and offline Indexer checks passed.

### Native frame comparisons

Open Highlights, mark two cards with Compare, then choose Compare (2/2). The selection order determines left and right. Use Left Arrow, Right Arrow or T for a tie. Both current previews must load. The vote stays in keeper-ratings.sqlite, keyed to both identifiers, hashes and revisions. A vote is independent of the individual keeper labels used in training. The individual ratings export does not include votes. Keep the existing HTML reviewer for its comparison reports and JSON workflow. Print selections now retain only unchanged photos across ranking refreshes.

Release tests checked a fresh read, reversed order, tie, duplicate rejection, unavailable frame and preservation of the last valid choice. The synthetic AppKit window loaded two previews, accepted the T shortcut and saved a tie. The offline exporter test preserved votes for two revisions. Native and UI checks, all 42 Python tests and both signed Indexer checks passed. No Photos access or Fireworks call was used.

### Thirty-minute idle samples

On Mac14,2 with macOS 27.2.1, the installed paused Indexer from 10c99e8 ran for 1,800.13 seconds with no coordinator state timestamp change. CPU averaged 0.02518% of one core. The sampler recorded 360 interrupt wakeups, 15 package idle wakeups and 14.48 MiB maximum sampled RSS. The five-second progress timer was still present in that build.

The replacement timer linked alone into a Foundation process ran for 1,800.14 sampled seconds with one synthetic Watch deadline at 900 seconds. Its one-callback assertion passed. CPU averaged 0.00015%, with one interrupt wakeup, zero package idle wakeups and 5.83 MiB maximum sampled RSS. This excludes AppKit and scan work. It does not establish whole-app savings. A full candidate measurement remains open. Use the paused baseline as a provisional regression check, aiming below 0.03% average CPU and below 15 MiB sampled idle RSS on the same hardware after settling. Sampled memory is not a continuous peak.

Compile outside the repository and run only the isolated timer probe with the following commands.

```sh
W=$(mktemp -d)
clang -Wall -Wextra -Werror scripts/measure_idle.c -o "$W/measure_idle"
swiftc -O -package-name PhotoSignal -module-cache-path "$W/modules" Sources/IndexerTimer.swift scripts/IdleWatch.swift -o "$W/offline-watch"
"$W/offline-watch" &
worker=$!
sleep 2
"$W/measure_idle" "$worker" 1800 && wait "$worker"
```

### Print composition and optional development

The signed viewer bundles the MIT-licensed smartcrop.js 2.0.5 from the existing locked print dependency, including its license header. JavaScriptCore runs the hash-checked script on a local 384-pixel preview with detected face boosts. Face constraints override composition. White fit bypasses Smartcrop. Neither Node nor a network connection is needed for composition.

Choose Auto edit with RawTherapee to develop the cropped image before adding borders. This optional control requires the RawTherapee app in Applications. Local PNG and TIFF intermediates use a private temporary folder, removed on normal return or error. The correction uses bounded exposure, neutral color, tone, sharpening and conditional noise reduction. Review each proof before saving. Keep the existing CLI for custom per-rank profiles. Resampling and color management can differ from Pillow. Bitwise parity and personal-photo results have not been verified.

Release CoreChecks --rawtherapee passed using the local renderer on synthetic images. Tests covered off-center composition, altered script rejection, face safety, exposure limits, actual brightness change, white border retention and verified sRGB JPEG output. Both signed products, native UI, 42 Python tests and offline Indexer checks passed. The viewer resource matched the pinned script. No live prints were generated.

### Local replacement and startup checks

The installer checks both candidate bundle identities and signatures in a private staging directory before touching either application. Previous bundles remain in a unique archive. Failed final verification restores the original pair. An interrupted replacement can be recovered by rerunning the installer with both applications stopped. It reverses incomplete renames and stops before another attempt. This is process-interruption recovery, not atomic publication across two paths. It does not restore application data or reverse login configuration changes.

On disposable paths the installer replaced the signed f9f29c4 pair with the measurement build, verified both installed signatures and preserved the exact prior manifests. All 46 Python tests passed. Fault tests cover rejection of the second staged signature, failed final verification, retaining earlier generations and interrupted replacement at each rename. No installed bundle was changed. The packaged offline coordinator check creates a new temporary root, disables interaction, bypasses login services and refuses all scan starts.

### Candidate 97328d9

The archived ZIP is Photo-Signal-97328d9.zip in the local Library/Developer/PhotoSignal/Releases folder. The extracted files matched the staged folder and both macOS signatures and executable SHA-256 checks passed. See [local release guide](LOCAL_RELEASE.md). No application was installed in this verification pass.

The signed Indexer ran with `--offline-idle-check --half-hour` on Mac14,2 with macOS 27.2.1. The actual coordinator and AppKit status item used a disposable empty root with actions, login services and dispatch blocked. Over 1,800.15 seconds, CPU averaged 0.00329% of one core. There were 14 interrupt wakeups and one package idle wakeup. RSS peaked at 68.12 MiB in the early sample and ended at 5.00 MiB. The first minute exceeded the provisional 15 MiB settled target. Every sample from minute six onward stayed below it. The old installed agent had 360 interrupt wakeups over 30 minutes. Its existing data and different startup state make this an indicative comparison. The separate simulated Watch probe covers scheduling only. No automatic indexing was enabled.

The same signed pair passed the combined private backup rehearsal with two upgrade cycles, catalog and ledger comparisons, independent spending checks, synthetic post-upgrade edits, restored signatures, disabled launcher and paused recovery. This verified copies only. Production app switching and using the older apps with the recovered records remain unverified. CI job 152833054798 was cancelled without step logs. A rerun was requested.

[Candidate CI rerun](https://github.com/thematthewturner/photo-signal/actions/runs/49625783108/job/152865957323) passed, including both packaged Indexer checks and the synthetic launch benchmark.

### Keyboard and accessibility checks

The Library supports Command-F to focus search and Command-R to refresh. Space and Return inspect the first selected grid item in display order. Escape dismisses inspection and restores focus to the grid. An accessibility press inspects the current cell after confirming its index and photo still match. A second activation while the sheet is open is ignored.

The release AppKit test exercised the search focus, refresh recovery, accessible grid, favorite and caption labels, accessibility press, Space, Return, Escape and focus restoration. The synthetic RawTherapee proof, native tests, all 46 Python tests, signed Indexer self-check and popover checks passed. This does not verify spoken VoiceOver output or every control in the application.

### Ratings and comparisons transfer

The native Ratings menu now includes revision-bound comparison votes in its private JSON export. A file may contain comparisons alone. Older individual keeper examples still import. Pair votes require both current identifiers, hashes and revisions. Import previews existing and unavailable comparisons separately. A changed reference during confirmation aborts the write transaction. An intervening local choice takes precedence.

The release suite exercised a votes-only round trip, a tie in reversed display order, duplicate import, malformed and duplicate votes, a changed revision, mixed import rollback and a conflicting newer choice. Individual ratings still produce the reference personalized ordering. Both signed products and offline AppKit, RawTherapee, Indexer and 46 Python checks passed. These are native file transfers. The legacy HTML reviewer's position-based pair format and reviewer reports remain separate.

### Legacy ranking review bridge

Highlights accepts an HTML review page together with its ratings JSON through Review Legacy Ratings. The importer recomputes the original ordered photo-list digest, validates pair indices and choices, and decodes only the embedded JSON. The five-method report uses the original scores and groups the top ten by year. It counts only answered, decisive votes for pair agreement. Keeper-only import bypasses pair writes. Original photo revisions and pair order cannot be authenticated from the old digest. The confirmation screen discloses both limitations.

Synthetic release coverage exercised a reversed preference, a tie, a forced keeper, keeper-only import followed by a vote-only import, score agreement, mismatched versions, invalid winners, out-of-range indices and duplicated payloads. The signed builds passed native checks, keyboard and AppKit tests, synthetic RawTherapee proofing, offline Indexer checks and 46 Python tests. The file picker was not exercised against personal review data.

### Compatibility snapshot publication

The compatibility viewer stages the HTML, allowed identifiers, month, scope and curation payload under one private directory, then publishes the directory with an atomic exchange on macOS. The first publication uses a rename. A single build lock covers library and CLI calls. Independent read transactions check source revisions and analysis hashes against the catalog. The former flat files remain available as fallback before the first new publication. Generated pages carry a generation identifier. The viewer pins its month and allowed IDs together, and the curation helper rejects a different generation before reading credentials.

Tests interrupted a synthetic publisher after each file sync, verified the prior complete snapshot, exercised a successful exchange and checked that unrelated usage data survived. Other cases covered stale revisions, mismatched hashes and stale curation. All four snapshot tests also passed against resources extracted from the signed viewer bundle. Native and AppKit checks, the local RawTherapee proof, signed Indexer tests and all 49 Python tests passed.

This covers process interruption. A power failure during filesystem metadata updates has not been simulated. A killed writer can leave private staging files outside the published directory. Files under the older flat layout are retained for recovery. Export browser selections before switching the compatibility page location.

### Compatibility viewer transfer review

The native bridge asks for separate confirmation before text interpretation and visual review. Cancel is the default. Older snapshots remain readable and require a refresh before AI use if the required generation or preview digest is missing. The publisher records a SHA-256 digest of the precise curation file. The viewer passes its pinned digest to the helper, which verifies the same bytes it decodes before reading credentials.

All 50 Python tests passed, including a mocked successful published review and pre-credential rejection of missing or mismatched digests and stale generations. Native release checks, synthetic RawTherapee proof, Library keyboard and accessibility actions, paused Indexer menu, browser archive bridge, offline Indexer and popover checks passed. The new modal buttons have not been driven end to end. No paid request was made.

### Compatibility transfer dialog verification

The release AppKit suite now loads a synthetic published page in a nonpersistent WebKit session. It posts search, album planning and visual review messages through the viewer bridge. For each action the test clicks Cancel and waits for the page to receive its cancellation callback with no dispatch. It then clicks Send and checks one matching dispatch to an offline handler in place of the paid subprocess. All six paths passed, resolving the modal coverage gap above. The fixture does not exercise a live provider. Both signed bundles, 50 Python checks, synthetic proof, native UI, paused Indexer and menu bar checks passed.

### Closed WAL Library launch

A closed SQLite database can retain WAL mode without a WAL or shared-memory file. A read-only connection on macOS can then fail before reading the schema. The earlier migration rehearsal normalized copied files to DELETE mode, so it did not exercise this launch condition.

Library page reads now use a private APFS clone for each closed WAL input. Only the clone is opened as immutable. The reader checks file identity and absence of companion files across cloning, retains SQLite no-follow protection and cleans up on return. Databases with companion files use normal read-only SQLite access. Cloning requires a compatible volume and an abrupt process exit may leave temporary files. Other readers have not been changed.

The regression test exercises both closed inputs, verifies search and checks unchanged bytes and absence of new companion files. An offline native page probe on unmodified private copies matched the independently checked query and preserved input hashes. The release suites, 50 Python tests, signed packaging and offline Indexer tests passed. This does not establish successful display in the installed viewer.

### Library, Highlights and local previews

The display reader now captures the full set of input paths, identities, sizes and timestamps before cloning. It checks each clone against its source and validates the set again before returning a page or ranking. Inputs with companion files use normal read-only SQLite locking. The tests cover committed WAL-only changes, uncommitted deletes, missing shared memory, a completed checkpoint and four deterministic overlapping writes. A changed input rejects the read. The next request uses a fresh snapshot.

Highlights reuses a pinned catalog across monthly pages and checks the inputs again before publication. Private-copy probes returned nonempty pages for all four reported months and full Top 25 lists for both years, with unchanged input hashes. The ranking probe used a fresh private ratings store. Release AppKit checks, keyboard and accessibility actions, synthetic proofing, offline Indexer checks and 50 Python tests passed.

Missing local JPEGs can use the current local Photos render for display only. This requires existing access, a matching identifier and revision, and a visible image. The app requests no iCloud download. No file is recreated and paid AI still requires the original verified input. Private fixtures cannot access Photos. Live Photos availability was not established by these tests.
