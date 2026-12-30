"""Cross-check orthographic picks and standalone game tile renders."""
import json
import math
from pathlib import Path
import struct
import tempfile

from cli import run


def render(folder, film, size, mode, *flags):
    out = folder / "ortho.pfm"
    run("--size", size, "--spp", "1", "--pass", mode, "--still", out, *flags, film=film)
    kind, dims, endian, pixels = out.read_bytes().split(b"\n", 3)
    assert kind == b"PF" and float(endian) == -1
    w, h = map(int, dims.split())
    assert len(pixels) == w*h*12
    raw = list(struct.iter_unpack("<fff", pixels))
    return [raw[(h-1-y)*w:(h-y)*w] for y in range(h)]


def cubes(folder):
    film = "orthographic"
    flags = ("--input", "build/ortho-cubes.glb", "--ortho", "3")
    size = ("--size", "160x96")
    depth = render(folder, film, size[1], "depth", *flags)
    for i, x, distance in ((0, 48, 3), (1, 112, 11)):
        output = run(*size, *flags, "--json", "--scout", "--pick", f"{x},48", film=film)
        a, b, hit = map(json.loads, output.splitlines())
        lo, hi = (a, b)[i]["bounds"]
        assert [hi[k]-lo[k] for k in (0, 1)] == [32, 32]
        assert hit["hit"] and hit["front"] and hit["object"] == i
        assert math.isclose(hit["depth"], distance, abs_tol=2e-6)
        assert math.isclose(hit["depth"], depth[48][x][0], abs_tol=1e-5)
        assert hit["units_per_pixel"] == 1/32 and hit["view_dir"] == [0, 0, 1]
    result = run(*size, *flags, "--fit", "--qa", "--qa-strict", film=film)
    assert json.loads(result.splitlines()[-1])["issues"] == 0
    run(*size, "--ortho", "-3", "--lint", film=film, ok=False)
    assert run(*size, "--input", "build/ortho-cubes.glb", "--scout", film=film) == run(
        *size, "--input", "build/ortho-cubes.glb", "--ortho", "0", "--scout", film=film)
    perspective = json.loads(run(*size, "--input", "build/ortho-cubes.glb",
                                 "--pick", "40,48", "--json", film=film))
    assert perspective["front"] and perspective["depth"] == 3 and perspective["distance"] > 3


def tiles(folder):
    film = "examples/game/isometric"
    for size in ("96x96", "192x120"):
        def frame(mode, i, *extra):
            return render(folder, film, size, mode, "--at", f"f{i}", *extra)

        depth, left, right = [frame("depth", i) for i in range(3)]
        colors, west, east = [frame("albedo", i) for i in range(3)]
        visible = [0, 0]
        for y, row in enumerate(depth):
            for x, (z, _, _) in enumerate(row):
                l, r = left[y][x][0], right[y][x][0]
                first = l and (not r or l <= r)
                assert z == (l if first else r)
                assert colors[y][x] == (west if first else east)[y][x]
                if z:
                    visible[int(not first)] += 1
        assert min(visible) > 500
        crop = frame("albedo", 0, "--crop", "35,30,51,43")
        assert crop == [row[35:86] for row in colors[30:73]]


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="build") as tmp:
        cubes(Path(tmp))
        tiles(Path(tmp))
    print("orthographic CLI and isometric tile tests passed")
