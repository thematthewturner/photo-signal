"""Time ten fresh macOS processes opening the native Library on a synthetic fixture."""
from pathlib import Path
from statistics import median
import subprocess
import sys
import tempfile
import time


def measure(checks):
    with tempfile.TemporaryDirectory(prefix="signal-grid-") as directory:
        root = Path(directory).resolve()
        subprocess.run([checks, "--seed-launch", root, "--textured"], check=True, timeout=120)
        samples = []
        for _ in range(10):
            started = time.monotonic_ns()
            result = subprocess.run([checks, "--measure-launch", root], check=True, timeout=20,
                                    stdout=subprocess.PIPE)
            ready = int(result.stdout)
            if not started < ready <= time.monotonic_ns():
                raise ValueError("Clock mismatch")
            samples.append((ready - started) / 1e6)
        print("Fresh process ms", [round(t, 2) for t in samples])
        print("First ms %.2f, subsequent median ms %.2f, maximum ms %.2f" %
              (samples[0], median(samples[1:]), max(samples)))


if __name__ == "__main__":
    measure(Path(sys.argv[1]).resolve(strict=True))
