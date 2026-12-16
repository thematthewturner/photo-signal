import importlib.util,json,tempfile,unittest
from pathlib import Path
from unittest import mock
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'scripts'))
import catalog,cloud_index
from PIL import Image
spec=importlib.util.spec_from_file_location('snapshot',Path(__file__).resolve().parents[1]/'scripts/build_october_viewer.py')
snapshot=importlib.util.module_from_spec(spec);spec.loader.exec_module(snapshot)
class SnapshotTests(unittest.TestCase):
    def test_hash_failure_keeps_previous_snapshot(self):
        with tempfile.TemporaryDirectory() as tmp:
            base=Path(tmp);folder=base/'october-viewer';folder.mkdir();(folder/'index.html').write_text('previous good snapshot')
            runfolder=base/'cloud-index/2026-09';runfolder.mkdir(parents=True)
            run=cloud_index.open_run(runfolder)
            preview=base/'preview.jpg';Image.new('RGB',(20,20),'green').save(preview)
            run.execute("INSERT INTO jobs(job_id,asset_id,sample_id,input_sha256,source_modified_at,path,status) VALUES('j','a','1','incorrect','v1',?,'success')",(str(preview),));run.commit();run.close()
            db=catalog.connect(base);catalog.upsert_asset(db,dict(asset_id='a',modified_at='v1',created_at='2026-09-10T12:00:00Z'))
            db.execute("INSERT INTO semantic_metadata VALUES('a','v1','model','hash','prompt','{}','','now')");db.commit();db.close()
            with mock.patch.object(snapshot,'BASE',base),self.assertRaisesRegex(ValueError,'hash mismatch'):
                snapshot.build('2026-09')
            self.assertEqual((folder/'index.html').read_text(),'previous good snapshot')

class SnapshotPublicationTests(unittest.TestCase):
    def test_interrupt_at_every_staged_file(self):
        import subprocess
        import signal
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            names = ['curation-data.json','allowed-assets.json','index.html','current-month.txt','scope.json']
            (folder/'curation-usage.jsonl').write_text('preserve')
            snapshot.publish(folder, dict.fromkeys(names,'old'))
            child = """
import os,signal,sys
from pathlib import Path
import build_october_viewer as snap
sync = os.fsync
count = 0
def interrupt(fd):
    global count
    sync(fd)
    count += 1
    if count == int(sys.argv[2]):
        os.kill(os.getpid(),signal.SIGKILL)
snap.os.fsync = interrupt
snap.publish(Path(sys.argv[1]),dict.fromkeys(sys.argv[3:],'new'))
"""
            for position in range(1,len(names)+1):
                result = subprocess.run([sys.executable,'-B','-c',child,tmp,str(position),*names],
                                        cwd=Path(snapshot.__file__).parent,timeout=20)
                self.assertEqual(result.returncode,-signal.SIGKILL)
                self.assertEqual([(folder/'published'/name).read_text() for name in names], ['old']*5)
            snapshot.publish(folder, dict.fromkeys(names,'new'))
            self.assertEqual([(folder/'published'/name).read_text() for name in names], ['new']*5)
            self.assertEqual((folder/'curation-usage.jsonl').read_text(),'preserve')

    def test_scope_hash_and_revision(self):
        import hashlib
        from contextlib import closing
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            runfolder = base/'cloud-index/2026-09'
            runfolder.mkdir(parents=True)
            preview = base/'preview.jpg'
            Image.new('RGB',(20,20),'green').save(preview)
            digest = hashlib.sha256(preview.read_bytes()).hexdigest()
            with closing(cloud_index.open_run(runfolder)) as run, run:
                run.execute("INSERT INTO jobs(job_id,asset_id,sample_id,input_sha256,source_modified_at,path,status) VALUES('j','a','1',?,'v1',?,'success')",(digest,str(preview)))
            with closing(catalog.connect(base)) as db, db:
                catalog.upsert_asset(db,dict(asset_id='a',modified_at='v1',created_at='2026-09-10T12:00:00Z'))
                db.execute("INSERT INTO semantic_metadata VALUES('a','v1','model',?,'prompt',?,'','now')",
                           (digest,json.dumps(dict(caption='test',quality={}))))
            current = base/'october-viewer/published'
            with mock.patch.object(snapshot,'BASE',base):
                snapshot.build('2026-09')
                scope = json.loads((current/'scope.json').read_text())
                self.assertEqual(scope['ids'],['a'])
                self.assertEqual(scope['curationSHA256'],hashlib.sha256((current/'curation-data.json').read_bytes()).hexdigest())
                self.assertIn(scope['generation'],(current/'index.html').read_text())
                self.assertEqual(scope['generation'],json.loads((current/'curation-data.json').read_text())['generation'])
                with closing(cloud_index.open_run(runfolder)) as run, run:
                    run.execute("UPDATE jobs SET source_modified_at='v2'")
                snapshot.build('2026-09')
                self.assertEqual(json.loads((current/'allowed-assets.json').read_text()),[])
                with closing(cloud_index.open_run(runfolder)) as run, run:
                    run.execute("UPDATE jobs SET source_modified_at='v1',analysis_input_sha256='different'")
                snapshot.build('2026-09')
                self.assertEqual(json.loads((current/'allowed-assets.json').read_text()),[])

    def test_stale_curation_never_reads_key(self):
        import io
        import curate_photos
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder/'published').mkdir()
            (folder/'published/curation-data.json').write_text('{"generation":"new","photos":[]}')
            import hashlib
            digest = hashlib.sha256((folder/'published/curation-data.json').read_bytes()).hexdigest()
            for generation, checksum in [('old',digest), ('new','0'*64), ('new',None)]:
                request = io.StringIO(json.dumps(dict(generation=generation,curationSHA256=checksum,ids=["a"],query="test",limit=1)))
                with self.subTest(generation=generation,checksum=checksum), mock.patch.object(curate_photos,'BASE',folder), mock.patch.object(sys,'stdin',request), \
                     mock.patch.object(curate_photos.subprocess,'run') as key, self.assertRaisesRegex(ValueError,"Snapshot changed"):
                    curate_photos.main()
                key.assert_not_called()

if __name__ == "__main__":
    unittest.main()
