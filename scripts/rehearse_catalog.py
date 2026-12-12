"""Check a legacy backup and its WAL on a disposable private copy.

Only aggregate pass/fail is printed. Never open the original files with SQLite.
"""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile


def inventory(root):
    result = {}
    db = sqlite3.connect(root / 'catalog.sqlite')
    try:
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


def rehearse(source, checks):
    with tempfile.TemporaryDirectory() as work:
        target = Path(work)
        for suffix in ('', '-wal', '-journal'):
            database = source / ('catalog.sqlite' + suffix)
            if database.is_symlink():
                raise ValueError('Invalid backup')
            if database.exists():
                shutil.copyfile(database, target / database.name)
        before = inventory(target)
        for _ in range(2):
            subprocess.run([checks, '--rehearse-copy', target], check=True,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            after = inventory(target)
            if any(after.get(key) != value for key, value in before.items()):
                raise ValueError('Existing data changed')


if __name__ == '__main__':
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    parser.add_argument('checks', type=Path)
    args = parser.parse_args()
    try:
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
