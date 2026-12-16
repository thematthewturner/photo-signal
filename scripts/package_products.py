"""Assemble both identities in fresh directories before publishing either."""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = (
    'scripts/preview_payload.py', 'scripts/catalog.py', 'scripts/profile_catalog.py',
    'scripts/cloud_index.py', 'scripts/build_october_viewer.py', 'scripts/curate_photos.py',
    'scripts/interpret_search.py', 'web/profile.html', 'web/october.html',
    'contracts/photo-classification-prompt.txt', 'contracts/photo-classification.schema.json',
)


def run(*args):
    subprocess.run(args, check=True)


def assemble(binary_dir, staging, agent):
    name = 'Photo Signal Indexer' if agent else 'Photo Signal'
    bundle = staging / (name + '.app')
    contents = bundle / 'Contents'
    resources = contents / 'Resources'
    resources.mkdir(parents=True)
    (contents / 'MacOS').mkdir()
    executable = 'PhotoSignalIndexer' if agent else 'PhotoSignal'
    shutil.copy(binary_dir / executable, contents / 'MacOS/PhotoSignal')
    for relative in RESOURCES:
        shutil.copyfile(ROOT / relative, resources / Path(relative).name)
    if not agent:
        shutil.copyfile(ROOT / "tools/print/vendor/smartcrop.js", resources / "smartcrop.js")
    metadata = dict(
        CFBundleExecutable='PhotoSignal', CFBundleName=name,
        CFBundleIdentifier='local.photosignal.indexer' if agent else 'local.photosignal.reader',
        CFBundleIconFile='AppIcon.icns', CFBundleVersion='2', CFBundleShortVersionString='2.0',
        CFBundlePackageType='APPL', LSMinimumSystemVersion='14.0',
        NSPhotoLibraryUsageDescription='Browse your library, prepare previews and add references to albums you confirm. Optional AI indexing sends rendered previews to Fireworks.',
    )
    if agent:
        metadata['LSUIElement'] = True
    (contents / 'Info.plist').write_bytes(plistlib.dumps(metadata))
    icon = staging / (executable + '.iconset')
    run('swift', ROOT / 'tools/AppIcon.swift', icon, *(['--indexer'] if agent else []))
    run('iconutil', '-c', 'icns', icon, '-o', resources / 'AppIcon.icns')
    run('xattr', '-cr', bundle)
    run('codesign', '--force', '--sign', '-', bundle)
    run('codesign', '--verify', '--deep', '--strict', bundle)
    return bundle


def main(binary_dir, output):
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output) as tmp:
        staging = Path(tmp)
        bundles = [assemble(binary_dir, staging, agent) for agent in (False, True)]
        destinations = [output / bundle.name for bundle in bundles]
        if os.environ.get('PHOTOSIGNAL_BUILD_APP'):
            destinations[0] = Path(os.environ['PHOTOSIGNAL_BUILD_APP']).resolve()
        if len(set(destinations)) != 2 or any(path.parent != output or path.suffix != '.app'
                                             for path in destinations):
            raise ValueError('Choose two distinct build bundles in the product folder')
        for dest in destinations:
            if dest.is_symlink() or (dest.exists() and not (dest/'Contents/MacOS/PhotoSignal').is_file()):
                raise ValueError('Refusing to replace an unrelated build')
        moved, published = [], []
        try:
            for src, dest in zip(bundles, destinations):
                if dest.exists():
                    backup = staging / (dest.name + '.previous')
                    dest.rename(backup)
                    moved.append((backup, dest))
                src.rename(dest)
                published.append((src, dest))
        except Exception:
            for src, dest in reversed(published):
                dest.rename(src)
            for backup, dest in reversed(moved):
                backup.rename(dest)
            raise
    print('Verified both products in', output)


if __name__ == '__main__':
    main(*(Path(arg).resolve() for arg in sys.argv[1:]))
