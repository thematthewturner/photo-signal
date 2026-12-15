#!/usr/bin/env python3
"""Create a private, self-contained viewer from the completed October SQL snapshot."""
import base64, hashlib, json, os, sqlite3, io, argparse, datetime, calendar, fcntl
import ctypes, sys, tempfile, uuid
from contextlib import closing
from PIL import Image
from pathlib import Path
os.umask(0o077)
BASE = Path.home() / 'Library/Application Support/PhotoSignal'


def publish(folder, files):
    """Stage only generated artifacts. Swap the entire directory in one syscall."""
    active = folder / "published"
    if active.is_symlink() or (active.exists() and not active.is_dir()):
        raise ValueError("Unsafe publication target")
    with tempfile.TemporaryDirectory(prefix=".snapshot-", dir=folder) as temporary:
        stage = Path(temporary) / "next"
        stage.mkdir(mode=0o700)
        for name, content in files.items():
            with (stage / name).open("x", encoding="utf-8") as stream:
                stream.write(content)
                stream.flush()
                os.fsync(stream.fileno())
        if not active.exists():
            stage.rename(active)
        else:
            if set(p.name for p in active.iterdir()) != set(files):
                raise ValueError("Unrecognized snapshot contents")
            libc = ctypes.CDLL(None, use_errno=True)
            if sys.platform == "darwin":
                result = libc.renamex_np(os.fsencode(stage), os.fsencode(active), 2)  # RENAME_SWAP
            elif sys.platform == "linux":
                result = libc.renameat2(-100, os.fsencode(stage), -100, os.fsencode(active), 2)
            else:
                raise RuntimeError("Atomic exchange unavailable")
            if result:
                raise OSError(ctypes.get_errno(), "Snapshot exchange failed")


def build(month):
    if len(month) != 7 or datetime.date.fromisoformat(month+"-01").strftime("%Y-%m") != month:
        raise ValueError("Invalid month")
    folder = BASE / 'october-viewer'
    folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    if folder.is_symlink():
        raise ValueError("Unsafe viewer directory")
    with (folder / 'build.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        with closing(sqlite3.connect((BASE / 'cloud-index' / month / 'run.sqlite').as_uri()+'?mode=ro', uri=True)) as run, \
             closing(sqlite3.connect((BASE / 'catalog.sqlite').as_uri()+'?mode=ro', uri=True)) as catalog:
            run.row_factory = catalog.row_factory = sqlite3.Row
            run.execute("BEGIN")
            catalog.execute("BEGIN")
            render(month, folder, run, catalog)


def render(month, folder, run, catalog):
    first=datetime.date.fromisoformat(month+"-01")
    if first.strftime("%Y-%m") != month: raise ValueError("Invalid month")
    photos = []
    for job in run.execute("SELECT * FROM jobs WHERE active=1 AND status='success' ORDER BY sample_id"):
        asset = catalog.execute('SELECT * FROM assets WHERE asset_id=? AND active=1', (job['asset_id'],)).fetchone()
        meta = catalog.execute('SELECT * FROM semantic_metadata WHERE asset_id=?', (job['asset_id'],)).fetchone()
        if not asset or not meta or meta['source_modified_at'] != asset['modified_at']: continue
        blob = Path(job['path']).read_bytes()
        if hashlib.sha256(blob).hexdigest() != job['input_sha256']: raise ValueError('Preview hash mismatch')
        digest = job['analysis_input_sha256'] if 'analysis_input_sha256' in job.keys() else None
        if job['source_modified_at'] != asset['modified_at'] or (digest or job['input_sha256']) != meta['input_sha256']:
            continue
        people = [dict(p) for p in catalog.execute('SELECT DISTINCT name,source FROM people WHERE asset_id=? ORDER BY name', (job['asset_id'],))]
        c = json.loads(meta['classification_json'])
        photos.append(dict(id=job['asset_id'], sample=job['sample_id'], date=asset['created_at'],
                           favorite=bool(asset['favorite']), width=asset['width'], height=asset['height'],
                           camera=asset['camera_model'], people=people, classification=c,
                           thumbnail='data:image/jpeg;base64,'+base64.b64encode(blob).decode(),
                           search=meta['search_text'], input_sha256=meta['input_sha256']))
    months=sorted([p.parent.name for p in (BASE/'cloud-index').glob('????-??/run.sqlite')],reverse=True)
    generation = uuid.uuid4().hex
    data = dict(generation=generation,month=month, months=months, timezone='America/New_York', photos=photos,
                snapshot=hashlib.sha256(''.join(p['id']+p['input_sha256'] for p in photos).encode()).hexdigest())
    template_path=Path(__file__).with_name('october.html')
    if not template_path.exists(): template_path=Path(__file__).resolve().parents[1]/'web/october.html'
    template = template_path.read_text()
    label=first.strftime('%B %Y'); short=first.strftime('%B')
    template=template.replace('October 2026',label).replace('October',short).replace('2026-10-01',month+'-01').replace('2026-10-31',month+'-'+str(calendar.monthrange(first.year,first.month)[1])).replace('01 — 31 OCT, 2026',f"01 — {calendar.monthrange(first.year,first.month)[1]} {first.strftime('%b').upper()}, {first.year}")
    if template.count('__PHOTO_DATA__') != 1: raise ValueError('Expected exactly one data placeholder')
    payload = json.dumps(data, ensure_ascii=False).replace('<', r'\u003c').replace('\u2028',r'\u2028').replace('\u2029',r'\u2029')
    html=template.replace('__PHOTO_DATA__',payload)
    review=[]
    for p in photos:
        image=Image.open(io.BytesIO(base64.b64decode(p['thumbnail'].split(',',1)[1]))).convert('RGB')
        image.thumbnail((384,384))
        out=io.BytesIO(); image.save(out,format='JPEG',quality=82)
        review.append(dict(id=p['id'],date=p['date'],favorite=p['favorite'],caption=p['classification']['caption'],quality=p['classification']['quality'],preview='data:image/jpeg;base64,'+base64.b64encode(out.getvalue()).decode()))
    ids = [p['id'] for p in photos]
    if len(set(ids)) != len(ids):
        raise ValueError("Duplicate snapshot asset")
    curation = json.dumps(dict(snapshot=data['snapshot'], generation=generation, photos=review))
    publish(folder, {
        "curation-data.json": curation,
        "allowed-assets.json": json.dumps(ids),
        "index.html": html,
        "current-month.txt": month,
        "scope.json": json.dumps(dict(generation=generation, month=month, ids=ids, curationSHA256=hashlib.sha256(curation.encode()).hexdigest())),
    })
    print(json.dumps({"photos":len(photos), "bytes":len(html.encode())}))


if __name__ == '__main__':
    parser=argparse.ArgumentParser();parser.add_argument('--month',default=datetime.date.today().strftime('%Y-%m'));args=parser.parse_args()
    build(args.month)
