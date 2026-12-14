"""Check a legacy backup and its WAL on a disposable private copy.

Only aggregate pass/fail is printed. Never open the original files with SQLite.
"""
import argparse
import hashlib
import os
import json
import math
from contextlib import closing
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile


def seal_snapshot(db):
    # A read-only macOS connection cannot create the WAL index when a closed
    # backup has no sidecars. Checkpoint only the disposable destination.
    if db.execute("PRAGMA journal_mode=DELETE").fetchone() != ("delete",):
        raise ValueError("Backup checkpoint failed")


def inventory(root):
    result = {}
    db = sqlite3.connect(root / 'catalog.sqlite')
    try:
        seal_snapshot(db)
        if db.execute('PRAGMA integrity_check').fetchone() != ('ok',):
            raise ValueError('Invalid source database')
        result['schema_version'] = db.execute('PRAGMA user_version').fetchone()[0]
        for name, in db.execute("SELECT name FROM sqlite_master WHERE type='table' ORDER BY name").fetchall():
            if name.startswith('sqlite_') or name == 'signal_versions':
                continue
            quoted = '"' + name.replace('"', '""') + '"'
            digest = hashlib.sha256()
            # Include hidden FTS shadow tables and vector blobs in the comparison.
            for row in db.execute('SELECT * FROM ' + quoted + ' NOT INDEXED'):
                for item in row:
                    payload = item if isinstance(item, bytes) else repr(item).encode('utf-8')
                    digest.update(type(item).__name__.encode('ascii'))
                    digest.update(len(payload).to_bytes(8, 'big'))
                    digest.update(payload)
            result[name] = digest.digest()
        if 'assets' not in result or result['schema_version'] != 0:
            raise ValueError('Expected legacy catalog')
        return result
    finally:
        db.close()


def snapshot_database(source, dest):
    """SQLite sees only staged files, including the captured WAL or hot journal."""
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists() or dest.is_symlink():
        raise ValueError("Destination exists")
    with tempfile.TemporaryDirectory(dir=dest.parent) as staging:
        staged = Path(staging) / "copy.sqlite"
        files = [Path(str(source) + suffix) for suffix in ("", "-wal", "-journal")]
        def identity():
            result = []
            for file in files:
                if file.is_symlink():
                    raise ValueError("Unsafe sidecar")
                if file.exists():
                    if not file.is_file():
                        raise ValueError("Invalid database")
                    info = file.stat()
                    result.append((file, info.st_ino, info.st_size, info.st_mtime_ns))
            return result
        before = identity()
        if not source.is_file():
            raise ValueError("Missing source")
        for file, *_ in before:
            shutil.copyfile(file, str(staged) + file.name[len(source.name):])
        if before != identity():
            raise ValueError("Backup changed during copy")
        with closing(sqlite3.connect(staged)) as db, closing(sqlite3.connect(dest)) as out:
            db.backup(out)
            seal_snapshot(out)
            if out.execute("PRAGMA quick_check").fetchone() != ("ok",) or out.execute("PRAGMA foreign_key_check").fetchone():
                raise ValueError("Database check failed")


def reconcile(root):
    result = {}
    history = root / "cloud-index"
    for folder in sorted(history.iterdir()):
        if not folder.is_dir():
            continue
        path = folder / "run.sqlite"
        if folder.is_symlink() or path.is_symlink() or not path.is_file() or folder.name == "*":
            raise ValueError("Unsafe ledger")
        count = settled = held = 0
        with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as db:
            for status, cost, reservation in db.execute("SELECT status,cost,reservation FROM attempts"):
                if status not in ("success","failed","running","unknown"):
                    raise ValueError("Unexpected status")
                if status in ("running","unknown") and cost is not None:
                    raise ValueError("Invalid settlement")
                amount = reservation if cost is None else cost
                if not isinstance(amount, (int, float)) or not 0 <= amount <= 1_000_000:
                    raise ValueError("Invalid amount")
                if cost is None:
                    if amount == 0:
                        raise ValueError("Missing reservation")
                    held += math.ceil(amount * 1_000_000_000)
                else:
                    settled += math.ceil(amount * 1_000_000_000)
                count += 1
        result[folder.name] = [count, settled, held]
    result["*"] = [sum(row[i] for row in result.values()) for i in range(3)]
    return result


