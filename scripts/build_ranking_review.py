"""Build a private annual ranking review from existing catalog data."""
from datetime import datetime
import hashlib
import json
import os
from pathlib import Path
import random
import sqlite3

from rank_yearly_photos import BASE, previews, ranking_features, score, select

YEARS = ("2025", "2026")


def build():
    rng = random.Random(42)
    rows = {year: [] for year in YEARS}
    database = BASE / "catalog.sqlite"
    with sqlite3.connect(database.as_uri() + "?mode=ro", uri=True) as db:
        for aid, date, modified, favorite, width, height, digest, raw, people in db.execute("""
            SELECT a.asset_id, a.created_at, a.modified_at, a.favorite, a.width, a.height,
                   s.input_sha256, s.classification_json,
                   (SELECT count(*) FROM people p WHERE p.asset_id=a.asset_id AND p.source='apple_photos')
            FROM assets a JOIN semantic_metadata s USING(asset_id)
            WHERE a.active=1 AND a.media_type=1 AND a.modified_at IS s.source_modified_at
              AND a.created_at >= '2025-01-01' AND a.created_at < '2027-01-01'
        """):
            r = json.loads(raw)
            if r.get("image_type") != "photo":
                continue
            technical, warmth, significance = ranking_features(r, favorite, people)
            baseline = score(r, favorite, (width or 0) * (height or 0))
            blend = .35 * technical + .25 * warmth + .40 * significance
            rows[date[:4]].append(dict(id=aid, date=date, modified=modified, hash=digest,
                time=datetime.fromisoformat(date).timestamp(), scene=((r.get("scene") or {}).get("settings") or [""])[0],
                score=blend, scores=[baseline[0] if baseline else -100, technical, warmth, significance, blend]))

    sample, pairs = [], []
    for year, pool in rows.items():
        rng.shuffle(pool)
        nearby = sorted(pool, key=lambda p: p["time"])
        neighbors = [(a, b) for a, b in zip(nearby, nearby[1:])
                     if 0 < b["time"] - a["time"] <= 15 and a["hash"] != b["hash"]]
        rng.shuffle(neighbors)
        buckets = [sorted(pool, key=lambda p: p["scores"][i], reverse=True)[:250] for i in range(5)]
        for bucket in buckets:
            rng.shuffle(bucket)
        buckets.append(pool)
        candidates = {p["id"]: p["modified"] for bucket in buckets for p in bucket[:45]}
        candidates.update({p["id"]: p["modified"] for pair in neighbors[:30] for p in pair})
        images = previews(BASE, candidates)
        chosen = {}
        for pair in neighbors[:30]:
            if all(p["id"] in images and p["id"] not in chosen for p in pair):
                chosen.update((p["id"], p) for p in pair)
                pair_ids = [p["id"] for p in pair]
                rng.shuffle(pair_ids)
                pairs.append(pair_ids)
                if len(chosen) == 6:
                    break
        for bucket in buckets:
            eligible = [p for p in bucket[:45] if p["id"] in images and p["id"] not in chosen]
            chosen.update((p["id"], p) for p in eligible[:4])
        for p in pool[:45]:
            if len(chosen) >= 30:
                break
            if p["id"] in images:
                chosen.setdefault(p["id"], p)
        if len(chosen) != 30:
            raise RuntimeError(f"Expected 30 viewable photos for {year}, got {len(chosen)}")
        diverse = select(list(chosen.values()))
        ranks = {p["id"]: len(diverse) - i for i, p in enumerate(diverse)}
        for p in chosen.values():
            p["scores"][4] = ranks.get(p["id"], 0)
            sample.append(dict(id=p["id"], year=year, image=images[p["id"]], scores=p["scores"]))
    rng.shuffle(sample)
    version = hashlib.sha256(json.dumps([p["id"] for p in sample]).encode()).hexdigest()[:16]
    payload = json.dumps(dict(photos=sample, pairs=pairs, version=version)).replace("<", "\\u003c")
    template = Path(__file__).resolve().parents[1] / "web/ranking-review.html"
    output = BASE / "profile/ranking-review.html"
    output.write_text(template.read_text().replace("__REVIEW_DATA__", payload))
    print(output, len(sample), "photos,", len(pairs), "pairs")


if __name__ == "__main__":
    os.umask(0o077)
    build()
