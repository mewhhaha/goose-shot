"""Reproduce the measured, single-sample Wayfinder views on the agent page."""

import argparse
import json
from pathlib import Path
import shutil
import subprocess as sp
import tempfile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "docs/site/agents"
TURNS = ("0", "0.26", "0.52", "0.79", "1.05", "1.31", "1.57",
         "1.83", "2.09", "2.36", "2.62", "2.88", "3.14")


def render(temp):
    samples = []
    output = temp / "generated"
    output.mkdir()
    for i, turn in enumerate(TURNS):
        degrees = i * 15
        destination = temp / f"angle-{degrees}"
        cmd = ["./goose-shot", "visibility", "game/wayfinder", "--draft", "--object", "Enamel",
               "--set", "turn=" + turn, "--min-visible", "0.90", "--out", str(destination.relative_to(ROOT))]
        print(" ".join(cmd), flush=True)
        result = sp.run(cmd, cwd=ROOT, capture_output=True, text=True)
        if result.returncode not in (0, 3):
            raise SystemExit(result.stderr or result.stdout)
        report = json.loads(result.stdout)
        assert report["size"] == [320, 320] and report["spp"] == 1
        row, = report["frames"]
        assert row["state"] in ("partial", "visible", "hidden") and row["isolated_pixels"] > 0
        assert (result.returncode == 0) == (row["visible_fraction"] >= 0.9)
        assert all(b["min_pixels"] == b["max_pixels"] for b in row["blockers"])
        images = {}
        for mode, file in row["images"].items():
            images[mode] = f"{mode}-{degrees}.png"
            shutil.copyfile(destination / file, output / images[mode])
        samples.append({"degrees": degrees, "turn": turn, "images": images,
                        "visible": int(row["visible_pixels"]), "isolated": int(row["isolated_pixels"]),
                        "blockers": [{"path": b["label"], "pixels": int(b["min_pixels"])} for b in row["blockers"]]})
    (output / "samples.json").write_text(json.dumps(samples, indent=2) + "\n", encoding="utf-8")
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="compare against the committed renders")
    args = parser.parse_args()
    (ROOT / "build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "build", prefix="site-agents-") as directory:
        output = render(Path(directory))
        if args.check:
            for file in output.iterdir():
                if file.read_bytes() != (OUT / file.name).read_bytes():
                    raise SystemExit(f"{file.name} differs from the committed render")
        else:
            shutil.copytree(output, OUT, dirs_exist_ok=True)
    print(f"{len(TURNS)} Wayfinder angles checked" if args.check else f"Wrote {len(TURNS)} poses to {OUT}")


if __name__ == "__main__":
    main()
