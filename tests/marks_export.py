"""Check actual shutter renders against a sheared, moving contact footprint."""
import math
from pathlib import Path
import struct
import tempfile

from cli import run


def expected(x, y, t, dry, fade):
    # The print center moves right with the vertices and up with the
    # instance. Its up vector follows the sheared +Y edge of the mesh.
    dx, dy = x-t/4, y-t/4
    shear = t/8
    half = math.hypot(shear, 1)/4
    if max(abs(dx-dy*shear), abs(dy+dx*shear)) > half or t < 0.125:
        return dry
    elapsed = min(1, max(0, (t-0.125-0.25)/fade))
    return 0.1 + (dry-0.1)*elapsed**2*(3-2*elapsed)


def check(tmp, mode, dry, fade):
    directory = tmp / mode
    flags = ("--size", "41x41", "--spp", "1", "--pass", mode, "--shutter", "360", "--temporal", "4")
    run(*flags, "--range", "0:7", "--stills", directory, "--format", "pfm", film="marks")
    for frame in range(8):
        name = f"f{frame:06}.pfm"
        direct = tmp / "direct.pfm"
        run(*flags, "--at", f"f{frame}", "--still", direct, film="marks")
        data = (directory / name).read_bytes()
        assert data == direct.read_bytes()
        kind, dims, endian, pixels = data.split(b"\n", 3)
        assert kind == b"PF" and dims == b"41 41" and float(endian) == -1
        # PFM stores the bottom scanline first. This window stays inside
        # the plate for all 32 poses, including the final unmarked frames.
        times = [(frame + (i+0.5)/4)/4 for i in range(4)]
        for y in range(-8, 9):
            for x in range(-8, 9):
                target = sum(expected(x*2/41, y*2/41, t, dry, fade) for t in times)/4
                rgb = struct.unpack_from("<3f", pixels, ((20+y)*41+20+x)*12)
                assert all(abs(n-target) < 1e-6 for n in rgb), (mode, frame, x, y, rgb, target)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="build") as root:
        check(Path(root), "albedo", 0.7, 1.0)
        check(Path(root), "roughness", 0.9, 0.5)
    print("contact shutter integration and direct seeks passed")