def ledger_hashes(root):
    result = {}
    for path in sorted((root / "cloud-index").glob("*/run.sqlite")):
        digest = hashlib.sha256()
        with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as db:
            for line in db.iterdump():
                digest.update(line.encode())
                digest.update(b"\0")
        result[path.parent.name] = digest.digest()
    return result


def rehearse(source, checks, history=False):
    def run(flag, root):
        process = subprocess.run([checks, flag, root], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        if process.returncode:
            kinds = (b"CatalogIssue.invalid", b"CatalogIssue.unsafePath", b"CatalogIssue.unreadable",
                     b"CatalogIssue.missing", b"Operation not permitted", b"IndexIssue.incompatible")
            reason = next((kind.decode() for kind in kinds if kind in process.stderr), "unexpected failure")
            print("Offline check failed", flag, reason, process.returncode)
            raise ValueError("Native verification failed")
    with tempfile.TemporaryDirectory() as work:
        target = Path(work) / "working"
        snapshot_database(source / "catalog.sqlite", target / "catalog.sqlite")
        if history:
            ledgers = source / "cloud-index"
            if ledgers.is_symlink() or not ledgers.is_dir():
                raise ValueError("Missing ledger root")
            for record in (ledgers / "ledger-inventory.json", source / "billing-guard.sqlite"):
                if record.is_symlink() or record.exists():
                    raise ValueError("Expected pre-native billing backup")
            for folder in ledgers.iterdir():
                if folder.is_symlink():
                    raise ValueError("Unsafe ledger root")
                if folder.is_dir():
                    snapshot_database(folder / "run.sqlite", target / "cloud-index" / folder.name / "run.sqlite")
            expected = reconcile(target)
            if len(expected) < 2:
                raise ValueError("No history found")
            (target / "expected.json").write_text(json.dumps(expected))
            run("--verify-history", target)
            hashes = ledger_hashes(target)
            baseline = Path(work) / "before"
            shutil.copytree(target / "cloud-index", baseline / "cloud-index")

        before = inventory(target)
        for _ in range(2):
            run("--rehearse-copy", target)
            after = inventory(target)
            if any(after.get(key) != value for key, value in before.items()):
                raise ValueError("Existing data changed")
            if history:
                run("--verify-history", target)
                if reconcile(target) != expected or ledger_hashes(target) != hashes:
                    raise ValueError("Monthly ledger changed")

        if history:
            if __package__:
                from .rollback_copy import reverse_copy
            else:
                from rollback_copy import reverse_copy
            recovery = Path(work) / "recovery"
            reverse_copy(baseline, target, recovery)
            if inventory(recovery) != before or ledger_hashes(recovery) != hashes:
                raise ValueError("Recovery differs from baseline")
            if not (recovery / "READ_ONLY_RECOVERY").is_file() or json.loads(
                (recovery / "history/settings.json").read_bytes()
            ) != {"mode": "paused", "backfill": False}:
                raise ValueError("Unsafe recovery settings")
            (recovery / "expected.json").write_text(json.dumps(expected))
            run("--verify-history", recovery)


if __name__ == '__main__':
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    parser.add_argument('checks', type=Path)
    parser.add_argument("--local-backup", action="store_true")
    args = parser.parse_args()
    try:
        if args.local_backup:
            source = Path.home() / "Library/Application Support/PhotoSignalLocal/Backup/Catalog"
            if source.resolve(strict=True) != source:
                raise ValueError("Unexpected backup path")
            rehearse(source, args.checks.resolve(strict=True), history=True)
            print("Two private cycles and paused recovery passed with catalog, ledger and spending checks.")
            raise SystemExit(0)
        keep = (Path.home() / 'Documents/PhotoSignal-Keep').resolve(strict=True)
        backups = [file.parent for file in keep.rglob('catalog.sqlite')
                   if file.is_file() and not file.is_symlink() and file.resolve().is_relative_to(keep)]
        if len(backups) != 1:
            raise ValueError('Ambiguous backup')
        rehearse(backups[0], args.checks.resolve(strict=True))
    except (OSError, ValueError, sqlite3.Error, subprocess.SubprocessError) as exc:
        print('Private rehearsal failed:', type(exc).__name__)
        raise SystemExit(1)
    print('Catalog copy passed two upgrade and downgrade cycles. All original tables matched.')
