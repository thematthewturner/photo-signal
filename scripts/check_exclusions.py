"""Check only a private backup. Never read the active catalog or contact a provider."""
from pathlib import Path
from contextlib import closing
import argparse
import json
import os
import sqlite3
import subprocess
import tempfile

if __package__:
    from .rehearse_catalog import snapshot_database, reconcile, ledger_hashes
else:
    from rehearse_catalog import snapshot_database, reconcile, ledger_hashes


def audit(source, checks):
    if source.is_symlink() or not source.is_dir():
        raise ValueError("Unsafe history")
    with tempfile.TemporaryDirectory(prefix="exclusion-") as directory:
        root = Path(directory)
        for folder in source.iterdir():
            if folder.is_symlink():
                raise ValueError("Unsafe folder")
            if folder.is_dir():
                db = Path("cloud-index") / folder.name / "run.sqlite"
                snapshot_database(folder / "run.sqlite", root / db)
        totals = reconcile(root)
        before = ledger_hashes(root)
        if not before or not totals["*"][0]:
            raise ValueError("No prior attempts")
        (root / "totals.json").write_text(json.dumps(totals["*"]))
        subprocess.run([checks, "--verify-exclusions", root], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        after = ledger_hashes(root)
        current = reconcile(root)
        if after.pop("2099-12", None) is None or current.pop("2099-12", None) != [0, 0, 0]:
            raise ValueError("Invalid probe month")
        if after != before or current != totals:
            raise ValueError("History changed")


def synthetic(checks):
    with tempfile.TemporaryDirectory() as directory:
        source = Path(directory) / "cloud-index"
        folder = source / "2000-01"
        folder.mkdir(parents=True)
        with closing(sqlite3.connect(folder / "run.sqlite")) as db:
            db.executescript("""
                CREATE TABLE jobs(job_id TEXT PRIMARY KEY,asset_id,input_sha256,analysis_input_sha256,
                                  status,classification_json,active);
                CREATE TABLE attempts(id INTEGER PRIMARY KEY,job_id,started,status,cost,reservation);
                INSERT INTO jobs VALUES('job1','asset1','preview1','analyzed1','success','{}',0),
                                       ('job2','asset2','preview2',NULL,'unknown',NULL,1),
                                       ('job3','asset3','preview3',NULL,'success','{}',1);
                INSERT INTO attempts VALUES(1,'job1','start1','success',0.01,0.02),
                                           (2,'job2','start2','unknown',NULL,0.02);
            """)
        audit(source, checks)


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    parser.add_argument("--synthetic", action="store_true")
    parser.add_argument("backup", type=Path, nargs="?")
    parser.add_argument("checks", type=Path)
    args = parser.parse_args()
    try:
        if args.synthetic:
            if args.backup is not None:
                parser.error("Do not supply a backup in synthetic mode")
            synthetic(args.checks.resolve(strict=True))
            print("Synthetic exclusion audit passed.")
            raise SystemExit(0)
        if args.backup is None:
            parser.error("Expected a private backup or --synthetic")
        allowed = Path.home() / "Library/Developer/PhotoSignal/Backups"
        source = args.backup.absolute() / "Library/Application Support/PhotoSignal/cloud-index"
        if not source.is_relative_to(allowed) or source.resolve(strict=True) != source:
            raise ValueError("Expected backup under private backup root")
        audit(source, args.checks.resolve(strict=True))
    except (ValueError, OSError, sqlite3.Error, subprocess.SubprocessError) as error:
        raise SystemExit("Exclusion audit failed: " + type(error).__name__) from None
    print("Historical asset and hash probes passed. No attempts added. All monthly histories matched.")
