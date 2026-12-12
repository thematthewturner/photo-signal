"""Build a local 8×10 proof sheet from a Photo Signal ranked gallery (macOS)."""
import argparse
import configparser
from concurrent.futures import ThreadPoolExecutor
from datetime import date
import html
from io import BytesIO
import json
import math
import os
from pathlib import Path
from statistics import median
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile

from PIL import Image, ImageChops, ImageCms, ImageDraw, ImageOps, ImageStat

ROOT = Path(__file__).resolve().parents[1]
TOOLS = ROOT / "tools/print"
PRINT_CACHE = Path.home() / "Library/Caches/PhotoSignalBuild/print"
BASE = Path.home() / "Library/Application Support/PhotoSignal"
SRGB = ImageCms.ImageCmsProfile(ImageCms.createProfile("sRGB")).tobytes()


def ranked(base, year, limit, gallery=None):
    source = (gallery or base / f"profile/best-of-{year}.html").read_text()
    payload = re.search(r'<script type="application/json" id="data">(.*?)</script>', source, re.S)
    if not payload:
        raise ValueError("Missing gallery data")
    photos = json.loads(payload[1])[str(year)]["photos"][:limit]
    if not photos:
        raise ValueError("The gallery contains no ranked photos")
    rows = []
    with sqlite3.connect((base / "catalog.sqlite").resolve().as_uri() + "?mode=ro", uri=True) as db:
        for rank, photo in enumerate(photos, 1):
            day = date.fromisoformat(photo["date"]).isoformat()
            asset = photo.get("id")
            if not asset:  # Older galleries stored only the capture date and caption.
                matches = db.execute("""
                    SELECT a.asset_id FROM assets a JOIN semantic_metadata s USING(asset_id)
                    WHERE a.active=1 AND a.media_type=1 AND substr(a.created_at,1,10)=?
                      AND json_extract(s.classification_json,'$.caption')=?
                """, (day, photo["caption"])).fetchall()
                if len(matches) != 1:
                    raise ValueError(f"Rank {rank} matched {len(matches)} assets. Rebuild the ranked gallery.")
                asset = matches[0][0]
            rows.append((rank, day, asset))
    return rows


def axis_start(center, size, frame, faces):
    # Slide the proposed crop just enough to include all faces (with 3% margin if possible).
    start = round(center - size / 2)
    for margin in (round(size * .03), 0):
        low = max([0] + [math.ceil(end * frame) + margin - size for _, end in faces])
        high = min([frame - size] + [math.floor(begin * frame) - margin for begin, _ in faces])
        if low <= high:
            return max(low, min(start, high))
    return max(0, min(start, frame - size))


