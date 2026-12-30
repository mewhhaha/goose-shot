"""Generate or check the CPU chart on GitHub Pages from a published benchmark run."""

import argparse
import json
import math
from pathlib import Path
import re
import statistics

from check_speed import cases


PAGE = Path("docs/index.html")
RESULTS = Path("bench/results")
CHART = '<script id="timing-data" type="application/json" data-revision="'
REPORT = "https://github.com/mewhhaha/goose-shot/blob/main/bench/results/"


def measurements(revision):
    data = {}
    warm, first = [], []
    for name in ("skyline", "pottery", "celadon", "celadon-move"):
        report = json.loads((RESULTS / f"{name}-{revision}.json").read_bytes())
        rows = data[name] = {}
        # The captions describe this specific experiment. Fail if the
        # protocol changes so the text can be revised at the same time.
        assert report["trials"] == 3
        if name.startswith("celadon"):
            assert report["workers"] == 4 and report["bounces"] == 5 and report["samples_per_pixel"] == 4
            assert report["format"] == "PNG" and report["shutter_degrees"] == 0
            preview = report["preview_settings"]
            assert preview["preset"] == "--preview" and preview["shade_block"] > 1
            if name == "celadon":
                assert report["frame"] == 57
            else:
                assert report["frames"] == list(range(50, 58))
            for row in report["runs"]:
                assert row["size"] not in rows
                times = rows[row["size"]] = {}
                for mode, who in (("blood", "bloodshot"), ("full", "goose_shot"), ("preview", "preview")):
                    values = row[who]["wall_s"]
                    assert len(values) == 3 and all(math.isfinite(x) and x > 0 for x in values)
                    times[mode] = statistics.median(values)
                    assert times[mode] == row[who]["median_s"] and row[who]["identical_repeats"]
            assert set(rows) == {"640x360", "1920x1080"}
        else:
            assert report["goose_interpolation"] and report["launches"] == 5
            # Identify the published scenes independently of file names.
            geometry = {"skyline": (46577, 59774), "pottery": (10522, 21026)}[name]
            assert (report["mesh"]["vertices"], report["mesh"]["triangles"]) == geometry
            for _, speed, cold in cases(report, "rgb"):
                warm.append(speed)
                first.append(cold)
            for row in report["runs"]:
                if row["mode"] == "rgb":
                    a, b = row["goose_shot"], row["bloodshot"]
                    assert (a["width"], a["height"], a["bounces"]) == (1920, 1080, 1)
                    assert (a["vertices"], a["triangles"]) == geometry
                    assert a["shade_block"] == 1 and not a["balanced_preview"]
                    key = f'{row["cores"]}-{row["spp"]}'
                    rows[key] = {"warm": [a["median_ms"], b["median_ms"]],
                                 "first": [a["first_frame_ms"], b["first_frame_ms"]]}
            assert set(rows) == {"1-1", "1-4", "4-1", "4-4"}
    assert len(warm) == len(first) == 8
    return data, f"{min(warm):.2f}× to {max(warm):.2f}×", sum(s >= 10 for s in first)


def generate(html, revision):
    data, span, reached = measurements(revision)
    goose, blood = data["skyline"]["4-1"]["warm"]
    chart = json.dumps(data, separators=(",", ":"), allow_nan=False)
    chart = chart.replace('},"', '},\n          "')
    start = html.index('<p>', html.index('id="perf-title"'))
    end = html.index('">Read the benchmarks', start)
    html = html[:start] + f'''<p>Goose Shot rendered direct lighting <strong>{span} faster</strong> than Bloodshot across eight warm 1080p tests. With setup included, {reached} of 8 reached 10×. Compare those frames with a five-bounce film render.</p>
        <a class="text-link" href="{REPORT}{revision}.md''' + html[end:]
    start = html.index('<!-- CPU measurements -->')
    end = html.index('          <p id="method"', start)
    return html[:start] + f'''<!-- CPU measurements -->
        {CHART}{revision}">
          {chart}
        </script>
        <figure aria-live="polite" aria-atomic="true">
          <figcaption class="stats"><strong id="factor">{blood/goose:.2f}×</strong> faster<span>1080p · 4 CPUs</span></figcaption>
          <div class="bar ours">
            <div class="label">Goose Shot <strong>{goose:.2f} ms</strong></div>
            <div class="track"><div style="width: {100*goose/blood:.2f}%"></div></div>
          </div>
          <div class="bar theirs">
            <div class="label">Bloodshot <strong>{blood:.2f} ms</strong></div>
            <div class="track"><div></div></div>
          </div>
''' + html[end:]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", metavar="REVISION", help="update the chart using this results suffix")
    args = parser.parse_args()
    page = PAGE.read_text(encoding="utf-8")
    rev = args.write or page.split(CHART, 1)[1].split('"', 1)[0]
    if not re.fullmatch("[0-9a-f]{7,40}", rev) or not (RESULTS / f"{rev}.md").is_file():
        parser.error("expected a published report revision")
    updated = generate(page, rev)
    if args.write:
        PAGE.write_text(updated, encoding="utf-8")
    elif updated != page:
        parser.error(f"stale chart, run python3 bench/page_timings.py --write {rev}")
    print(f"Checked 24 CPU comparisons against {rev}")
