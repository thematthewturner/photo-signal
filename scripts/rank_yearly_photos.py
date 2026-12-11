#!/usr/bin/env python3
"""Rank current catalog classifications and build a private annual gallery."""
import argparse
import base64
from collections import Counter, defaultdict
from datetime import datetime
import json
import math
import os
from pathlib import Path
import re
import sqlite3

BASE = Path.home() / "Library/Application Support/PhotoSignal"
TEMPLATE = Path(__file__).resolve().parents[1] / "web/yearly-picks.html"
PENALTIES = {
    "blur": {"mild": 12, "strong": 45},
    "exposure_issue": {"dark": 16, "bright": 16, "mixed": 10},
    "obstruction": {"partial": 12, "strong": 35},
}
MOMENT = re.compile(r"\b(birthday|wedding|graduation|celebration|concert|sunset|wildlife|hiking|landmark)\b", re.I)


WARMTH = re.compile(r"\b(smil\w*|laugh\w*|hug\w*|embrac\w*|candid|hold(?:ing)? hands)\b", re.I)


def ranking_features(record, favorite, people):
    quality = record.get("quality") or {}
    technical = 100 - sum(p.get(quality.get(k), 0 if quality.get(k) == "none" else 8)
                          for k, p in PENALTIES.items())
    words = " ".join([record.get("caption", ""), *(record.get("search_phrases") or [])])
    warmth = min(100, 24 * len(set(WARMTH.findall(words.lower()))))
    significance = min(100, 55 * bool(favorite) + 12 * min(people, 3) + 25 * bool(MOMENT.search(words)))
    return technical, warmth, significance


WARMTH_FAMILIES = (
    (r"\bsmil\w*\b", 25),
    (r"\b(laugh\w*|giggling)\b", 35),
    (r"\b(hug\w*|embrac\w*|cuddl\w*|holding hands|arms? around)\b", 40),
    (r"\b(high.five|cheering|dancing together|playing together)\b", 25),
)
EVENT = re.compile(r"\b(birthday|wedding|graduation|anniversary|reunion|recital|christmas|thanksgiving|concert)\b", re.I)


def refined_features(record, favorite, people):
    technical, _, _ = ranking_features(record, favorite, people)
    technical -= 8 * bool(record.get("needs_higher_resolution"))
    evidence = " ".join([
        record.get("caption", ""),
        *(r.get("label", "") for r in record.get("activities", []) if r.get("certainty") == "clear"),
        *(r.get("relation", "") for r in record.get("relationships", []) if r.get("certainty") == "clear"),
    ])
    warmth = min(100, sum(value for pattern, value in WARMTH_FAMILIES if re.search(pattern, evidence, re.I)))
    context = " ".join([record.get("caption", ""), *(record.get("search_phrases") or [])])
    event_points = 28 if EVENT.search(context) else (10 if MOMENT.search(context) else 0)
    significance = min(100, 55 * bool(favorite) + 9 * min(people, 2) + event_points)
    return max(0, technical), warmth, significance


def fit_weights(path, features=None):
    export = json.loads(path.read_text())
    if export["methods"][1:4] != ["Technical", "Warmth proxy", "Significance proxy"]:
        raise ValueError("Expected the Photo Signal training export")
    order = {"No": 0, "Maybe": 1, "Yes": 2}
    rows = [((features[r["id"]] if features is not None else r["scores"][1:4]), 2 if r["labels"].get("must") else order[r["labels"]["keeper"]])
            for r in export["examples"] if r.get("labels") and r["labels"].get("keeper") in order
            and (features is None or r["id"] in features)]
    pairs = [([a - b for a, b in zip(x, z)], y - w)
             for x, y in rows for z, w in rows if y > w]
    if not pairs:
        raise ValueError("Training needs examples with different keeper ratings")

    def loss(weights):
        errors = [max(0, 10 - sum(a * b for a, b in zip(delta, weights))) * importance
                  for delta, importance in pairs]
        prior = sum((a - b) ** 2 for a, b in zip(weights, (.25, .30, .45)))
        return sum(errors) / len(errors) + 2 * prior

    grid = [(t / 20, w / 20, (20 - t - w) / 20)
            for t in range(2, 11) for w in range(2, 19 - t)]
    weights = min(grid, key=loss)
    print(f"Fitted {len(rows)} ratings. Technical, warmth, significance: {weights}", flush=True)
    return weights


def score(record, favorite, pixels):
    quality = record.get("quality") or {}
    if any(quality.get(key) == "strong" for key in ("blur", "obstruction")):
        return None
    points = 60
    reasons = []
    for key, penalties in PENALTIES.items():
        flag = quality.get(key)
        points -= penalties.get(flag, 0 if flag == "none" else 8)
    if all(quality.get(key) == "none" for key in PENALTIES):
        reasons.append("No technical issue flagged")
    if favorite:
        points += 24
        reasons.append("Apple Photos favorite")
    if MOMENT.search(" ".join(record.get("search_phrases") or [])):
        points += 5
        reasons.append("Distinctive scene or occasion")
    if record.get("needs_higher_resolution"):
        points -= 8
    points += min(4, math.log2(max(1, pixels / 1_000_000)))
    return points, reasons


