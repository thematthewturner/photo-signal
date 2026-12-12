#!/usr/bin/env python3
"""Measure GLM throughput on disjoint groups of unindexed photos."""
import argparse
from datetime import datetime
from contextlib import closing
from statistics import median
import json
import re
import signal
import time

import cloud_index as cloud


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--month", default="2022-12")
    args = parser.parse_args()
    if not re.fullmatch(r"\d{4}-(0[1-9]|1[0-2])", args.month):
        parser.error("Expected a month in YYYY-MM format")

    def stop(*_):
        cloud.STOP = True

    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, stop)
    folder, source = cloud.month_paths(args.month)
    if not (source / "summary.json").is_file():
        parser.error("Export the month's previews to the local cache first")

    # Live indexing is serialized. Replay parallel workloads only with mocks.
    for width in (1,):
        if cloud.STOP:
            break
        started = time.monotonic()
        since = cloud.utc()
        cloud.run(args.month, 35, width, max_new=32, global_budget=35)
        elapsed = time.monotonic() - started
        with closing(cloud.open_run(folder)) as db:
            rows = db.execute(
                "SELECT status,error,started,finished,wall_seconds,cost FROM attempts WHERE started >= ?",
                (since,),
            ).fetchall()
        successes = sum(row["status"] == "success" for row in rows)
        errors = [row["error"] for row in rows if row["error"]]
        finishes = [row["finished"] for row in rows if row["finished"]]
        durations = [row["wall_seconds"] for row in rows if row["wall_seconds"] is not None]
        api_seconds = (
            (datetime.fromisoformat(max(finishes))
             - datetime.fromisoformat(min(row["started"] for row in rows))).total_seconds()
            if finishes else 0
        )
        print(json.dumps({
            "width": width, "attempts": len(rows), "saved": successes,
            "wall_seconds": round(elapsed, 1),
            "photos_per_minute": round(60 * successes / elapsed, 1),
            "api_photos_per_minute": round(60 * successes / api_seconds, 1) if api_seconds else None,
            "median_request_seconds": round(median(durations), 2) if durations else None,
            "estimated_usd": sum(row["cost"] or 0 for row in rows),
            "rate_limits": errors.count("HTTP 429"),
            "error_count": len(errors),
        }), flush=True)
        if errors or cloud.read(folder / "progress.json", {}).get("phase") != "batch_complete":
            break


if __name__ == "__main__":
    main()
