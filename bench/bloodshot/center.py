"""One-sample RGB diagnostic. No timing results are printed or substituted."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from compare import compare_pixels, identify


def run():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--mesh", type=Path, default=Path("build/skyline.mesh"))
    p.add_argument("--renderer", type=Path, default=Path("build/render"))
    p.add_argument("--probe", type=Path, default=Path("build/bloodshot/center"))
    p.add_argument("--size", default="320x180")
    p.add_argument("--report", type=Path, help="verify the original image hashes against a benchmark JSON")
    a = p.parse_args()
    try:
        w, h = map(int, a.size.split("x"))
    except ValueError:
        p.error("expected --size WIDTHxHEIGHT")
    if not (1 <= w <= 32768 and 1 <= h <= 32768 and w*h <= 33554432):
        p.error("unsupported frame dimensions")
    env = {k: v for k, v in os.environ.items() if not k.startswith("BLOODSHOT_")}
    out = {"width": w, "height": h, "spp": 1, "mesh": identify(a.mesh), "renderer": identify(a.renderer)}
    with tempfile.TemporaryDirectory() as tmp:
        d = Path(tmp)
        shutil.copyfile(a.mesh, d/"input.mesh")
        subprocess.run([a.probe.resolve(), "input.mesh", "jitter.f32", "center.f32", str(w), str(h)],
                       env=env, cwd=d, check=True)
        for label, flags in (("normal", []), ("exact", ["--exact"])):
            subprocess.run([a.renderer.resolve(), "--allow-files", ".", "--", "rgb", "input.mesh",
                            "goose_shot.f32", str(w), str(h), "1", "1", "1", *flags],
                           env=env, cwd=d, check=True, stdout=subprocess.DEVNULL)
            data = out[label] = {}
            for variant in ["jitter", "center"]:
                shutil.copyfile(d/(variant+".f32"), d/"bloodshot.f32")
                metrics, reference, goose = compare_pixels(d, w*h, False)
                data[variant] = metrics
                out[variant+"_sha256"] = reference
                data["goose_sha256"] = goose
    if a.report:
        report = json.loads(a.report.read_text())
        runs = [r for r in report["runs"] if r["mode"] == "rgb" and r["spp"] == 1 and
                r["goose_shot"]["width"] == w and r["goose_shot"]["height"] == h]
        if (not runs or report["mesh"]["sha256"] != out["mesh"]["sha256"] or
            any(r["bloodshot"]["buffer_sha256"] != out["jitter_sha256"] or
                r["goose_shot"]["buffer_sha256"] != out["normal"]["goose_sha256"] for r in runs)):
            p.error("regular render output or mesh does not match the benchmark report")
        out["matched_report"] = str(a.report)
    print(json.dumps(out, indent=2, allow_nan=False))


if __name__ == "__main__":
    run()
