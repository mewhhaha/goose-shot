"""Carve a textured model from drawings of one subject seen from several sides."""
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from review_image import PNG, Parser, command, require

ROOT = Path(__file__).resolve().parent.parent
VIEWS = "0,45,90,135,180,225,270,315"
FACING = {0: "faces the viewer", 45: "turned halfway towards the left edge of the picture",
          90: "side view, faces the left edge", 135: "turned halfway away, towards the left edge",
          180: "seen from behind", 225: "turned halfway away, towards the right edge",
          270: "side view, faces the right edge", 315: "turned halfway towards the right edge"}


def prompt(subject, yaws, columns):
    """Ask any image maker for a sheet this tool can read."""
    rows = math.ceil(len(yaws) / columns)
    names = [f"{i + 1}. {FACING.get(yaw % 360, f'turned {yaw:g} degrees clockwise seen from above')}"
             for i, yaw in enumerate(yaws)]
    return "\n".join([
        f"A character turnaround sheet of {subject}. {len(yaws)} full-body drawings of the same subject in the same "
        f"frozen pose, in a grid of {columns} columns and {rows} rows, read left to right and top to bottom:",
        *names,
        "Level camera at the middle of the body, orthographic, no perspective. Every drawing has the same height, "
        "with the feet on the same line in its row and empty space on all sides. No two drawings touch.",
        "Stand square and symmetric, like a reference for a 3D modeller. Left and right limbs are exactly side by side, "
        "so the near ones hide the far ones in a side view, and an animal's forelegs hide its hind legs from the front. "
        "The head looks straight ahead along the body and a tail stays in its middle plane. Keep arms, legs and tail "
        "apart from the body.",
        *(["Halfway means exactly 45 degrees. All of those drawings are equally wide, and clearly wider than the front."]
          if any(yaw % 90 == 45 for yaw in yaws) else []),
        f"Plain flat pure {'magenta' if 'green' in subject.casefold() else 'green'} background in one color that appears nowhere on the subject. No floor, shadow, frame, "
        "text or labels. Even, soft light with no cast shadows or highlights.",
    ])


def numbers(text):
    values = [float(x) for x in text.split(",")]
    require(2 <= len(values) <= 16 and all(map(math.isfinite, values)), "views expects 2 to 16 angles in degrees")
    return values


def tool():
    """Build next to other outputs of this worker. Reuse an unchanged build."""
    worker = os.environ.get("SHOT_WORKER")
    folder = Path("build") / "workers" / worker if worker else Path("build")
    exe = (folder / "carve_tool").resolve()
    env = {**os.environ, "SHOT_WASM_CACHE": os.environ.get("SHOT_WASM_CACHE", str(folder / ".goosew"))}
    done = subprocess.run([ROOT / "scripts" / "build", ROOT / "scripts" / "carve.goose", exe],
                          capture_output=True, text=True, env=env)
    require(done.returncode == 0, f"unable to build the carver: {done.stderr.strip()[-2000:]}")
    return exe


