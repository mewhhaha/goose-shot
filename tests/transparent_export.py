"""Check alpha over time, RGB compositing, crop/worker parity and reuse."""
from pathlib import Path
import tempfile

from cli import run
from png_reader import read_png


def check(folder):
    assert read_png(Path("build/pixel.png")) == [bytes([80, 190, 20, 127])]

    def still(frame, *flags, film="transparent", channels=4):
        path = folder / "frame.png"
        run("--size", "137x85", "--at", f"f{frame}", "--curve", "linear",
            "--still", path, *flags, film=film)
        return read_png(path, channels)

    motion = ("--shutter", "270", "--temporal", "5")
    args = ("--transparent", "--spp", "7", *motion)
    rgb = still(0, "--spp", "1", channels=3)
    assert rgb[0][:3] == b"\x00\xff\xff"
    black = still(0, *args, "--jobs", "1")
    assert black == still(0, *args, "--jobs", "4")
    assert [row[4*27:4*108] for row in black[12:59]] == still(0, *args, "--crop", "27,12,81,47")
    assert set(b"".join(still(2, *args))) == {0}
    for sampling, count in [(("--spp", "1"), 1), (("--spp", "7"), 7),
                            (("--spp", "1", *motion), 5), (("--spp", "7", *motion), 35)]:
        raw = b"".join(still(0, "--transparent", *sampling))
        levels = set(raw[3::4])
        assert levels <= {round(255*i/count) for i in range(count+1)}
        assert {0, 255} <= levels and (len(levels) > 2) == (count > 1)
        if count == 35:
            assert len(levels) > 8

    # Composite the same silhouettes onto white, red and blue. The
    # expected result comes from the source material and coverage alone.
    orange = still(1, *args, "--denoise", "1", "--denoise-range", "1", "--denoise-passes", "3")
    for frame, ink in [(black, (0, 0, 0)), (orange, (255, 51, 0))]:
        for y, row in enumerate(frame):
            assert row[3::4] == black[y][3::4]
            for i in range(0, len(row), 4):
                alpha = row[i+3]
                if not alpha:
                    assert row[i:i+3] == bytes(3)
                    continue
                for bg in [(255, 255, 255), (255, 0, 0), (0, 0, 255)]:
                    result = [p*alpha + b*(255-alpha) for p, b in zip(row[i:i+3], bg)]
                    expected = [p*alpha + b*(255-alpha) for p, b in zip(ink, bg)]
                    assert result == expected

    # This card stays at depth 3. Partial temporal coverage must affect
    # only alpha, even when the spatial sample count is greater than one.
    depth = still(1, *args, "--pass", "depth", "--depth-range", "20")
    assert {a for row in depth for a in row[3::4]} == set(range(0, 256, 51))
    for row in depth:
        for i in range(0, len(row), 4):
            assert row[i:i+3] == (bytes([217]*3) if row[i+3] else bytes(3))

    # The dense lens path can assign a separate color and coverage plate
    # to each worker. The preview path reuses lighting but retains edges.
    for opts in [("--spp", "4", "--aperture", "0.12", "--bounces", "2"), ("--preview",)]:
        lens = ("--transparent", *opts)
        scene = still(0, *lens, "--jobs", "1", film="orbit")
        assert scene == still(0, *lens, "--jobs", "4", film="orbit")
        assert [row[4*24:4*85] for row in scene[7:66]] == still(
            0, *lens, "--crop", "24,7,61,59", film="orbit")

    seq = folder / "sequence"
    seq.mkdir()
    flags = ("--size", "137x85", "--curve", "linear", "--stills", seq, "--resume")
    run(*flags, *args, film="transparent")
    assert read_png(seq / "f000000.png") == black
    assert set(b"".join(read_png(seq / "f000002.png"))) == {0}
    assert "reused" in run(*flags, *args, "--jobs", "1", film="transparent")
    run(*flags, *args[1:], film="transparent", ok=False)
    assert read_png(seq / "f000000.png") == black
    plain = folder / "rgb"
    plain.mkdir()
    run("--stills", plain, "--resume", "--at", "f0", film="transparent")
    run("--stills", plain, "--resume", "--at", "f0", "--transparent", film="transparent", ok=False)
    read_png(plain / "f000000.png", 3)
    for flags in [("--still", folder / "frame.ppm"), ("--pipe",), ("--format", "exr", "--stills", folder)]:
        run("--transparent", *flags, film="transparent", ok=False)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="build") as tmp:
        check(Path(tmp))
    print("transparent PNG and compositing checks passed")