def framing(image, faces):
    w, h = image.size
    across, down = (5, 4) if w > h else (4, 5)
    unit = min(w // across, h // down)
    if not unit:
        raise ValueError("Source too small for an 8×10 crop")
    preview = image.copy()
    preview.thumbnail((384, 384))
    command = ["node", str(TOOLS / "crop.cjs"), str(preview.width), str(preview.height),
               str(across), str(down), json.dumps(faces)]
    result = subprocess.run(command, env={**os.environ, "NODE_PATH": str(PRINT_CACHE / "node_modules")}, input=preview.convert("RGBA").tobytes(), capture_output=True)
    if result.returncode:
        raise RuntimeError(result.stderr.decode())
    box = json.loads(result.stdout)
    cw, ch = across * unit, down * unit
    left = axis_start((box["x"] + box["width"]/2) * w/preview.width, cw, w,
                      [(l, r) for l, _, r, _ in faces])
    top = axis_start((box["y"] + box["height"]/2) * h/preview.height, ch, h,
                     [(t, b) for _, t, _, b in faces])
    return left, top, left + cw, top + ch


def automatic_edit(cropped, faces):
    """Measure the cropped photo and choose a bounded correction for a first proof."""
    sample = cropped.copy()
    sample.thumbnail((384, 384))
    luminance = sample.convert("L")
    hist = luminance.histogram()

    def percentile(fraction):
        threshold = fraction * sample.width * sample.height
        total = 0
        for value, count in enumerate(hist):
            total += count
            if total >= threshold:
                return value
        return 255

    def clamp(value, low, high):
        return max(low, min(value, high))

    dark, mid, bright = (percentile(q) for q in (.12, .50, .97))
    face_midpoints = []
    for left, top, right, bottom in faces:
        x, y = (left + right) / 2, (top + bottom) / 2
        dx, dy = (right - left) * .25, (bottom - top) * .25
        box = (round((x - dx) * sample.width), round((y - dy) * sample.height),
               round((x + dx) * sample.width), round((y + dy) * sample.height))
        if 0 <= box[0] < box[2] <= sample.width and 0 <= box[1] < box[3] <= sample.height:
            face_hist = luminance.crop(box).histogram()
            face_midpoints.append(sum(i * n for i, n in enumerate(face_hist)) / sum(face_hist))
    subject = median(face_midpoints) if face_midpoints else mid
    exposure = round(clamp((122 - subject) / 170, -.18, .30 if bright < 232 else .13), 2)
    shadows = round(clamp((46 - dark) * .48 + max(0, 112 - subject) * .20, 0, 24))
    highlights = round(clamp((bright - 209) * .60, 0, 24))
    contrast = round(clamp((148 - (bright - dark)) / 11, 0, 7))

    # Only estimate a cast from bright, near-neutral pixels and cap the correction.
    # This avoids neutralizing strongly colored subjects or mixed lighting.
    channels = iter(sample.tobytes())
    neutrals = [(r - g, b - g) for r, g, b in zip(channels, channels, channels, strict=True)
                if 125 < g < 238 and max(r, g, b) - min(r, g, b) <= 18]
    red = blue = .50
    if len(neutrals) >= sample.width * sample.height * .06:
        red = round(.50 - clamp(median(r for r, _ in neutrals) / 420, -.018, .018), 3)
        blue = round(.50 - clamp(median(b for _, b in neutrals) / 420, -.018, .018), 3)
    denoise = mid < 100 and dark < 36 and exposure > .12
    note = (f"Auto edit · {exposure:+.2f} EV · shadows +{shadows} · highlights −{highlights}"
            + (" · mild noise reduction" if denoise else ""))
    return dict(note=note, exposure=exposure, highlights=highlights, shadows=shadows,
                contrast=contrast, red=red, blue=blue, denoise=denoise,
                sharpen=58 if denoise else 74)


def develop(cropped, work, stem, edit):
    """Render photo-specific controls through RawTherapee without a JPEG intermediate."""
    settings = configparser.ConfigParser()
    settings.optionxform = str
    settings.read_dict({
        "Version": {"Version": 357},
        "Exposure": {"Auto": "false", "Compensation": edit["exposure"], "Contrast": edit["contrast"]},
        "Shadows & Highlights": {"Enabled": "true", "Shadows": edit["shadows"],
                                 "Highlights": edit["highlights"], "Radius": 60},
        "RGB Curves": {"Enabled": "true", "LumaMode": "false",
                       "rCurve": f'1;0;0;0.5;{edit["red"]};1;1;',
                       "gCurve": "0;", "bCurve": f'1;0;0;0.5;{edit["blue"]};1;1;'},
        "Directional Pyramid Denoising": {"Enabled": str(edit["denoise"]).lower(),
                                          "Luma": 6, "LMethod": "SLI", "Chroma": 8,
                                          "CMethod": "MAN", "C2Method": "MANU", "Method": "Lab"},
        "Sharpening": {"Enabled": "true", "Method": "usm", "Radius": 0.55,
                       "Amount": edit["sharpen"]},
        "Color Management": {"OutputProfile": "RTv4_sRGB", "OutputProfileIntent": "Relative"},
    })
    settings.read_dict(edit.get("tools", {}))
    profile = work / f"{stem}.pp3"
    with profile.open("w") as stream:
        settings.write(stream, space_around_delimiters=False)
    src = work / f"{stem}-crop.png"
    dest = work / f"{stem}-edit.tif"
    cropped.save(src, icc_profile=SRGB)
    subprocess.run(["rawtherapee-cli", "-o", str(dest), "-t", "-b8", "-p",
                    str(profile), "-c", str(src)], check=True, timeout=180,
                   env={**os.environ, "OMP_NUM_THREADS": "3"})
    with Image.open(dest) as result:
        if result.size != cropped.size or not result.info.get("icc_profile"):
            raise ValueError(f"RawTherapee returned unexpected size or color profile for rank {stem}")
        return ImageCms.profileToProfile(result, BytesIO(result.info["icc_profile"]),
                                         BytesIO(SRGB), outputMode="RGB")


def render(source, folder, rank, day, edit=None, auto=False, jpeg_only=False):
    stem = f"{rank:03d}"
    faces = json.loads((source / f"{stem}.json").read_text())
    with Image.open(source / f"{stem}.png") as original:
        image = original.convert("RGB")  # Source helper already color-managed into sRGB.
    crop = framing(image, faces)
    l, t, r, b = crop
    warnings = []
    padding = (0, 0, 0, 0)
    cuts_face = any(x * image.width < l or y * image.height < t or
                    z * image.width > r or v * image.height > b for x, y, z, v in faces)
    if cuts_face and jpeg_only:
        # Fit the whole frame inside the print ratio at native pixel density.
        across, down = (5, 4) if image.width > image.height else (4, 5)
        unit = max(math.ceil(image.width / across), math.ceil(image.height / down))
        extra_x, extra_y = unit * across - image.width, unit * down - image.height
        padding = (extra_x // 2, extra_y // 2, extra_x - extra_x // 2, extra_y - extra_y // 2)
        l, t, r, b = 0, 0, image.width, image.height
        warnings.append("White border preserves the full frame and all detected faces")
    elif cuts_face:
        warnings.append("Crop cuts a detected face")
    cropped = image.crop((l, t, r, b))
    if auto:
        edit = automatic_edit(cropped, [((x * image.width - l) / cropped.width,
                                        (y * image.height - t) / cropped.height,
                                        (z * image.width - l) / cropped.width,
                                        (v * image.height - t) / cropped.height)
                                       for x, y, z, v in faces])
    print_width = cropped.width + padding[0] + padding[2]
    print_height = cropped.height + padding[1] + padding[3]
    if jpeg_only and min(print_width, print_height) < 800:
        raise ValueError(f"Rank {rank} is below Mpix’s minimum resolution for 8×10")
    if min(print_width, print_height) < 2000:
        warnings.append("Below optimal 8×10 resolution")
    base = f"{stem}_{day}_8x10"
    current = f"{base}_current.jpg"
    corrected = f"{base}_{'edited' if edit else 'corrected'}.jpg"
    if edit:
        with tempfile.TemporaryDirectory(dir=source) as work:
            adjusted = develop(cropped, Path(work), stem, edit)
    else:
        adjusted = Image.blend(cropped, ImageOps.autocontrast(cropped, cutoff=0.5), .20)
    if jpeg_only:
        for warning in warnings:
            print(f"Rank {rank}: {warning}", file=sys.stderr)
        if any(padding):
            adjusted = ImageOps.expand(adjusted, padding, fill="white")
        with tempfile.TemporaryDirectory(dir=folder) as destination:
            filename = f"{base}.jpg"
            staged = Path(destination) / filename
            adjusted.save(staged, quality=96, subsampling=0, icc_profile=SRGB)
            staged.replace(folder / filename)
        return None
    for filename, pixels in [(current, cropped), (corrected, adjusted)]:
        pixels.save(folder / filename, quality=96, subsampling=0, icc_profile=SRGB)
        pixels.thumbnail((1600, 1600))
        pixels.save(folder / ("proof-" + filename), quality=91, icc_profile=SRGB)
    ImageDraw.Draw(image).rectangle((l, t, r-1, b-1), outline="#ffca44", width=max(2, round(image.width/150)))
    image.thumbnail((560, 480))
    image.save(folder / f"{stem}-frame.jpg", quality=88, icc_profile=SRGB)
    return dict(rank=rank, date=day, current=current, corrected=corrected, crop=crop,
                width=r-l, height=b-t, faces=len(faces), warnings=warnings, edit=edit)


def proof(folder, rows):
    cards = []
    for row in rows:
        rank = row["rank"]
        notes = " · ".join([f"{row['width']} × {row['height']} px", f"{row['faces']} detected faces",
                             *row["warnings"]])
        escaped = html.escape(notes)
        edit = row.get("edit")
        edit_label = "After · RawTherapee" if edit else "After · Contrast correction"
        edit_note = f"<p>{html.escape(edit['note'])}</p>" if edit else ""
        current, corrected = row["current"], row["corrected"]
        dimensions = f'width="{row["width"]}" height="{row["height"]}"'
        cards.append(f"""<section><h2>#{rank:02} &nbsp; {row['date']}</h2><p>{escaped}</p>{edit_note}
        <div class="grid">
          <figure><figcaption><label><input type="radio" name="r{rank}" checked value="{current}">
            Before · Apple Photos</label></figcaption>
            <a href="{current}" target="_blank" title="Open full-resolution before">
              <img src="proof-{current}" loading="lazy" {dimensions} alt="Before edit, rank {rank}"></a></figure>
          <figure><figcaption><label><input type="radio" name="r{rank}" value="{corrected}">
            {edit_label}</label></figcaption>
            <a href="{corrected}" target="_blank" title="Open full-resolution after">
              <img src="proof-{corrected}" loading="lazy" {dimensions} alt="After edit, rank {rank}"></a></figure>
        </div>
        <div class="actions"><a class="save" href="{current}" download>Export selected JPEG</a>
        <details><summary>View crop outline</summary>
          <img src="{rank:03}-frame.jpg" loading="lazy" alt="Original frame with proposed crop outlined"></details>
        </div></section>""")
    template = (TOOLS / "proof.html").read_text()
    (folder / "index.html").write_text(template.replace("__CARDS__", "\n".join(cards)))


def unique_print_sources(picks, staging, deduplicate):
    """Use conservative pixel similarity so distinct shots from the same event survive."""
    fingerprints = []
    selected = []
    for rank, day, asset in picks:
        stem = f"{rank:03d}"
        source = staging / f"{stem}.png"
        if not source.is_file() or not (staging / f"{stem}.json").is_file():
            print(f"Rank {rank}: Full-resolution photo or face data unavailable", file=sys.stderr)
            continue
        if deduplicate:
            with Image.open(source) as image:
                aspect = image.width / image.height
                fingerprint = image.resize((32, 32), Image.Resampling.BOX).convert("RGB")
            duplicate = next((previous for previous, previous_day, ratio, other in fingerprints
                              if abs(aspect - ratio) < .02
                              and max(ImageStat.Stat(ImageChops.difference(fingerprint, other)).mean)
                              <= (4 if day == previous_day else 1.5)), None)
            if duplicate is not None:
                print(f"Rank {rank}: Near duplicate of rank {duplicate}", flush=True)
                continue
            fingerprints.append((rank, day, aspect, fingerprint))
        selected.append((rank, day, asset))
    return selected


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--year", type=int, default=2026)
    parser.add_argument("--limit", type=int, default=10)
    parser.add_argument("--base", type=Path, default=BASE)
    parser.add_argument("--output", type=Path, required=True, help="New output folder")
    parser.add_argument("--proof", action="store_true", help="Include comparison HTML and both versions")
    parser.add_argument("--jobs", type=int, default=1, help="Parallel render workers")
    parser.add_argument("--deduplicate", action="store_true", help="Skip visually matching photos")
    parser.add_argument("--gallery", type=Path, help="Ranked Photo Signal gallery HTML")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--edits", type=Path, help="Photo-specific RawTherapee settings keyed by rank")
    mode.add_argument("--auto", action="store_true", help="Choose RawTherapee adjustments per photo")
    args = parser.parse_args(argv)
    if not 1 <= args.jobs <= 8:
        parser.error("--jobs must be between 1 and 8")
    if args.limit < 1 or args.output.exists():
        parser.error("Choose a positive limit and a new output folder")
    os.umask(0o077)
    picks = ranked(args.base, args.year, args.limit, args.gallery)
    edits = json.loads(args.edits.read_text()) if args.edits else {}
    if (args.auto or args.edits) and not shutil.which("rawtherapee-cli"):
        parser.error("RawTherapee editing requires rawtherapee-cli on PATH")
    if not shutil.which("node") or not any((root / "node_modules/smartcrop/package.json").is_file() for root in (PRINT_CACHE, TOOLS)):
        parser.error("Smartcrop requires Node.js and `zsh scripts/setup-print.sh`")
    if args.edits and set(edits) != {f"{rank:03d}" for rank, _, _ in picks}:
        parser.error("Provide an edit for each selected rank")
    folder = args.output.resolve()
    folder.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as work:
        staging = Path(work)
        ids = staging / "ids.json"
        ids.write_text(json.dumps([asset for _, _, asset in picks]))
        helper = staging / "print-sources"
        module_cache = PRINT_CACHE / "module-cache"
        module_cache.mkdir(parents=True, exist_ok=True)
        subprocess.run(["swiftc", "-module-cache-path", str(module_cache),
                        str(TOOLS / "PrintSources.swift"), "-Xlinker", "-sectcreate",
                        "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker",
                        str(TOOLS / "Info.plist"), "-o", str(helper)], check=True)
        subprocess.run([helper, ids, staging], check=True)
        out = staging / "output"
        jpeg_only = bool(args.auto or args.edits) and not args.proof
        out.mkdir()
        selected = unique_print_sources(picks, staging, args.deduplicate)

        def render_one(pick):
            rank, day, _ = pick
            print(f"Preparing ranked photo {rank}/{len(picks)}", flush=True)
            try:
                row = render(staging, out, rank, day, edits.get(f"{rank:03d}"),
                             auto=args.auto, jpeg_only=jpeg_only)
                return True, row
            except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
                if not jpeg_only:
                    raise
                print(f"Rank {rank}: Export failed: {error}", file=sys.stderr)
                return False, None

        with ThreadPoolExecutor(max_workers=args.jobs) as executor:
            results = list(executor.map(render_one, selected))
        completed = sum(ok for ok, _ in results)
        if not completed:
            raise RuntimeError("No photos were exported")
        print(f"Exported {completed} of {len(picks)} ranked photos", flush=True)
        rows = [row for ok, row in results if ok and row is not None]
        if not jpeg_only:
            proof(out, rows)
            (out / "manifest.json").write_text(json.dumps(rows, indent=2))
        # Only finished derivatives may enter a user-selected destination.
        with tempfile.TemporaryDirectory(dir=folder.parent) as destination:
            publish = Path(destination) / "finished"
            shutil.copytree(out, publish)
            publish.rename(folder)
    print(folder if jpeg_only else folder / "index.html")


if __name__ == "__main__":
    main()
