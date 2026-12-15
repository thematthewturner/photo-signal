import sqlite3
import tempfile
import unittest
from pathlib import Path
from scripts.rehearse_catalog import snapshot_database, reconcile, ledger_hashes


class RehearsalTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.source = self.root / "legacy.sqlite"
        self.dest = self.root / "cloud-index/2000-01/run.sqlite"
        self.db = sqlite3.connect(self.source)
        self.addCleanup(self.db.close)
        self.db.execute("PRAGMA journal_mode=WAL")
        self.db.execute("CREATE TABLE attempts(status,cost,reservation)")
        self.db.commit()

    def test_committed_wal_unknown_and_archive(self):
        self.db.execute("INSERT INTO attempts VALUES('unknown',NULL,0.025)")
        self.db.execute("INSERT INTO attempts VALUES('success',0.0000000001,NULL)")
        self.db.commit()
        wal = Path(str(self.source) + "-wal")
        before = wal.read_bytes()
        snapshot_database(self.source, self.dest)
        self.assertEqual(before, wal.read_bytes())
        self.db.execute("INSERT INTO attempts VALUES('running',NULL,0.01)")
        self.db.commit()
        snapshot_database(self.source, self.root / "cloud-index/archive/run.sqlite")
        totals = reconcile(self.root)
        self.assertEqual(totals["2000-01"], [2, 1, 25000000])
        self.assertEqual(totals["*"], [5, 2, 60000000])
        first = ledger_hashes(self.root)
        self.assertEqual(len(first), 2)
        with self.assertRaises(ValueError):
            snapshot_database(self.source, self.dest)
        self.assertEqual(first, ledger_hashes(self.root))

    def test_unsettled_without_reservation(self):
        self.db.execute("INSERT INTO attempts VALUES('unknown',NULL,NULL)")
        self.db.commit()
        snapshot_database(self.source, self.dest)
        with self.assertRaises(ValueError):
            reconcile(self.root)

    def test_legacy_rehearsal_rejects_native_billing_files(self):
        from scripts.rehearse_catalog import rehearse
        snapshot_database(self.source, self.root / "catalog.sqlite")
        self.dest.parent.mkdir(parents=True)
        for name in ("cloud-index/ledger-inventory.json", "billing-guard.sqlite"):
            marker = self.root / name
            marker.touch()
            with self.assertRaisesRegex(ValueError, "pre-native billing"):
                rehearse(self.root, self.root / "unused", history=True)
            marker.unlink()

    def test_unsafe_sidecar(self):
        Path(str(self.source) + "-journal").symlink_to(self.root / "absent")
        with self.assertRaises(ValueError):
            snapshot_database(self.source, self.dest)
        self.assertFalse(self.dest.exists())

    def test_snapshot_does_not_require_wal_sidecars(self):
        self.db.execute("INSERT INTO attempts VALUES('success',0.5,1)")
        self.db.commit()
        snapshot_database(self.source, self.dest)
        from contextlib import closing
        with closing(sqlite3.connect(self.dest.as_uri() + "?mode=ro", uri=True)) as copy:
            self.assertEqual(copy.execute("PRAGMA journal_mode").fetchone(), ("delete",))
            self.assertEqual(copy.execute("SELECT count(*) FROM attempts").fetchone(), (1,))
        self.assertEqual(self.db.execute("PRAGMA journal_mode").fetchone(), ("wal",))


