"""Add a creative RawTherapee variant to each selected print proof."""
import argparse
from html import escape
import json
import os
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from PIL import Image

from prepare_print import SRGB, develop


def build(source, output, variants):
    rows = json.loads((source / "manifest.json").read_text())[:len(variants)]
    if len(rows) != len(variants):
        raise ValueError("Each creative variant needs a corresponding proof")
    with TemporaryDirectory(dir=output.parent) as temporary:
        work = Path(temporary)
        staged = work / "comparison"
        staged.mkdir()
        cards = []
        for row, variant in zip(rows, variants, strict=True):
            current, corrected = row["current"], row["corrected"]
            filename = current.removesuffix("_current.jpg") + "_creative.jpg"
            with Image.open(source / current) as baseline:
                edited = develop(baseline, work, f"{row['rank']:03}", variant)
            edited.save(staged / filename, quality=96, subsampling=0, icc_profile=SRGB)
            edited.thumbnail((1600, 1600))
            edited.save(staged / ("proof-" + filename), quality=91, icc_profile=SRGB)
            for existing in (current, corrected):
                for asset in (existing, "proof-" + existing):
                    shutil.copyfile(source / asset, staged / asset)
            figures = []
            for name, label in ((current, "Apple Photos"), (corrected, "First edit"), (filename, "Creative edit")):
                figures.append(f"""<figure><figcaption>{label}</figcaption>
<a href="{escape(name, quote=True)}" target="_blank"><img src="proof-{escape(name, quote=True)}"
width="{row['width']}" height="{row['height']}" alt="{label}, photo {row['rank']}"></a>
<a download href="{escape(name, quote=True)}">Download JPEG</a></figure>""")
            cards.append(f"<section><h2>{escape(variant['title'])}</h2><p>{escape(variant['note'])}</p>"
                         f"<div class='grid'>{''.join(figures)}</div></section>")
        (staged / "index.html").write_text(f"""<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Photo Signal creative edits</title>
<style>
* {{box-sizing:border-box}}
body {{margin:0;background:#191a18;color:#f4f2eb;font:16px/1.5 system-ui,sans-serif}}
main {{max-width:2400px;margin:auto;padding:clamp(10px,2vw,34px)}}
h1 {{font:normal clamp(35px,5vw,68px)/1.1 Georgia,serif;margin:0}}
h2 {{margin:0;font-size:clamp(20px,2.5vw,30px)}}
p {{color:#cccfc6;margin:.3em 0 1em}}
section {{border-top:1px solid #545651;padding:24px 0 32px}}
.grid {{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:clamp(4px,1vw,16px)}}
figure {{margin:0}}
figcaption {{font-weight:650;margin-bottom:6px}}
img {{width:100%;height:auto;display:block;cursor:zoom-in}}
a {{color:#abd1aa}}
figure>a:last-child {{display:inline-block;margin-top:8px}}
</style><main><h1>Creative print edits</h1>
<p>Each row uses the same 8×10 crop. Click an image to inspect it at full resolution.</p>
{''.join(cards)}</main></html>""")
        staged.rename(output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("variants", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.output.exists():
        parser.error("Choose a new output folder")
    os.umask(0o077)
    build(args.source.resolve(), args.output.resolve(), json.loads(args.variants.read_text()))
