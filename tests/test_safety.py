"""Offline regression tests. Each worker gets its own synthetic catalog."""
import base64
import contextlib
import io
import json
from pathlib import Path
import sqlite3
import sys
import tempfile
import unittest
from unittest import mock

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
import catalog
import cloud_index as cloud
import curate_photos as curate
import interpret_search as search


def preview():
    buffer = io.BytesIO()
    Image.new('RGB', (18, 16)).save(buffer, 'JPEG', exif=b'Exif\0\0PRIVATE')
    return buffer.getvalue()


class Safety(unittest.TestCase):
    def test_recovery_blocks_dispatch(self):
        (self.base / 'READ_ONLY_RECOVERY').touch()
        with mock.patch.object(cloud, 'BASE', self.base), self.assertRaisesRegex(RuntimeError, 'Recovery copies'):
            cloud.run(self.month, 35, 1)

    def setUp(self):
        stack = contextlib.ExitStack()
        self.addCleanup(stack.close)
        self.base = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        self.month = '2000-01'
        self.source = self.base / 'sandbox-cache' / self.month
        self.source.mkdir(parents=True)
        self.folder = self.base / 'cloud-index' / self.month
        self.viewer = self.base / 'Library/Application Support/PhotoSignal/october-viewer'
        self.viewer.mkdir(parents=True)
        self.image = self.source / 'test.jpg'
        self.image.write_bytes(preview())
        row = dict(asset_id='PRIVATE-ID', sample_id='PRIVATE-SAMPLE', modified_at='v1',
                   files={'768': 'test.jpg'})
        (self.source / 'manifest.jsonl').write_text(json.dumps(row) + '\n')
        (self.source / 'summary.json').write_text('{}')
        stack.enter_context(mock.patch.object(cloud, 'BASE', self.base))
        stack.enter_context(mock.patch.object(curate, 'BASE', self.viewer))
        stack.enter_context(mock.patch.object(Path, 'home', return_value=self.base))
        stack.enter_context(mock.patch.object(cloud, 'STOP', False))
        stack.enter_context(mock.patch.object(cloud, 'refresh_people', return_value={'status':'complete'}))
        connect = catalog.connect
        stack.enter_context(mock.patch.object(catalog, 'connect', side_effect=lambda: connect(self.base)))
        self.key = stack.enter_context(mock.patch.object(cloud.subprocess, 'run'))
        self.key.return_value.stdout = 'synthetic'
        self.network = stack.enter_context(mock.patch.object(cloud.urllib.request, 'urlopen', side_effect=TimeoutError))
        self.output = stack.enter_context(contextlib.redirect_stdout(io.StringIO()))

    def report(self):
        return json.loads((self.folder / 'progress.json').read_text())

    def test_legacy_worker_cannot_bypass_native_guard(self):
        (self.base / 'billing-guard.sqlite').touch()
        with self.assertRaisesRegex(RuntimeError, 'Native billing history'):
            cloud.run(self.month, 35, 1)
        self.network.assert_not_called()

    def test_legacy_entry_cannot_bypass_cap(self):
        prior = self.base / 'cloud-index' / '1999-12'
        prior.mkdir(parents=True)
        with contextlib.closing(cloud.open_run(prior)) as db, db:
            db.execute("INSERT INTO attempts(status,cost,reservation) VALUES('success',34.995,0)")
            db.execute("INSERT INTO attempts(status,reservation) VALUES('unknown',?)", (cloud.RESERVE,))
        for cap in (None, 500):
            cloud.run(self.month, 2, 24, global_budget=cap)
            self.network.assert_not_called()
            self.assertEqual(self.report()['phase'], 'budget_paused')

    def test_reservation_before_send_and_timeout_survives_changed_bytes(self):
        def timeout(*args, **kwargs):
            with contextlib.closing(sqlite3.connect(self.folder / 'run.sqlite')) as db:
                self.reserved = db.execute('SELECT status,reservation FROM attempts').fetchone()
            raise TimeoutError
        self.network.side_effect = timeout
        cloud.run(self.month, 2, 24)
        self.assertEqual(self.reserved, ('running', cloud.RESERVE))
        self.assertEqual(self.report()['phase'], 'attention_required')
        self.assertEqual(self.report()['concurrency'], 1)
        self.assertNotIn('PRIVATE', self.output.getvalue())
        Image.new('RGB', (16, 16)).save(self.image)
        cloud.run(self.month, 2, 1)
        self.network.assert_called_once()
        self.assertEqual(self.report()['reserved_usd'], cloud.RESERVE)
        self.assertEqual(self.report()['counts'], {'unknown':1})

    def test_global_lock(self):
        self.folder.mkdir(parents=True)
        with (self.folder.parent / 'global-worker.lock').open('a') as lock:
            cloud.fcntl.flock(lock, cloud.fcntl.LOCK_EX)
            with self.assertRaisesRegex(RuntimeError, 'already indexing'):
                cloud.run(self.month, 2, 1)
        self.network.assert_not_called()

    def test_published_pick_mapping(self):
        self.test_payload_and_local_pick_mapping(published=True)

    def test_payload_and_local_pick_mapping(self, published=False):
        import hashlib
        uri = 'data:image/jpeg;base64,' + base64.b64encode(preview()).decode()
        candidate = dict(id='PRIVATE-ID', date='PRIVATE-DATE', favorite=True,
                         caption='PRIVATE-CAPTION', quality='PRIVATE-QUALITY', preview=uri)
        folder = self.viewer
        data = dict(snapshot='fixture', photos=[candidate])
        request = dict(ids=['PRIVATE-ID'], query='best', limit=1)
        if published:
            folder = folder / 'published'
            folder.mkdir()
            request['generation'] = data['generation'] = '1'*32
        raw = json.dumps(data).encode()
        (folder / 'curation-data.json').write_bytes(raw)
        if published:
            request['curationSHA256'] = hashlib.sha256(raw).hexdigest()
        result = {'picks':[dict(id='1', reason='Clear composition')]}
        self.network.side_effect = None
        self.network.return_value = io.BytesIO(json.dumps({'usage':{},'choices':[{'message':{'content':json.dumps(result)}}]}).encode())
        with mock.patch('sys.stdin', io.StringIO(json.dumps(request))):
            curate.main()
        self.assertEqual(json.loads(self.output.getvalue())['picks'][0]['id'], 'PRIVATE-ID')
        self.assertIn('photosignal-fireworks', self.key.call_args.args[0])
        self.check_payload()
        self.network.side_effect = TimeoutError
        cloud.run(self.month, 2, 1)
        self.check_payload()

    def check_payload(self):
        data = self.network.call_args.args[0].data
        self.assertNotIn(b'PRIVATE', data)
        content = json.loads(data)['messages'][1]['content']
        image = base64.b64decode(content[-1]['image_url']['url'].split(',')[1])
        self.assertNotIn(b'PRIVATE', image)

    def test_bad_search_answer_still_logs_viewer_usage(self):
        self.network.side_effect = None
        self.network.return_value = io.BytesIO(b'{"usage":{"prompt_tokens":8},"choices":[{"message":{"content":"?"}}]}')
        with mock.patch('sys.stdin', io.StringIO('{"query":"PRIVATE"}')), self.assertRaises(ValueError):
            search.main()
        record = (self.viewer / 'search-usage.jsonl').read_text()
        self.assertNotIn('PRIVATE', record)
        self.assertEqual(json.loads(record)['usage']['prompt_tokens'], 8)
        self.assertFalse(self.folder.exists())