class RecoveryTests(unittest.TestCase):
    def test_post_upgrade_writes_and_interruption(self):
        import json
        from contextlib import closing
        from scripts.rollback_copy import reverse_copy
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            original, latest, output = [root / p for p in ("before","after","rollback")]
            ledger = Path("cloud-index/2000-01/run.sqlite")
            for generation in (original, latest):
                (generation / ledger).parent.mkdir(parents=True)
                with closing(sqlite3.connect(generation / ledger)) as db:
                    db.executescript("""
                        CREATE TABLE attempts(id INTEGER PRIMARY KEY,job_id,status,started,cost,reservation);
                        INSERT INTO attempts VALUES(1,'a','success','t1',1.0,1.0);
                    """)
            with closing(sqlite3.connect(latest / ledger)) as db:
                db.executescript("""
                    INSERT INTO attempts VALUES(2,'b','success','t2',0.5,1.0);
                    INSERT INTO attempts VALUES(3,'c','unknown','t3',NULL,1.0);
                """)
            import hashlib
            inventory = Path("cloud-index/ledger-inventory.json")
            (latest / inventory).write_text('{"@billing-guard-v1":1,"2000-01":3}')
            guard = Path("billing-guard.sqlite")
            with closing(sqlite3.connect(latest / guard)) as db, db:
                db.executescript("""
                    PRAGMA user_version=1;
                    CREATE TABLE history(month,attempt,identity,state,PRIMARY KEY(month,attempt));
                """)
                for aid, job, state in [(1,"a","success/4607182418800017408"),
                                        (2,"b","success/4602678819172646912"), (3,"c","held")]:
                    payload = f'["{job}","t{aid}","4607182418800017408"]'
                    db.execute("INSERT INTO history VALUES(?,?,?,?)",
                               ("2000-01", aid, hashlib.sha256(payload.encode()).hexdigest(), state))
            with closing(sqlite3.connect(latest / "catalog.sqlite")) as db:
                db.executescript("""
                    PRAGMA user_version=1;
                    CREATE TABLE collections(collection_id INTEGER PRIMARY KEY,name,query_json,created_at);
                    CREATE TABLE assets(asset_id TEXT PRIMARY KEY);
                    INSERT INTO assets VALUES('a');
                    CREATE TABLE collection_items(collection_id,asset_id REFERENCES assets(asset_id));
                """)
            for name in ("keeper-ratings.sqlite","hold-review.sqlite", "organization.sqlite"):
                with closing(sqlite3.connect(latest / name)) as db:
                    db.executescript("CREATE TABLE example(x); INSERT INTO example VALUES(1)")
            with closing(sqlite3.connect(latest / "keeper-ratings.sqlite")) as db:
                db.executescript("""
                    CREATE TABLE frame_votes(a,hash_a,revision_a,b,hash_b,revision_b,vote,
                        PRIMARY KEY(a,hash_a,revision_a,b,hash_b,revision_b));
                    INSERT INTO frame_votes VALUES('a','h1','v1','b','h2','v1',-1);
                    INSERT INTO frame_votes VALUES('a','h1','v1','b','h3','v2',0);
                """)
            usage = "viewer-usage.sqlite"
            for generation in (original, latest):
                with closing(sqlite3.connect(generation / usage)) as db:
                    db.executescript("""
                        CREATE TABLE requests(id TEXT PRIMARY KEY,created TEXT,model TEXT,kind TEXT,
                            status TEXT,input INTEGER,output INTEGER,estimated_usd REAL);
                        INSERT INTO requests VALUES('old','t1','model','search','validated',20,5,0.01);
                        INSERT INTO requests VALUES('pending','t2','model','review','unknown',NULL,NULL,NULL);
                    """)
            with closing(sqlite3.connect(latest / usage)) as db:
                db.executescript("""
                    INSERT INTO requests VALUES('new','t3','model','search','received',15,2,0.02);
                    INSERT INTO requests VALUES('lost','t4','model','review','unknown',NULL,NULL,NULL);
                """)
                expected_usage = db.execute("SELECT * FROM requests ORDER BY id").fetchall()
                for change in ("UPDATE requests SET estimated_usd=0 WHERE id='old'",
                               "DELETE FROM requests WHERE id='pending'",
                               "UPDATE requests SET estimated_usd=-1 WHERE id='new'"):
                    db.execute(change)
                    db.commit()
                    with self.assertRaisesRegex(ValueError, "viewer"):
                        reverse_copy(original, latest, output)
                    self.assertFalse(output.exists())
                    db.executemany("INSERT OR REPLACE INTO requests VALUES(?,?,?,?,?,?,?,?)", expected_usage)
                    db.commit()
            (latest / usage).rename(root / "saved-usage")
            with self.assertRaisesRegex(ValueError, "viewer"):
                reverse_copy(original, latest, output)
            self.assertFalse(output.exists())
            (root / "saved-usage").rename(latest / usage)
            archive = latest / "browser-imports-v1/fixture.json"
            archive.parent.mkdir()
            archive.write_text(json.dumps(dict(storage={"photosignal-viewer-2000-01-v2-draft":"sample"},groups=[])))
            file = latest / "collections-v1/local.json"
            file.parent.mkdir()
            file.write_text(json.dumps(dict(id="local",title="Sample",month="2000-01",
                                            members=[dict(id="absent",reason="test")])))
            with self.assertRaises(sqlite3.IntegrityError):
                reverse_copy(original, latest, output)
            self.assertFalse(output.exists())
            file.write_text(file.read_text().replace("absent","a"))
            from unittest.mock import patch

            def damaged_snapshot(source, dest):
                snapshot_database(source, dest)
                if source.name == usage:
                    with closing(sqlite3.connect(dest)) as staged, staged:
                        staged.execute("DELETE FROM requests WHERE id='lost'")

            with patch("scripts.rollback_copy.snapshot_database", side_effect=damaged_snapshot):
                with self.assertRaisesRegex(ValueError, "Viewer usage replay failed"):
                    reverse_copy(original, latest, output)
            self.assertFalse(output.exists())
            reverse_copy(original, latest, output)
            self.assertEqual((output / inventory).read_bytes(), (latest / inventory).read_bytes())
            self.assertTrue((output / guard).is_file())
            with closing(sqlite3.connect(output / "keeper-ratings.sqlite")) as db:
                self.assertEqual(db.execute("SELECT hash_b,revision_b,vote FROM frame_votes ORDER BY revision_b").fetchall(),
                                 [("h2","v1",-1),("h3","v2",0)])
            with closing(sqlite3.connect(output / usage)) as db:
                self.assertEqual(db.execute("SELECT * FROM requests ORDER BY id").fetchall(), expected_usage)
            for sql, undo in [("UPDATE attempts SET cost=0 WHERE id=2","UPDATE attempts SET cost=0.5 WHERE id=2"),
                              ("DELETE FROM attempts WHERE id=3","INSERT INTO attempts VALUES(3,'c','unknown','t3',NULL,1.0)")]:
                with closing(sqlite3.connect(latest / ledger)) as db:
                    db.executescript(sql)
                    with self.assertRaisesRegex(ValueError, "Billing history mismatch"):
                        reverse_copy(original, latest, root / "unsafe")
                    self.assertFalse((root / "unsafe").exists())
                    db.executescript(undo)
            (latest / guard).rename(root / "saved")
            with self.assertRaisesRegex(ValueError, "Incomplete billing history"):
                reverse_copy(original, latest, root / "missing")
            (root / "saved").rename(latest / guard)
            self.assertEqual(reconcile(output)["*"], [3,1500000000,1000000000])
            self.assertEqual((output / archive.relative_to(latest)).read_bytes(), archive.read_bytes())
            self.assertEqual((output / "collections-v1/local.json").read_bytes(), file.read_bytes())
            self.assertEqual(json.loads((output / "history/settings.json").read_text())["mode"],"paused")
            with closing(sqlite3.connect(output / "catalog.sqlite")) as db:
                self.assertEqual(db.execute("PRAGMA user_version").fetchone(),(0,))
                self.assertEqual(db.execute("SELECT asset_id FROM collection_items").fetchall(),[("a",)])
            for name in ("keeper-ratings.sqlite","hold-review.sqlite", "organization.sqlite"):
                with closing(sqlite3.connect(output / name)) as db:
                    self.assertEqual(db.execute("SELECT * FROM example").fetchall(),[(1,)])
            with closing(sqlite3.connect(latest / ledger)) as db:
                db.executescript("UPDATE attempts SET cost=0 WHERE id=1")
            with self.assertRaises(ValueError):
                reverse_copy(original, latest, root / "bad")
            self.assertFalse((root / "bad").exists())
