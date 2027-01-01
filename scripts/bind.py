"""Give a standing model a skeleton and make it walk."""
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from review_image import Parser, command, require

ROOT = Path(__file__).resolve().parent.parent
CLIPS = ["walk", "trot", "run", "gallop", "leap"]


def tool():
    """Build next to other outputs of this worker. Reuse an unchanged build."""
    worker = os.environ.get("SHOT_WORKER")
    folder = Path("build") / "workers" / worker if worker else Path("build")
    exe = (folder / "bind_tool").resolve()
    env = {**os.environ, "SHOT_WASM_CACHE": os.environ.get("SHOT_WASM_CACHE", str(folder / ".goosew"))}
    done = subprocess.run([ROOT / "scripts" / "build", ROOT / "scripts" / "bind.goose", exe],
                          capture_output=True, text=True, env=env)
    require(done.returncode == 0, f"unable to build the binder: {done.stderr.strip()[-2000:]}")
    return exe


def bind():
    p = Parser(prog="goose-shot bind", description=__doc__)
    p.add_argument("model", type=Path, help="a .glb standing on its feet, +Y up and facing +Z")
    p.add_argument("--out", type=Path, required=True, help="new .glb file")
    p.add_argument("--like", choices=["auto", "dog", "cat", "horse"], default="auto",
                   help="whose joints and gaits an animal gets (default: measured, dog or cat)")
    p.add_argument("--turn", type=float, default=0, help="degrees to turn the model so it faces +Z")
    p.add_argument("--clips", help="any of walk,trot,run,leap (default: all the model can do)")
    p.add_argument("--shelf", type=float, default=0, help="metres a cat leaps up (default: 2.6 times its shoulder height)")
    p.add_argument("--stride", type=Path, metavar="STRIDE.json", help="add a clip with the steps footage traced from a film")
    p.add_argument("--in-place", action="store_true", help="keep the hips over one spot, for games that move the actor")
    p.add_argument("--proof", type=Path, help="new PNG with six moments of the first clip")
    p.add_argument("--detail", type=int, default=150, help="cells over the height, 64 to 320")
    p.add_argument("--force", action="store_true", help="replace existing outputs")
    args = p.parse_args()
    require(args.model.is_file(), f"model not found: {args.model}")
    require(args.model.suffix == ".glb", "expected a .glb model")
    require(args.model.stat().st_size <= 256 << 20, "the model is larger than 256 MiB")
    require(args.out.suffix == ".glb", "choose a .glb output with --out")
    require(not args.proof or args.proof.suffix == ".png", "the proof is a .png file")
    require(-360 <= args.turn <= 360, "turn must be between -360 and 360 degrees")
    require(64 <= args.detail <= 320, "detail must be between 64 and 320")
    clips = args.clips.split(",") if args.clips else ["auto"]
    require(args.clips is None or set(clips) <= set(CLIPS) and len(set(clips)) == len(clips),
            "clips expects any of walk,trot,run,leap, each once")
    require(0 <= args.shelf <= 10, "the shelf is at most 10 metres high")
    title = ""
    if args.stride:
        require(args.stride.is_file() and args.stride.stat().st_size < 1 << 20, f"no stride file at {args.stride}")
        title = json.loads(args.stride.read_text()).get("name", "Moving")
        require(isinstance(title, str) and re.fullmatch(r"[A-Za-z][A-Za-z0-9 _-]{0,31}", title), "the stride's name has up to 32 letters or digits")
        while title in ("Walk", "Trot", "Run", "Gallop", "Leap"):
            title = f"Filmed {title}"
    outputs = [args.out] + ([args.proof] if args.proof else [])
    for path in outputs:
        require(path.resolve() != args.model.resolve(), "choose an output other than the model")
        require(args.force or not path.exists(), f"output already exists: {path}. Add --force to replace it")
    exe = tool()
    for path in outputs:
        path.parent.mkdir(parents=True, exist_ok=True)
    # The binder only sees a copy in its own directory.
    with tempfile.TemporaryDirectory(prefix=".bind-", dir=args.out.parent) as folder:
        folder = Path(folder)
        (folder / "in.glb").write_bytes(args.model.read_bytes())
        options = ["in=in.glb", "out=out.glb", f"like={args.like}", f"turn={args.turn:.6f}",
                   f"detail={args.detail}", f"shelf={args.shelf:.6f}", f"clips={','.join(clips)}", f"place={int(args.in_place)}"]
        if args.stride:
            (folder / "stride.json").write_bytes(args.stride.read_bytes())
            options += ["stride=stride.json", f"name={title}"]
        if args.proof:
            options.append("proof=proof.png")
        done = subprocess.run([exe, "--allow-files", ".", "--allow-fork", "--", *options],
                              cwd=folder, capture_output=True, text=True)
        message = done.stderr.strip().removeprefix("goose-shot: ")
        require(done.returncode == 0, message[-2000:] or "the binder stopped without a message")
        report = json.loads(done.stdout)
        for name, path in zip(["out.glb", "proof.png"], outputs):
            (folder / name).replace(path)
    # Half a centimetre is a slide for a cat and nothing for a horse.
    slack = [f"--max-slide {.004*report['height']:.4f}"] if report["height"] > 1.25 else []
    for index, clip in enumerate(report["clips"]):
        flags = [f"--planted {foot}:{a}-{b}" for foot, runs in clip.pop("planted").items() for a, b in runs]
        # Feet slide under a body that stays in place, as they should.
        clip["check"] = " ".join(["./goose-shot motion", str(args.out), f"--clip {index}", *(["--loop"] if clip["loop"] else []),
                                  *([] if args.in_place and clip["loop"] else flags+slack)])
    result = {"status": "pass", "model": str(args.out), "in_place": args.in_place, **report}
    if args.proof:
        result["proof"] = str(args.proof)
    return result


if __name__ == "__main__":
    raise SystemExit(command("bind", bind))
