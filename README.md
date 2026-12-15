# Photo Signal

A private photo catalog for finding meaningful moments, searching natural language, and proposing albums from Apple Photos.

Two macOS apps share one local SQLite catalog:

| Product | Purpose |
| --- | --- |
| **Photo Signal** | Browse indexed months, inspect previews and metadata, search, ask AI to curate highlights, and create reviewed Photos albums. |
| **Photo Signal Indexer** | Menu-bar agent for recent-photo watching, explicit history backfills, checkpoints, budget tracking, and graceful pause/quit. |

Click the stacked-photo icon in the menu bar for status, saved counts, estimated spending and controls. The percentage describes the displayed month. Check the activity label and report date to distinguish a running scan from a saved report.

The viewer can be closed while the indexer works. A new indexer installation starts **paused**. Watching scans recent months every 15 minutes while the Mac is awake; backfill runs newest first from a year you choose. Unchanged successful analysis is reused. Failed or ambiguous requests are not automatically charged again.

## Build and install locally

Requires macOS 14+, Swift 6 Command Line Tools and Python 3.10+. One SwiftPM package builds both products. The core and entry points use Swift 6. The compatibility target keeps existing windows available during migration. Products and compiler output default to `~/Library/Caches/PhotoSignalBuild`.

Before replacing a build, pause the Indexer, let active work finish and quit both apps. Verify a separate backup of both bundles, all application data including SQLite sidecars, saved browser selections and startup settings. The installer only backs up app bundles. Keep older agents stopped.

```sh
zsh scripts/build-products.sh
python3 scripts/install-products.py
open "$HOME/Applications/Photo Signal.app"
open "$HOME/Applications/Photo Signal Indexer.app"
```

To install user-login startup for the indexer:

```sh
python3 scripts/install-products.py --login-only
```

This preserves the current pause/watch preference. It does not enable paid indexing on a new install. To remove startup without removing your catalog:

```sh
python3 scripts/install-products.py --remove-login
```

The installer checks both staged signatures and bundle identifiers before replacing either app. It prints the location of the previous pair under `~/Applications/.PhotoSignal-previous-*/original`. Existing catalog files stay under `~/Library/Application Support/PhotoSignal`. If interrupted, quit both products before rerunning the installer. It checks for an unfinished switch, attempts to restore the previous pair and stops for verification. Keep the prior generation and all billing history. See [delivery and recovery notes](docs/DELIVERY.md) before any rollback.

The native viewer and Indexer run without a Python environment or manual snapshot command. The optional compatibility tools still use `zsh scripts/setup-runtime.sh`.

## First run

1. Open **Photo Signal**. Choose an indexed month in Library or use the local search field. Use the circular refresh button to reload results. Only current successful records appear.
2. For paid work, save your Fireworks credential in **Photo Signal → Settings → Save to Keychain**. The service is `photosignal-fireworks`. Keep the key out of source, terminal history and logs.
3. Open **Photo Signal Indexer**. To test a single photo, click its stacked-photo menu icon and select **Index one new photo**. Grant Photos access if prompted. This may retrieve missing previews from iCloud and sends at most one rendered 768-pixel preview to Fireworks under the cumulative indexing budget. Prior attempts and matching previews are excluded. It returns to Pause even if no eligible recent photo exists.
4. Reopen the menu for the result. Refresh the indicated month in Library. Use **Watch latest photos** or **Backfill history…** only when you intend to authorize ongoing requests.
5. In **Highlights**, mark two photos for comparison and select **Compare (2/2)**. Left Arrow, Right Arrow and T record a preference or tie locally. Keeper ratings remain separate.
6. Choose **Print…** to review 8×10 proofs. Smartcrop runs locally. Optional automatic edits require RawTherapee in Applications. Saving creates a new local folder of ranked sRGB JPEGs. Nothing is ordered or uploaded.

## Edit the best photos for print

On macOS, install RawTherapee with its `rawtherapee-cli` on PATH, Node.js, and the Photo Signal Python runtime. Install the crop dependency once from the checkout:

```sh
zsh scripts/setup-print.sh
```

Edit the ten highest-ranked photos from an existing Best of the Year gallery:

```sh
"$HOME/Library/Application Support/PhotoSignal/benchmark-venv/bin/python" scripts/prepare_print.py \
  --year 2026 --limit 10 --auto --output "$HOME/Pictures/print-auto-2026-top10"
open "$HOME/Pictures/print-auto-2026-top10"
```

To rank and edit in one run, add `--prepare-prints <new-folder>` to `scripts/rank_yearly_photos.py` with `--year`, the desired ranking options, and `--limit`. Add `--month 7` to rank only July photos. For a score-based batch, use `--min-score 65 --no-variety` and a high enough `--limit`. This keeps score order, removes matching catalog hashes and visually similar copies, and omits the day and scene variety caps. For an existing gallery saved outside the default `profile/best-of-<year>.html` location, pass `--gallery <file>` to the print command.

The pipeline reads the current full-resolution version from Apple Photos and may retrieve iCloud-backed assets through Photos. It proposes a face-aware 8×10 crop and uses image measurements to tune RawTherapee exposure, shadows, highlights, color, and sharpening. It can apply mild noise reduction on darker photos. The output folder contains only the edited sRGB JPEGs at native crop resolution, with filenames in rank order. When an 8×10 crop would cut a detected face, the print export fits the full frame on a white border at native pixel density. Add `--proof` to generate a comparison page with both versions and an edit manifest instead. To use your own per-rank RawTherapee settings, pass `--edits <file>` in place of `--auto`.

## AI and privacy

Photos, previews, imported names, locations, captions and search data are private local files. **Do not commit runtime data.** Fireworks indexing sends a rendered small preview and classification prompt. Apple People fields and GPS are not sent by the indexer. Photos can themselves contain identifying information or text.

AI search sends the query to Fireworks to produce validated filters. **Choose best photos** optionally sends up to 60 small candidate previews and your prompt to compare visually and propose up to 25 picks. The dialog discloses that transfer. Each pick has a reason; time and token usage are saved. The model reviews a shortlist, not the entire library.

Collections remain local. Creating an Apple Photos album requires selecting results and explicitly submitting an album name. It adds references to existing assets; it does not copy, delete or edit originals. Apple may sync that album through your existing iCloud setup. Imported People labels reflect Apple's existing associations and can be incomplete or wrong.

## Operational limits

- One inference request at a time, 100 new photos per batch.
- Existing $35 cumulative estimated indexing cap, including earlier spending and unknown-request reservations.
- At least 2 GB free disk space; videos excluded.
- Pause persists across relaunch. After a crash, explicitly resume. Clean Quit preserves watching and drains active work; sleep suspends progress.
- The viewer's optional AI requests have separate usage logs from the indexing budget.
- These are local ad-hoc signed builds, not notarized public releases. The indexer needs a logged-in macOS user and Photos permission. It is not a root daemon.

[Architecture and recovery](docs/legacy-recovery.md) describes checkpoints, deduplication, failure states, and remaining distribution requirements.

## Checks

```sh
python3 -m unittest discover -s tests
swift run --scratch-path "$HOME/Library/Caches/PhotoSignalBuild/swift" CoreChecks
zsh scripts/build-products.sh
```

Tests use synthetic fixtures and mocked network calls; CI never accesses a real photo library. The repository contains source and contracts only. Private benchmark runs, curated personal selections, SQLite databases, app bundles and credentials stay outside Git.
