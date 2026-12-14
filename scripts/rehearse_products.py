"""Offline app-pair rollback rehearsal. Never register, launch or install."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

LABEL = "local.photosignal.indexer"
PRODUCTS = {"Photo Signal.app": "local.photosignal.reader", "Photo Signal Indexer.app": LABEL}
INDEXER = Path("Photo Signal Indexer.app/Contents/MacOS/PhotoSignal")


def verify(app):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if info["CFBundleIdentifier"] != PRODUCTS[app.name] or info["CFBundleExecutable"] != "PhotoSignal":
        raise ValueError("Unexpected product")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", "--deep", str(app)],
                   check=True, capture_output=True)


def manifest(folder):
    result = {}
    for name in PRODUCTS:
        app = folder / name
        if app.is_symlink() or not app.is_dir():
            raise ValueError("Missing product")
        for file in app.rglob("*"):
            if file.is_symlink() or not (file.is_dir() or file.is_file()):
                raise ValueError("Unsafe bundle entry")
            if file.is_file() and "__pycache__" not in file.relative_to(app).parts:
                result[file.relative_to(folder)] = (file.stat().st_mode, hashlib.sha256(file.read_bytes()).digest())
    return result


def copy_pair(source, target):
    expected = manifest(source)
    target.mkdir(mode=0o700)
    for name in PRODUCTS:
        shutil.copytree(source / name, target / name, ignore=shutil.ignore_patterns("__pycache__"),
                        copy_function=shutil.copy, symlinks=True)
        verify(target / name)
    if manifest(target) != expected or manifest(source) != expected:
        raise ValueError("Bundle changed")
    return expected


def paused_launcher(raw, original, restored):
    config = plistlib.loads(raw)
    if config.get("Label") != LABEL or config.get("ProgramArguments") != [str(original / INDEXER), "--background"]:
        raise ValueError("Unexpected launcher")
    # Retain the original bytes separately. Only an inert configuration is replayed.
    return plistlib.dumps(dict(Label=LABEL, Disabled=True, KeepAlive=False, RunAtLoad=False,
                                ProgramArguments=[str(restored / INDEXER), "--background"]))


def rehearse(installed, candidate, launcher):
    if launcher.is_symlink():
        raise ValueError("Unexpected launcher link")
    original = launcher.read_bytes() if launcher.exists() else None
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        archive, active = root / "previous", root / "Applications"
        baseline = copy_pair(installed, archive)
        if original is not None:
            (archive / "login.archive").write_bytes(original)
        current = copy_pair(candidate, active)
        active.rename(root / "retained")
        restored = copy_pair(archive, root / "staging")
        if restored != baseline or manifest(root / "retained") != current:
            raise ValueError("Product mismatch")
        if original is not None:
            data = (archive / "login.archive").read_bytes()
            if data != original or launcher.read_bytes() != original:
                raise ValueError("Login settings changed")
            inert = root / "login.disabled"
            inert.write_bytes(paused_launcher(data, installed, active))
            settings = plistlib.loads(inert.read_bytes())
            if not settings["Disabled"] or settings["RunAtLoad"] or settings["KeepAlive"]:
                raise ValueError("Unsafe startup")
        (root / "settings.json").write_text(json.dumps(dict(mode="paused", backfill=False)))
        (root / "staging").rename(active)
        for name in PRODUCTS:
            verify(active / name)
        if manifest(active) != baseline or manifest(installed) != baseline:
            raise ValueError("Restore mismatch")
        return original is not None


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("candidate", type=Path)
    args = parser.parse_args()
    home = Path.home()
    try:
        present = rehearse(home / "Applications", args.candidate.resolve(strict=True),
                           home / "Library/LaunchAgents" / (LABEL + ".plist"))
    except (OSError, ValueError, KeyError, plistlib.InvalidFileException, subprocess.SubprocessError) as error:
        raise SystemExit("Offline product rehearsal failed: " + type(error).__name__) from None
    print("Both restored signatures and manifests passed.", "Launcher replayed disabled." if present else "No launcher.")
