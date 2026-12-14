"""Offline compatibility export. Never launch either app or enable spending."""
from contextlib import closing
import datetime
import json
from pathlib import Path
import sqlite3
import tempfile

from scripts.rehearse_catalog import snapshot_database, reconcile, ledger_hashes


def assert_history(original, latest):
    """Do not replace any known attempt with a different or cheaper record."""
    for previous in original.glob("cloud-index/*/run.sqlite"):
        current = latest / previous.relative_to(original)
        if not current.is_file() or current.is_symlink():
            raise ValueError("Missing prior ledger")
        with closing(sqlite3.connect(previous.as_uri() + "?mode=ro", uri=True)) as before, \
             closing(sqlite3.connect(current.as_uri() + "?mode=ro", uri=True)) as after:
            sql = "SELECT id,job_id,status,started,cost,reservation FROM attempts"
            for row in before.execute(sql):
                if after.execute(sql + " WHERE id=?", (row[0],)).fetchone() != row:
                    raise ValueError("Changed historical attempt requires reconciliation")


def export_collections(source, target):
    folder = source / "collections-v1"
    if folder.is_symlink():
        raise ValueError("Unsafe collections")
    if not folder.exists():
        return
    archive = target / "collections-v1"
    archive.mkdir()
    with closing(sqlite3.connect(target / "catalog.sqlite")) as db:
        db.execute("PRAGMA foreign_keys=ON")
        with db:
            for file in sorted(folder.glob("*.json")):
                if file.is_symlink() or not file.is_file():
                    raise ValueError("Unsafe collection")
                data = file.read_bytes()
                item = json.loads(data)
                if item["id"] != file.stem or not item["members"] or not item["title"].strip():
                    raise ValueError("Invalid collection")
                metadata = json.dumps({"signal_collection": item["id"], "month": item["month"]}, sort_keys=True)
                cursor = db.execute("INSERT INTO collections(name,query_json,created_at) VALUES(?,?,?)",
                                    (item["title"], metadata, datetime.datetime.now(datetime.timezone.utc).isoformat()))
                for member in item["members"]:
                    db.execute("INSERT INTO collection_items(collection_id,asset_id) VALUES(?,?)",
                               (cursor.lastrowid, member["id"]))
                # The legacy membership table cannot encode ordinal, revision or reason.
                (archive / file.name).write_bytes(data)


def preserve_browser_imports(source, target):
    folder = source / "browser-imports-v1"
    if folder.is_symlink():
        raise ValueError("Unsafe browser archive")
    if not folder.exists():
        return
    archive = target / folder.name
    archive.mkdir(mode=0o700)
    for path in folder.iterdir():
        if path.is_symlink() or not path.is_file() or path.suffix != ".json":
            raise ValueError("Incomplete or unsafe browser archive")
        data = path.read_bytes()
        parsed = json.loads(data)
        if not isinstance(parsed["storage"], dict) or not isinstance(parsed["groups"], list):
            raise ValueError("Invalid browser archive")
        copy = archive / path.name
        copy.write_bytes(data)
        if copy.read_bytes() != data:
            raise ValueError("Browser archive changed")


def reverse_copy(original, latest, destination):
    """Produce a new, paused recovery directory from drained, disposable generations."""
    temp = Path(tempfile.gettempdir()).resolve()
    for path in (original, latest, destination.parent):
        if not path.resolve().is_relative_to(temp) or path.resolve() == temp or path.is_symlink():
            raise ValueError("Only isolated temporary generations are supported")
    if destination.exists() or destination.is_symlink():
        raise ValueError("Existing output")
    for root in (original, latest):
        if (root / "cloud-index").is_symlink() or not (root / "cloud-index").is_dir():
            raise ValueError("Missing history")
        if any(p.is_symlink() for p in (root / "cloud-index").iterdir()):
            raise ValueError("Unsafe history")
    assert_history(original, latest)
    totals = reconcile(latest)
    history = ledger_hashes(latest)
    with tempfile.TemporaryDirectory(dir=destination.parent) as work:
        stage = Path(work) / "recovery"
        stage.mkdir(mode=0o700)
        (stage / "cloud-index").mkdir()
        snapshot_database(latest / "catalog.sqlite", stage / "catalog.sqlite")
        with closing(sqlite3.connect(stage / "catalog.sqlite")) as db:
            if db.execute("PRAGMA user_version").fetchone()[0] not in (0, 1):
                raise ValueError("Unknown catalog version")
            db.execute("PRAGMA user_version=0")
        for ledger in latest.glob("cloud-index/*/run.sqlite"):
            snapshot_database(ledger, stage / ledger.relative_to(latest))
        for name in ("keeper-ratings.sqlite", "viewer-usage.sqlite", "billing-guard.sqlite"):
            if (latest / name).exists():
                snapshot_database(latest / name, stage / name)
        export_collections(latest, stage)
        preserve_browser_imports(latest, stage)
        if reconcile(stage) != totals or ledger_hashes(stage) != history:
            raise ValueError("Ledger replay failed")
        assert_history(original, stage)
        (stage / "history").mkdir()
        (stage / "history/settings.json").write_text('{"mode":"paused","backfill":false}')
        (stage / "READ_ONLY_RECOVERY").write_text("Offline records only. No paid execution or installation.")
        stage.rename(destination)
