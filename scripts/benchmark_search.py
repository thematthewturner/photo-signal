"""Synthetic baseline. Uses only a temporary catalog, never Photos or a model."""
import json
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
from time import perf_counter

import catalog


def benchmark(run):
    times = []
    for i in range(21):
        start = perf_counter()
        count = run()
        if i:
            times.append(1000 * (perf_counter() - start))
    return dict(matches=count, median_ms=round(statistics.median(times), 2),
                p95_ms=round(sorted(times)[18], 2))


def main():
    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp)
        db = catalog.connect(base)
        try:
            with db:
                for i in range(50000):
                    catalog.upsert_asset(db, dict(asset_id=str(i), created_at=f'2000-01-{i % 28 + 1:02d}'))
                    db.execute('INSERT INTO search_fts(rowid,asset_id,text) VALUES(?,?,?)',
                               (i+1, str(i), 'blue' if i % 10 else 'red'))
            for term in ('red', 'blue'):
                plan = dict(text=term)
                args = [sys.executable, '-B', catalog.__file__, '--base', tmp, 'search', '--plan', json.dumps(plan)]
                print(json.dumps(dict(
                    term=term,
                    warm=benchmark(lambda: catalog.search(db, plan)['total_matches']),
                    cli=benchmark(lambda: json.loads(subprocess.check_output(args))['total_matches']),
                )), flush=True)
        finally:
            db.close()


if __name__ == '__main__':
    main()