def select(candidates, limit=25):
    selected = []
    hashes = set()
    months = Counter()
    days = Counter()
    scenes = Counter()
    remaining = sorted(candidates, key=lambda p: (-p["score"], p["date"], p["id"]))
    while remaining and len(selected) < limit:
        eligible = [p for p in remaining if (not p["hash"] or p["hash"] not in hashes)
                    and days[p["date"][:10]] < 2
                    and all(abs(p["time"] - q["time"]) > 90 for q in selected)]
        if not eligible:
            break
        best = max(eligible, key=lambda p: p["score"] - 4 * months[p["date"][:7]]
                   - 7 * days[p["date"][:10]] - 3 * scenes[p["scene"]])
        remaining.remove(best)
        selected.append(best)
        hashes.add(best["hash"])
        months[best["date"][:7]] += 1
        days[best["date"][:10]] += 1
        if best["scene"]:
            scenes[best["scene"]] += 1
    return selected


def select_by_score(candidates, limit):
    selected = []
    hashes = set()
    for photo in sorted(candidates, key=lambda p: (-p["score"], p["date"], p["id"])):
        digest = photo["hash"]
        if digest and digest in hashes:
            continue
        hashes.add(digest)
        selected.append(photo)
        if len(selected) == limit:
            break
    return selected


def previews(base, wanted):
    result = {}
    for manifest in sorted((base / "sandbox-cache").glob("????-??/manifest.jsonl"), reverse=True):
        if len(result) == len(wanted):
            break
        with manifest.open() as stream:
            for line in stream:
                try:
                    row = json.loads(line)
                except ValueError:
                    continue
                asset = row.get("asset_id")
                if asset not in wanted or asset in result or row.get("modified_at") != wanted[asset]:
                    continue
                filename = (row.get("files") or {}).get("768")
                if filename:
                    path = manifest.parent / filename
                    if path.is_file():
                        encoded = base64.b64encode(path.read_bytes()).decode("ascii")
                        result[asset] = "data:image/jpeg;base64," + encoded
    return result


