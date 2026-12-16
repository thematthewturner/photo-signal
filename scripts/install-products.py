#!/usr/bin/env python3
"""Install reviewed local builds. Optional per-user login startup; never starts paid indexing."""
import argparse, fcntl, os, plistlib, shutil, subprocess, uuid
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
LABEL='local.photosignal.indexer'
def launch_plist(app):
    base=Path.home()/'Library/Application Support/PhotoSignal'
    return dict(Label=LABEL,ProgramArguments=[str(app/'Contents/MacOS/PhotoSignal'),'--background'],RunAtLoad=True,
                KeepAlive={'SuccessfulExit':False},ThrottleInterval=60,ProcessType='Background',
                LimitLoadToSessionType='Aqua',StandardOutPath=str(base/'history/agent.log'),StandardErrorPath=str(base/'history/agent-error.log'))
PRODUCTS = {"Photo Signal.app": "local.photosignal.reader",
            "Photo Signal Indexer.app": LABEL}


def verify_bundle(bundle):
    info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
    if (info.get("CFBundleIdentifier") != PRODUCTS[bundle.name] or
            info.get("CFBundleExecutable") != "PhotoSignal"):
        raise ValueError("Wrong application identity")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(bundle)], check=True)


def restore_pair(apps, work):
    # Renames are reversible. The presence of a staged app means it was never
    # published or has already been moved back during a previous recovery.
    for name in reversed(PRODUCTS):
        dest = apps / name
        staged = work / "staged" / name
        backup = work / "original" / name
        if not staged.exists():
            if not dest.is_dir() or dest.is_symlink():
                raise ValueError("Interrupted installation needs manual recovery")
            dest.rename(staged)
        if backup.exists():
            if dest.exists() or dest.is_symlink():
                raise ValueError("Refusing to overwrite an unexpected bundle")
            backup.rename(dest)


def install_pair(apps, source):
    """Check both products before replacing either. Preserve every prior generation."""
    work = apps / ".PhotoSignal-install"
    with (apps / ".PhotoSignal-install.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if work.is_symlink():
            raise ValueError("Unsafe installation directory")
        if work.exists():
            if (work / "switching").is_file():
                restore_pair(apps, work)
            work.rename(apps / (".PhotoSignal-interrupted-" + uuid.uuid4().hex))
            raise SystemExit("Prior installation interrupted. Previous apps retained. Verify before retrying.")
        work.mkdir(mode=0o700)
        staged, original = work / "staged", work / "original"
        staged.mkdir()
        original.mkdir()
        try:
            for name in PRODUCTS:
                src, dest = source / name, apps / name
                if (src.is_symlink() or not src.is_dir() or dest.is_symlink() or
                        (dest.exists() and not dest.is_dir())):
                    raise ValueError("Missing or unsafe application bundle")
                shutil.copytree(src, staged / name, copy_function=shutil.copy, symlinks=True)
                subprocess.run(["xattr", "-cr", str(staged / name)], check=True)
                verify_bundle(staged / name)
        except BaseException:
            shutil.rmtree(work)
            raise
        (work / "switching").touch()
        try:
            for name in PRODUCTS:
                if (apps / name).exists():
                    (apps / name).rename(original / name)
                (staged / name).rename(apps / name)
            for name in PRODUCTS:
                verify_bundle(apps / name)
        except BaseException:
            restore_pair(apps, work)
            work.rename(apps / (".PhotoSignal-failed-" + uuid.uuid4().hex))
            raise
        archive = apps / (".PhotoSignal-previous-" + uuid.uuid4().hex)
        work.rename(archive)
        print("Both apps installed. Previous bundles preserved in", archive / "original")
        return archive / "original"


def main():
    p=argparse.ArgumentParser();p.add_argument('--login',action='store_true');p.add_argument('--remove-login',action='store_true');p.add_argument('--login-only',action='store_true');a=p.parse_args()
    plist=Path.home()/'Library/LaunchAgents'/f'{LABEL}.plist'
    domain=f'gui/{os.getuid()}'
    apps=Path.home()/'Applications'
    processes=subprocess.check_output(['ps','-axo','command='],text=True).splitlines()
    names=['Photo Signal','Photo Signal Indexer'] if not a.remove_login else ['Photo Signal Indexer']
    if any(line.startswith(str(apps/(name+'.app')/'Contents/MacOS/PhotoSignal')) for name in names for line in processes):
        raise SystemExit('Quit the installed products before installing or changing login startup. Indexer Quit drains active requests.')
    if a.remove_login:
        subprocess.run(['launchctl','bootout',f'{domain}/{LABEL}'],capture_output=True)
        plist.unlink(missing_ok=True);print('Login startup removed. Photo catalog preserved.');return
    apps=Path.home()/'Applications';apps.mkdir(exist_ok=True)
    if not a.login_only:
        source = Path(os.environ.get("PHOTOSIGNAL_PRODUCTS_DIR", Path.home() / "Library/Caches/PhotoSignalBuild/products"))
        install_pair(apps, source)
    if a.login or a.login_only:
        base=Path.home()/'Library/Application Support/PhotoSignal/history';base.mkdir(parents=True,exist_ok=True,mode=0o700)
        plist.parent.mkdir(parents=True,exist_ok=True)
        plist.write_bytes(plistlib.dumps(launch_plist(apps/'Photo Signal Indexer.app')));plist.chmod(0o600)
        subprocess.run(['launchctl','bootout',f'{domain}/{LABEL}'],capture_output=True)
        subprocess.run(['launchctl','bootstrap',domain,str(plist)],check=True)
        print('Login startup installed. A new installation remains paused until Watch latest is selected.')
if __name__=='__main__':main()