def carve():
    p = Parser(prog="goose-shot carve", description=__doc__)
    p.add_argument("drawings", nargs="*", type=Path, help="one sheet, or one PNG or JPEG per view")
    p.add_argument("--out", type=Path, help="new .glb file")
    p.add_argument("--proof", type=Path, help="new PNG with the drawings above the model")
    maps = p.add_mutually_exclusive_group()
    maps.add_argument("--normals", type=Path, help="matching camera-space normal sheet (linear RGB PNG)")
    maps.add_argument("--depth", type=Path, help="matching depth sheet (greyscale PNG, lighter is nearer)")
    p.add_argument("--views", default=VIEWS, help=f"camera angles in reading order (default {VIEWS})")
    p.add_argument("--columns", type=int, help="drawings per row of a sheet (default: half of them)")
    p.add_argument("--height", type=float, default=1, help="metres from the ground to the highest point (default 1)")
    p.add_argument("--triangles", type=int, default=16000)
    p.add_argument("--texture", type=int, default=1024, help="atlas size in pixels")
    p.add_argument("--detail", type=int, default=160, help="cells along the longest side, 32 to 320")
    p.add_argument("--roundness", type=float, default=0.6, help="1 for bodies, 0 for boxes and buildings")
    p.add_argument("--tolerance", type=float, default=40, help="largest RGB byte difference read as backdrop")
    p.add_argument("--no-align", action="store_true", help="trust the position, size and angle of every drawing")
    p.add_argument("--max-mismatch", type=float, default=0.2, help="fail above this outline error in any view")
    p.add_argument("--force", action="store_true", help="replace existing outputs")
    p.add_argument("--prompt", metavar="SUBJECT", help="print a request for an image maker and stop")
    args = p.parse_args()
    yaws = numbers(args.views)
    columns = args.columns or (len(yaws) + 1) // 2
    require(1 <= columns <= len(yaws), "columns must be between 1 and the number of views")
    if args.prompt is not None:
        require(args.prompt.strip() and len(args.prompt) <= 500, "describe the subject in up to 500 characters")
        return {"status": "pass", "prompt": prompt(args.prompt.strip(), yaws, columns)}
    require(args.drawings, "give one sheet or one drawing per view, or --prompt SUBJECT")
    require(len(args.drawings) in (1, len(yaws)), f"expected 1 sheet or {len(yaws)} drawings, one per view")
    require(args.out and args.out.suffix == ".glb", "choose a .glb output with --out")
    require(0.001 <= args.height <= 1000, "height must be between 0.001 and 1000 metres")
    require(200 <= args.triangles <= 200000, "triangles must be between 200 and 200000")
    require(128 <= args.texture <= 4096, "texture must be between 128 and 4096")
    require(32 <= args.detail <= 320, "detail must be between 32 and 320")
    require(0 <= args.roundness <= 1, "roundness must be between 0 and 1")
    require(1 <= args.tolerance <= 200, "tolerance must be between 1 and 200")
    require(0 < args.max_mismatch <= 1, "max-mismatch must be above 0 and at most 1")
    outputs = [args.out] + ([args.proof] if args.proof else [])
    sheet = args.normals or args.depth
    require(not args.proof or args.proof.suffix == ".png", "the proof is a .png file")
    for path in outputs:
        require(not sheet or path.resolve() != sheet.resolve(), "use different files for relief and output")
        require(args.force or not path.exists(), f"output already exists: {path}. Add --force to replace it")
    require(not args.proof or args.proof != args.out, "choose two different outputs")
    exe = tool()
    for path in outputs:
        path.parent.mkdir(parents=True, exist_ok=True)
    # The carver only sees copies in its own directory.
    with tempfile.TemporaryDirectory(prefix=".carve-", dir=args.out.parent) as folder:
        folder = Path(folder)
        options = []
        for i, path in enumerate(args.drawings):
            require(path.is_file(), f"drawing not found: {path}")
            require(path.stat().st_size <= 256 << 20, f"drawing is larger than 256 MiB: {path}")
            with path.open("rb") as file:
                head = file.read(8)
            require(head == PNG or head[:3] == b"\xff\xd8\xff", f"expected a PNG or JPEG drawing: {path}")
            shutil.copyfile(path, folder / f"in{i}")
            options.append(f"image=in{i}")
        if sheet:
            options.append("relief=normals" if args.normals else "relief=depth")
            # The colour model remains usable without the companion sheet.
            try:
                if sheet.is_file() and sheet.stat().st_size <= 256 << 20:
                    shutil.copyfile(sheet, folder / "relief.png")
            except (FileNotFoundError, PermissionError):
                pass
        options += [f"files={len(args.drawings)}", "views=" + ",".join(f"{y:.6f}" for y in yaws),
                    f"columns={columns}", f"height={args.height:.9f}", f"triangles={args.triangles}",
                    f"texture={args.texture}", f"detail={args.detail}", f"roundness={args.roundness:.6f}",
                    f"tolerance={args.tolerance:.6f}", f"align={0 if args.no_align else 1}", "out=model.glb"]
        if args.proof:
            options.append("proof=proof.png")
        done = subprocess.run([exe, "--allow-files", ".", "--", *options], cwd=folder, capture_output=True, text=True)
        message = done.stderr.strip().removeprefix("goose-shot: ")
        require(done.returncode == 0, message[-2000:] or "the carver stopped without a message")
        report = json.loads(done.stdout)
        # Keep the model of a failed check. It shows which drawing is off.
        for name, path in zip(["model.glb", "proof.png"], outputs):
            (folder / name).replace(path)
    worst = max(report["views"], key=lambda view: view["mismatch"])
    ok = worst["mismatch"] <= args.max_mismatch
    result = {"status": "pass" if ok else "fail", "model": str(args.out), "height": args.height, **report}
    if args.proof:
        result["proof"] = str(args.proof)
    if not ok:
        result["message"] = (f"the drawing at {worst['yaw']:g} degrees disagrees with the others on "
                             f"{100 * worst['mismatch']:.0f}% of its area. Check its angle and pose, or draw it again")
    return result


if __name__ == "__main__":
    raise SystemExit(command("carve", carve))
