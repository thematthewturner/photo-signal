# Photo Signal local release candidate

This pair is for the original Mac. Both apps are ad-hoc signed and require macOS 14 or later. They are not notarized for public distribution. Use the Git revision in REVISION to identify the build. The existing bundle version is 2.0 in both apps. The v1.0 project milestone refers to the first release of the rebuild.

## Before switching

1. Pause the installed Indexer. Wait for active work to finish, then quit both apps. Keep any old launcher disabled during replacement. Never run two Indexers.
2. Verify a private backup of both apps, the complete PhotoSignal application support directory with SQLite sidecars, browser selections and login configuration. Preserve the backup outside synced storage. Export open browser selections before quitting if necessary.
3. Verify the bundle signatures and SHA256SUMS from the candidate folder. Use the matching checkout's scripts/install-products.py with PHOTOSIGNAL_PRODUCTS_DIR set to that folder. The installer checks both apps and keeps the old pair in the archive location it prints. No installation or login change is necessary for offline verification.

## First use

Open Photo Signal to browse successfully indexed months. Use the search field, folder and tag controls, and Space to inspect a selection. Command-F focuses search. Command-R refreshes the Library after indexing. Return or Space opens the selected photo. Escape returns to the grid. The native Library needs no manual snapshot. Existing compatibility tools may still require their Python environment.

Click the stacked-photo icon in the menu bar. The percentage reflects a saved month. Check the activity label and report date for current status. Leave the Indexer paused to avoid paid work. Configure Fireworks in Settings only if needed. Never paste a key into a shell or Git.

**Index one new photo** checks recent months and can retrieve missing previews from iCloud. It allows at most one new paid Fireworks request, using a rendered preview. Watch and Backfill are separate spending choices. The estimated cumulative indexing cap is $35 including prior spending and reservations. Viewer AI requests are accounted for separately. If a request is uncertain, preserve the hold and reconcile it before considering any retry.

AI Search and Best Picks ask before transfer. Review the resulting selection before creating any album. Creating an album adds references in Photos and may sync through iCloud. No album is required to browse or print.

In Highlights, mark two photos for comparison, then select Compare. Left Arrow, Right Arrow and T save a local preference or tie. Individual keeper ratings train personalized ranking. Ratings → Export Ratings includes comparison votes as well as individual ratings. Keep this private JSON file local. Import Ratings previews eligible entries and preserves existing choices. Changed or missing frames are skipped.

Print opens local 8×10 proofs. Inspect face protection, crop or border and resolution before saving. Optional automatic edits use RawTherapee in Applications. Print files are created in a fresh folder. No orders or uploads occur.

## If a switch fails

Keep both products stopped. After an interrupted installer run, rerun the same installer once with the same source to recover the previous app pair. It stops after recovery. Verify each signature before considering a launch. Keep every backup and the interrupted installation directory.

If newer work was recorded, do not overwrite the catalog or ledger with an older backup. Preserve both generations. Reconcile all user edits, identifiers, usage records, old charges, and unresolved holds using isolated copies. The reverse exporter creates read-only recovery data. Never point an older paid worker at that output. Keep login startup disabled and paid work paused if the generations disagree. Restoring local databases cannot undo changes already made in Photos.

See DELIVERY.md for measurements, test scope and limitations.

## Older ranking reviews

In Highlights, choose Ratings → Review Legacy Ratings. Select the saved ratings JSON and the exact ranking-review.html page it came from. The app reads embedded data locally without executing page scripts. It shows keeper counts and preferred-frame matches for five scoring methods. Unanswered pairs and ties are excluded from the preference denominator.

Older files identify a comparison by its position. Their version verifies the ordered photo identifiers only. Check the displayed choices against the original page before importing. If you cannot confirm the pairs, choose Import Keepers Only or Cancel. The import uses current indexed versions, retains existing votes, and leaves the source files unchanged. Keep both originals for the technical, warmth and significance labels, which are outside the native keeper model.

## Compatibility viewer refresh

Before the first refresh, export your existing viewer selections using Export Viewer Archive. A new snapshot uses the published subfolder in october-viewer. Old flat files are preserved. If a page is stale after an external refresh, use Refresh in the compatibility viewer before requesting visual picks. The native Library reads the indexed catalog directly.

In the compatibility viewer, refresh an older snapshot before using AI. Album planning can involve two separate charges. The first prompt covers text interpretation. The second shows how many previews would be sent for visual review. Cancelling the second leaves the first request in place.

When thumbnails are missing, choose Photo Signal → Allow Local Photos Previews… and refresh the Library. This only enables display of matching local Photos renders. Hidden, changed, unavailable or iCloud-only items can still show “Preview unavailable.” No indexing or Fireworks request is needed to view an available local preview.
