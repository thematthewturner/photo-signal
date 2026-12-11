#!/usr/bin/env python3
"""Export a ranked Photo Signal year as edited, full-resolution 8×10 JPEGs."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
import re
import sys

from PIL import Image, ImageCms

import prepare_print as printing
import rank_yearly_photos as ranking

ROOT = Path(__file__).resolve().parents[1]


def verify(folder, gallery, year):
    payload = re.search(r'<script type="application/json" id="data">(.*?)</script>',
                        gallery.read_text(), re.S)
    picks = json.loads(payload[1])[str(year)]["photos"]
    names = {f"{rank:03d}_{photo['date']}_8x10.jpg"
             for rank, photo in enumerate(picks, 1) if photo["date"].startswith(f"{year}-")}
    files = sorted(path for path in folder.iterdir() if path.name != ".DS_Store")
    if not files:
        raise ValueError("No JPEGs to verify")
    hashes = set()
    below_optimal = []
    for path in files:
        if not path.is_file() or path.name not in names:
            raise ValueError(f"Unexpected album file: {path.name}")
        digest = sha256(path.read_bytes()).digest()
        if digest in hashes:
            raise ValueError(f"Identical JPEG found: {path.name}")
        hashes.add(digest)
        with Image.open(path) as image:
            image.load()
            short, long = sorted(image.size)
            if image.format != "JPEG" or image.mode != "RGB" or short * 5 != long * 4 or short < 800:
                raise ValueError(f"Invalid Mpix 8×10 JPEG: {path.name}")
            profile = ImageCms.getOpenProfile(BytesIO(image.info["icc_profile"]))
            if "srgb" not in ImageCms.getProfileDescription(profile).lower():
                raise ValueError(f"Missing sRGB profile: {path.name}")
            if short < 2000:
                below_optimal.append(path.name)
    return {"selected": len(picks), "exported": len(files), "optimal_8x10": len(files) - len(below_optimal),
            "below_optimal_8x10": below_optimal, "folder": str(folder)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("year", type=int)
    parser.add_argument("--min-score", type=float, default=65)
    parser.add_argument("--training", type=Path, default=Path.home() / "Downloads/photo-signal-training-25.json")
    parser.add_argument("--base", type=Path, default=ranking.BASE)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--jobs", type=int, choices=range(1, 9), default=4)
    parser.add_argument("--verify-only", action="store_true", help="Check an existing export without touching Photos")
    args = parser.parse_args()
    default_folder = ROOT / "build/Mpix Albums" / str(args.year)
    legacy_folder = ROOT / f"build/mpix-{args.year}-album"
    if args.output is None and legacy_folder.exists() and not default_folder.exists():
        default_folder = legacy_folder
    folder = (args.output or default_folder).resolve()
    gallery = ROOT / f"build/album-picks-{args.year}.html"
    if not args.verify_only:
        if folder.exists():
            parser.error("Choose a new output folder for the export")
        if not args.training.is_file():
            parser.error("Locate the saved keeper ratings or supply their path with --training")
        os.umask(0o077)
        ranking.build(args.base.resolve(), gallery, refined_training=args.training,
                      year_filter=str(args.year), limit=sys.maxsize, dark=True,
                      min_score=args.min_score, no_variety=True, include_previews=False)
        printing.main(["--year", str(args.year), "--limit", str(sys.maxsize), "--base", str(args.base),
                       "--gallery", str(gallery), "--auto", "--deduplicate",
                       "--jobs", str(args.jobs), "--output", str(folder)])
    print(json.dumps(verify(folder, gallery, args.year), indent=2))


if __name__ == "__main__":
    main()
