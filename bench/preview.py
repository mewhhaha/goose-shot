#!/usr/bin/env python3
"""Compare persistent CPU and OpenGL preview sessions, including file delivery."""

import argparse
import filecmp
import json
import os
from pathlib import Path
import statistics
import subprocess as sp
import sys
import tempfile
from time import perf_counter_ns

from compare import host, identify

BRIDGE = Path("engine/host.py")
BIN = Path("build/preview-bench")
SCENES = {"orbit": Path("examples/orbit.goose"), "tile": Path("tests/gpu_preview.goose")}
LIMITS = {"color_mae": 0.0005, "relative_mae": 0.0005,
          "color_outliers": 0.001, "depth_outliers": 0.001, "mask_outliers": 0.0005}


def distribution(values):
    times = sorted(values)

    def percentile(q):
        f = q * (len(times) - 1)
        i = int(f)
        return times[i] + (f - i) * (times[min(i+1, len(times)-1)] - times[i])

    return {"min": times[0], "p10": percentile(.1), "median": statistics.median(times),
            "p90": percentile(.9), "max": times[-1]}


def session(film, device, folder, size, mode, first, last, jobs):
    # Same film, camera, sample count, point-light settings and float PFM
    # delivery on both paths. Each invocation gets its own fresh context.
    command = [sys.executable, BRIDGE, BIN / film, "--backend", "opengl", "--device", device, "--preview-json",
               "--size", size, "--spp", "1", "--bounces", "1", "--exact", "--jobs", str(jobs),
               "--seed", "191", "--pass", mode, "--range", f"{first}:{last}",
               "--stills", folder, "--format", "pfm"]
    env = dict(os.environ, LP_NUM_THREADS=str(jobs), MESA_SHADER_CACHE_DISABLE="true")
    frames = []
    launch = perf_counter_ns()
    with sp.Popen(command, stdout=sp.PIPE, env=env) as process:
        for line in process.stdout:
            record = json.loads(line)
            if record["event"] == "setup":
                setup = record
            else:
                if not frames:
                    first_ms = (perf_counter_ns() - launch) / 1e6
                frames.append(record)
        if process.wait():
            raise SystemExit(f"{film} {device} preview process failed")
    if [r["frame"] for r in frames] != list(range(first, last+1)):
        raise SystemExit("missing, reordered or duplicate frames")
    return dict(setup=setup, first_delivery_ms=first_ms, frames=frames)


def aggregate(sessions):
    frames = [row for trial in sessions for row in trial["frames"]]
    warm = [row for trial in sessions for row in trial["frames"][1:]]
    keys = ("render_ms", "save_ms", "total_ms", "upload_ms", "draw_ms", "readback_ms", "packet_ms", "reply_ms")
    summary = {k: distribution([row[k] for row in warm]) for k in keys if all(k in row for row in warm)}
    return dict(backend=frames[0]["backend"], sessions=sessions,
                first_delivery_ms=distribution([s["first_delivery_ms"] for s in sessions]),
                setup_ms=distribution([s["setup"]["setup_ms"] for s in sessions]),
                warm=summary, peak_device_bytes=max(row.get("peak_device_bytes", 0) for row in frames),
                host_peak_rss_bytes=max(row["host_peak_rss_bytes"] for row in frames))


def verify(result, device, fallback=()):
    for frame in result["frames"]:
        cpu = device == "cpu" or frame["frame"] in fallback
        if cpu != (frame["backend"] == "cpu"):
            raise SystemExit(f"unexpected backend for frame {frame['frame']}: {frame}")
        if not cpu:
            expected = "opengl-software" if result["setup"]["software"] else "opengl-hardware"
            if frame["backend"] != expected or device == "software" and not result["setup"]["software"]:
                raise SystemExit("incorrect device identification")
            for key in ("upload_bytes", "readback_bytes", "device_bytes", "upload_ms", "readback_ms", "draw_ms"):
                if not frame[key] > 0:
                    raise SystemExit(f"missing measurement for {key}")


def plate(folder, i):
    return folder / f"f{i:06d}.pfm"


def compare_frames(folders, index, image):
    cmd = [BIN / "diff", "--allow-files", ".", "--", *(plate(d, index) for d in folders)]
    if image:
        cmd.append(image)
    record = json.loads(sp.check_output(cmd))
    for key, threshold in LIMITS.items():
        value = record[key]
        if key.endswith("_outliers"):
            value /= record["pixels"]
        if not 0 <= value <= threshold:
            raise SystemExit(f"frame {index} exceeds {key} tolerance {threshold}, got {value}")
    return dict(frame=index, **record)


def verify_edits(color, depth):
    def equal(folder, i, j):
        return filecmp.cmp(plate(folder, i), plate(folder, j), shallow=False)

    if equal(depth, 0, 3) or equal(color, 0, 3):
        raise SystemExit("camera motion did not update color and depth")
    for frame in (4, 5):
        if not equal(depth, 3, frame) or equal(color, frame - 1, frame):
            raise SystemExit(f"unexpected stale color or changed depth after edit at f{frame}")