def build(base, output, weights=None, refined_training=None, year_filter=None, limit=25, dark=False, month_filter=None, min_score=None, no_variety=False, include_previews=True):
    candidates = defaultdict(list)
    totals = Counter()
    indexed = Counter()
    db = base / "catalog.sqlite"
    with sqlite3.connect(db.as_uri() + "?mode=ro", uri=True) as connection:
        for asset, date, modified, favorite, width, height, digest, raw, people in connection.execute("""
            SELECT a.asset_id, a.created_at, a.modified_at, a.favorite, a.width, a.height,
                   s.input_sha256, s.classification_json,
                   (SELECT count(*) FROM people p WHERE p.asset_id=a.asset_id AND p.source='apple_photos')
            FROM assets AS a LEFT JOIN semantic_metadata AS s
              ON s.asset_id = a.asset_id AND s.source_modified_at = a.modified_at
            WHERE a.active = 1 AND a.media_type = 1 AND a.created_at >= '1900-01-01'
              AND (? IS NULL OR substr(a.created_at, 1, 4) = ?)
        """, (None if refined_training else year_filter, year_filter)):
            try:
                captured = datetime.fromisoformat(date)
            except ValueError:
                continue
            year = str(captured.year)
            if not 1900 <= captured.year <= datetime.now().year:
                continue
            in_month = month_filter is None or captured.month == month_filter
            if in_month:
                totals[year] += 1
            elif not refined_training:
                continue
            if not raw:
                continue
            record = json.loads(raw)
            if in_month:
                indexed[year] += 1
            if record.get("image_type") not in ("photo", "panorama"):
                continue
            rating = score(record, favorite, (width or 0) * (height or 0))
            if rating is None and weights is None and refined_training is None:
                continue
            points, reasons = rating or (0, ["Strong blur or obstruction flagged"])
            if weights is not None:
                features = ranking_features(record, favorite, people)
                points = sum(a * b for a, b in zip(features, weights))
                if features[1]:
                    reasons.append("Expression or gesture in the caption")
                if people:
                    reasons.append("Apple Photos people labels")
            features = refined_features(record, favorite, people) if refined_training else None
            if features and features[1]:
                reasons.append("Visible expression or interaction in the AI metadata")
            settings = (record.get("scene") or {}).get("settings") or []
            candidates[year].append({
                "id": asset, "date": date, "modified": modified, "time": captured.timestamp(),
                "hash": digest, "score": points, "scene": settings[0].lower() if settings else "",
                "caption": record.get("caption", ""), "reasons": reasons, "features": features,
            })
    if refined_training:
        weights = fit_weights(refined_training, {p["id"]: p["features"] for rows in candidates.values() for p in rows})
        for rows in candidates.values():
            for p in rows:
                p["score"] = sum(a * b for a, b in zip(p["features"], weights))
    if year_filter:
        totals = Counter({year_filter: totals[year_filter]})
        candidates = {year_filter: candidates[year_filter]}
    choose = select_by_score if no_variety else select
    picks = {}
    for year, rows in candidates.items():
        eligible = [photo for photo in rows
                    if (month_filter is None or int(photo["date"][5:7]) == month_filter)
                    and (min_score is None or photo["score"] >= min_score)]
        picks[year] = choose(eligible, limit)
        if min_score is not None:
            print(f"{year}: {len(eligible)} photos at or above {min_score:g}; {len(picks[year])} selected",
                  flush=True)
    wanted = {p["id"]: p["modified"] for rows in picks.values() for p in rows}
    images = previews(base, wanted) if include_previews else {}
    if dark and include_previews:
        cache = output.parent / "gallery-previews"
        for asset in wanted.keys() - images.keys():
            path = cache / (asset.replace("/", "_") + ".jpg")
            if path.is_file():
                images[asset] = "data:image/jpeg;base64," + base64.b64encode(path.read_bytes()).decode("ascii")
    years = {}
    for year in sorted(totals, reverse=True):
        years[year] = {
            "total": totals[year], "indexed": indexed[year],
            "photos": [dict(id=p["id"], score=p["score"], date=p["date"][:10], caption=p["caption"], reasons=p["reasons"],
                            image=images.get(p["id"])) for p in picks.get(year, [])],
        }
    output.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    payload = json.dumps(years).replace("<", "\\u003c")
    if dark:
        template = TEMPLATE.with_name("dark-gallery.html").read_text()
        ids = output.with_suffix(".preview-ids.json")
        ids.write_text(json.dumps(sorted(wanted.keys() - images.keys())))
        staged = output.with_suffix(".tmp")
        staged.write_text(template.replace("__GALLERY_DATA__", payload), encoding="utf-8")
        staged.replace(output)
        print(f"{output}: {len(images)} previews for {len(wanted)} picks; missing IDs in {ids}")
        return
    template = TEMPLATE.read_text()
    if weights is not None:
        template = template.replace("<h1>Top photos by year</h1>", "<h1>Personalized top photos by year</h1>")
        start = template.index("<p>Ranks use")
        end = template.index("</p>", start)
        recipe = ", ".join(f"{v:.0%} {k}" for v, k in zip(weights, ("technical quality", "warmth", "significance")))
        template = template[:start] + (
            f"<p>Weights fitted from your keeper ratings: {recipe}. " +
            ("Warmth counts distinct types of expressions or interactions in captions and structured labels. " if refined_training else "Warmth uses caption cues. ") +
            "Significance uses favorites, Apple Photos people labels, and occasion cues. "
            "The final selection favors variety across dates and scenes.</p>"
        ) + template[end + 4:]
    output.write_text(template.replace("__YEARLY_PICKS__", payload), encoding="utf-8")
    print(output)
    print({y: len(v["photos"]) for y, v in years.items() if v["photos"]})
    print(f"{len(images)} cached previews for {len(wanted)} ranked photos")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, default=BASE)
    parser.add_argument("--output", type=Path, default=BASE / "profile/yearly-picks.html")
    parser.add_argument("--training", type=Path)
    parser.add_argument("--refined", action="store_true", help="Recompute features before fitting the training labels")
    parser.add_argument("--year", type=int)
    parser.add_argument("--month", type=int, choices=range(1, 13), help="Restrict picks to a month of --year")
    parser.add_argument("--limit", type=int, default=25)
    parser.add_argument("--dark", action="store_true")
    parser.add_argument("--min-score", type=float, help="Minimum score before selection")
    parser.add_argument("--no-variety", action="store_true", help="Keep all unique picks in score order")
    parser.add_argument("--print-jobs", type=int, default=1, help="Parallel RawTherapee workers")
    parser.add_argument("--prepare-prints", type=Path, metavar="FOLDER",
                        help="Prepare automatic RawTherapee edits for this year's ranked photos")
    args = parser.parse_args()
    if not 1 <= args.limit <= 250:
        parser.error("--limit must be between 1 and 250")
    if args.month and not args.year:
        parser.error("--month requires --year")
    if args.refined and not args.training:
        parser.error("--refined requires --training")
    if args.prepare_prints and not args.year:
        parser.error("--prepare-prints requires --year")
    if args.prepare_prints and args.prepare_prints.exists():
        parser.error("--prepare-prints requires a new output folder")
    os.umask(0o077)
    build(args.base.resolve(), args.output.resolve(),
          fit_weights(args.training) if args.training and not args.refined else None,
          refined_training=args.training if args.refined else None,
          year_filter=str(args.year) if args.year else None, limit=args.limit, dark=args.dark, month_filter=args.month,
          min_score=args.min_score, no_variety=args.no_variety, include_previews=not args.prepare_prints)
    if args.prepare_prints:
        from prepare_print import main as prepare_prints

        prepare_prints(["--year", str(args.year), "--limit", str(args.limit), "--auto",
                        "--base", str(args.base), "--gallery", str(args.output),
                        "--output", str(args.prepare_prints), "--jobs", str(args.print_jobs)]
                       + (["--deduplicate"] if args.no_variety else []))
