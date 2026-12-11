#!/usr/bin/env python3
"""Create an offline report of current photo classifications."""
import argparse
from collections import Counter, defaultdict
from datetime import datetime
import json
from pathlib import Path
import re
import sqlite3

BASE = Path.home() / "Library/Application Support/PhotoSignal"
TEMPLATE = Path(__file__).resolve().parents[1] / "web/semantic-profile.html"
THEMES = {
    "Travel & landmarks": r"airport|airplane|train station|hotel|landmark|touris[mt]|sightseeing",
    "Outdoors & nature": r"mountain|forest|trail|hiking|beach|lake|waterfall|garden|wildlife",
    "Food & dining": r"restaurant|cafe|bakery|meal|dining|dessert|cooking|food",
    "Celebrations": r"birthday|wedding|christmas|halloween|graduation|party|celebration",
    "Sports & fitness": r"soccer|basketball|baseball|tennis|gym|workout|skiing|sports",
    "Pets": r"dog|dogs|cat|cats|puppy|kitten|pet|pets",
    "Screens & documents": r"screenshot|screen shot|document|receipt|spreadsheet",
    "Art & culture": r"museum|gallery|sculpture|concert|theater|artwork|exhibition",
}


def labels(items):
    return {
        " ".join(value.lower().split())
        for item in items or []
        if isinstance(value := (item.get("label") if isinstance(item, dict) else item), str)
        and value.strip()
    }


def profile(database):
    groups = defaultdict(lambda: defaultdict(Counter))
    coverage = defaultdict(lambda: {"total": 0, "indexed": 0})
    person_names = {}
    months = defaultdict(lambda: {"total": 0, "indexed": 0})
    patterns = {name: re.compile(r"\b(?:" + expr + r")\b") for name, expr in THEMES.items()}
    with sqlite3.connect(database.as_uri() + "?mode=ro", uri=True) as db:
        rows = db.execute("""
            SELECT substr(a.created_at, 1, 7), s.classification_json
            FROM assets a LEFT JOIN semantic_metadata s ON s.asset_id = a.asset_id
                AND s.source_modified_at = a.modified_at
            WHERE a.active = 1 AND a.media_type = 1
        """)
        for month, raw in rows:
            year = month[:4] if month else None
            valid_month = bool(month and re.fullmatch(r"[0-9]{4}-(0[1-9]|1[0-2])", month) and int(year) >= 1900)
            if valid_month:
                months[month]["total"] += 1
            year = year if year and year.isdigit() and int(year) >= 1900 else "Unknown date"
            coverage[year]["total"] += 1
            if not raw:
                continue
            try:
                record = json.loads(raw)
            except ValueError:
                continue
            if not isinstance(record, dict):
                continue
            coverage[year]["indexed"] += 1
            if valid_month:
                months[month]["indexed"] += 1
            scene = record.get("scene") or {}
            categories = {
                "Settings": labels(scene.get("settings")),
                "Activities": labels(record.get("activities")),
                "Objects": labels(record.get("objects")),
                "Animals": labels(record.get("animals")),
                "Image types": labels([record.get("image_type")]),
            }
            keywords = set().union(*(terms for name, terms in categories.items() if name != "Image types"))
            source = "\n".join(keywords | categories["Image types"] | labels(record.get("search_phrases")))
            categories["Keywords"] = keywords
            categories["Themes"] = {name for name, pattern in patterns.items() if pattern.search(source)}
            people = record.get("people") or {}
            count = people.get("visible_count")
            if count is None:
                people_label = "People count unavailable"
            elif people.get("count_uncertain"):
                people_label = "People count uncertain"
            else:
                people_label = {0: "No people visible", 1: "One person", 2: "Two people"}.get(count, "Three or more people")
            categories["People"] = {people_label}
            quality = record.get("quality") or {}
            fields = {"Blur": "blur", "Exposure": "exposure_issue", "Obstruction": "obstruction"}
            for name, key in fields.items():
                categories[name] = {str(quality.get(key) or "unavailable").capitalize()}
            if all(quality.get(key) == "none" for key in fields.values()):
                categories["Quality summary"] = {"No issue flagged"}
            scopes = [year, "All years"] + ([month] if valid_month else [])
            for scope in scopes:
                for name, terms in categories.items():
                    groups[scope][name].update(terms)
        for month, name, count in db.execute("""
            SELECT substr(a.created_at, 1, 7), trim(p.name), count(DISTINCT a.asset_id)
            FROM people p JOIN assets a USING (asset_id)
            WHERE a.active = 1 AND a.media_type = 1
              AND p.source = 'apple_photos' AND trim(p.name) <> ''
            GROUP BY 1, trim(p.name) COLLATE NOCASE
        """):
            name = person_names.setdefault(name.casefold(), name)
            year = (month or "")[:4]
            if not year.isdigit() or int(year) < 1900:
                year = "Unknown date"
            for scope in [year, "All years"] + ([month] if month in months else []):
                groups[scope]["Named people"][name] += count
    coverage["All years"] = {key: sum(row[key] for row in coverage.values()) for key in ("total", "indexed")}
    return {
        "generated": datetime.now().astimezone().isoformat(timespec="minutes"),
        "coverage": coverage,
        "months": months,
        "groups": {
            year: {name: sorted(counts.items(), key=lambda item: (-item[1], item[0]))[:100]
                   for name, counts in categories.items()}
            for year, categories in groups.items()
        },
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", type=Path, default=BASE / "catalog.sqlite")
    parser.add_argument("--output", type=Path, default=BASE / "profile/keywords.html")
    args = parser.parse_args()
    results = profile(args.database.resolve())
    gallery = args.output.with_name("yearly-picks.html")
    if gallery.exists():
        match = re.search(r'<script type="application/json" id="data">(.*?)</script>',
                          gallery.read_text(encoding="utf-8"), re.S)
        if match:
            years = json.loads(match[1])
            results["highlights"] = [
                dict(photos[0], year=year)
                for year, group in sorted(years.items(), reverse=True)
                if (photos := [p for p in group["photos"] if p.get("image")])
            ][:9]
    with sqlite3.connect(args.database.resolve().as_uri() + "?mode=ro", uri=True) as db:
        results["inventory"] = dict(db.execute(
            "SELECT media_type, count(*) FROM assets WHERE active=1 GROUP BY media_type"
        ))
    results["databaseBytes"] = args.database.stat().st_size
    payload = json.dumps(results).replace("<", "\\u003c")
    args.output.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    args.output.write_text(TEMPLATE.read_text().replace("__PROFILE_DATA__", payload), encoding="utf-8")
    print(args.output)
    print(results["coverage"]["All years"])
    print({k:v[:8] for k,v in results["groups"]["All years"].items() if k in ("Themes","Keywords")})


if __name__ == "__main__":
    main()