def compare(args, film, size, tmp, last):
    cpu, gl, cpu_z, gl_z = [tmp / key for key in ("cpu", "gl", "cpu-z", "gl-z")]
    devices = [("cpu", "cpu", cpu)]
    if args.device != "cpu":
        devices.append(("opengl", args.device, gl))
    trials = {key: [] for key, _, _ in devices}
    # Alternate which backend goes first, in fresh processes and contexts.
    for index in range(args.runs):
        for key, device, destination in devices:
            run = session(film, device, destination, size, "beauty", 0, last, args.jobs)
            verify(run, device)
            trials[key].append(run)
        devices.reverse()
    result = dict(film=film, resolution=size)
    for key, runs in trials.items():
        result[key] = aggregate(runs)
    if args.device == "cpu":
        return result
    # Depth is evaluated separately for correctness only. Report timings
    # from the beauty runs, which also resolve visibility via a depth buffer.
    verify(session(film, "cpu", cpu_z, size, "depth", 0, last, args.jobs), "cpu")
    verify(session(film, args.device, gl_z, size, "depth", 0, last, args.jobs), args.device)
    if film == "tile":
        verify_edits(cpu, cpu_z)
        verify_edits(gl, gl_z)
    pictures = (0, 3, 4, 5) if film == "tile" else (0,)
    result["comparisons"] = []
    for i in range(last + 1):
        output = args.output / f"{film}-{size}-f{i}.png" if i in pictures and size == "320x180" else None
        result["comparisons"].append(compare_frames([cpu, gl, cpu_z, gl_z], i, output))
    return result


def transitions(args, tmp):
    # A second light exceeds the GPU subset at frame 12. The next frame
    # returns to the original pose, then exercises orthographic projection
    # and a light between two surfaces on opposite hemispheres.
    folders = []
    for mode in ("beauty", "depth"):
        for device in ("cpu", args.device):
            path = tmp / f"{mode}-{device}"
            folders.append(path)
            check = session("tile", device, path, "320x180", mode, 11, 15, args.jobs)
            verify(check, device, fallback=(12,))
            if device != "cpu" and "point light" not in check["frames"][1]["reason"]:
                raise SystemExit("missing second-light fallback diagnostic")
    return [compare_frames(folders, i, None) for i in range(11, 16)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", default="auto", help="auto, software, EGL index or cpu for CPU alone")
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--runs", type=int, help="sessions per backend and case (default 3, quick 1)")
    parser.add_argument("--quick", action="store_true", help="first six poses at 320x180 plus transitions")
    parser.add_argument("--output", type=Path, default=Path("build/preview-results"))
    args = parser.parse_args()
    if args.runs is None:
        args.runs = 1 if args.quick else 3
    if args.runs < 1:
        parser.error("--runs must be positive")
    if not 1 <= args.jobs <= 64:
        parser.error("--jobs must be 1 through 64")
    BIN.mkdir(parents=True, exist_ok=True)
    args.output.mkdir(parents=True, exist_ok=True)
    report = dict(machine=host(), device=args.device, jobs=args.jobs, runs=args.runs, mesa_shader_cache=False,
                  spp=1, bounces=1, seed=191, exact=True, format="pfm", limits=LIMITS, sources=[], cases=[])
    for name, src in SCENES.items():
        sp.run(["scripts/build", src, BIN / name], check=True)
    if args.device != "cpu":
        sp.run(["scripts/build", "bench/preview_diff.goose", BIN / "diff"], check=True)
    for src in [*SCENES.values(), Path("src/gpu_preview.goose"), Path("bench/preview_diff.goose"),
                BRIDGE, Path("bench/preview.py"), *(BRIDGE.parent / name for name in ("device.py", "preview.frag", "preview.vert"))]:
        report["sources"].append(identify(src))
    for film in SCENES:
        for size in (["320x180"] if args.quick else ["320x180", "960x540"]):
            with tempfile.TemporaryDirectory(dir=BIN) as folder:
                result = compare(args, film, size, Path(folder), 5 if args.quick else 11)
            report["cases"].append(result)
            for backend in ("cpu", "opengl"):
                if backend in result:
                    session_data = result[backend]
                    warm = session_data["warm"]["total_ms"]["median"]
                    print(f"{film} {size} {session_data['backend']} "
                          f"first {session_data['first_delivery_ms']['median']:.3f} ms, warm {warm:.3f} ms", flush=True)
    if args.device != "cpu":
        with tempfile.TemporaryDirectory(dir=BIN) as folder:
            report["transitions"] = transitions(args, Path(folder))
    path = args.output / "report.json"
    path.write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    print(f"Verified and wrote {path}")


if __name__ == "__main__":
    main()
