"""Render the existing refined rankings with any available local previews."""
import base64
import json
import os
from pathlib import Path
import re
import sqlite3

BASE = Path.home() / "Library/Application Support/PhotoSignal"
PROFILE = BASE / "profile"


def main():
    os.umask(0o077)
    source = (PROFILE / "yearly-picks-refined.html").read_text()
    data = json.loads(re.search(r'<script type="application/json" id="data">(.*?)</script>', source, re.S)[1])
    ids = []
    with sqlite3.connect((BASE / "catalog.sqlite").as_uri() + "?mode=ro", uri=True) as db:
        for group in data.values():
            for photo in group["photos"]:
                if photo.get("image"):
                    continue
                date = photo["date"]
                matches = db.execute("""
                    SELECT a.asset_id FROM assets a JOIN semantic_metadata s USING(asset_id)
                    WHERE a.active=1 AND a.media_type=1 AND a.created_at >= ? AND a.created_at < ?
                      AND json_extract(s.classification_json, '$.caption') = ?
                """, (date, date + "Z", photo["caption"])).fetchall()
                if len(matches) != 1:
                    continue
                asset = matches[0][0]
                ids.append(asset)
                jpeg = PROFILE / "gallery-previews" / (asset.replace("/", "_") + ".jpg")
                if jpeg.is_file():
                    photo["image"] = "data:image/jpeg;base64," + base64.b64encode(jpeg.read_bytes()).decode("ascii")
    (PROFILE / "gallery-preview-ids.json").write_text(json.dumps(ids))
    template = Path(__file__).resolve().parents[1] / "web/dark-gallery.html"
    output = PROFILE / "top25-dark.html"
    staged = output.with_suffix(".tmp")
    staged.write_text(template.read_text().replace("__GALLERY_DATA__", json.dumps(data).replace("<", "\\u003c")))
    staged.replace(output)
    print(output)
    print(sum(bool(p.get("image")) for g in data.values() for p in g["photos"]), "previews")


if __name__ == "__main__":
    main()
