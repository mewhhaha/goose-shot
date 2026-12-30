"""Compare the CLI pick, raw debug pass and actual PNGs in exported GLBs."""
import json
from pathlib import Path
import struct
import subprocess
import zlib

from export_animation import unpack
from png_reader import decode_png

directory = Path("build/roughness")
directory.mkdir(parents=True, exist_ok=True)
original = Path("build/rough-original.glb")
scalar = directory / "scalar.ppm"
scalar.write_bytes(b"P6\n3 1\n255\n" + bytes([0, 7, 255, 128, 12, 127, 255, 45, 0]))


def run(path, *args, error=""):
    result = subprocess.run(["build/tests/examples/game/kite", "--allow-files", ".", "--allow-fork", "--",
                             "--at", "f0", "--spp", "1", "--input", path, "--size", "3x1", "--ortho", "1",
                             *args], capture_output=True, text=True)
    if error:
        assert result.returncode and error in result.stderr+result.stdout, result
    else:
        assert result.returncode == 0, result
    return result.stdout


def pick(path, x, *options):
    return json.loads(run(path, "--pick", f"{x},0", "--json", *options))


def packed_rows(path):
    doc, data = unpack(path)
    pbr = doc["materials"][0]["pbrMetallicRoughness"]
    assert (pbr["roughnessFactor"], pbr["metallicFactor"]) == (0.8, 0.95)
    image = doc["textures"][pbr["metallicRoughnessTexture"]["index"]]["source"]
    view = doc["bufferViews"][doc["images"][image]["bufferView"]]
    i = view["byteOffset"]
    return decode_png(data[i:i+view["byteLength"]], 3)


def check_png(path, green):
    row, = packed_rows(path)
    assert row[0::3] == bytes([75, 15, 190]) and row[2::3] == bytes([225, 200, 173])
    assert row[1::3] == bytes(green)


for slot, green in [("roughness", [0, 128, 255]), ("smoothness", [255, 127, 0]),
                    ("roughness-g", [7, 12, 45]), ("smoothness-b", [0, 128, 255]),
                    ("roughness-a", [255, 255, 255])]:
    bind = ["--map", f"0.{slot}={scalar}"]
    target = directory / f"{slot}.glb"
    pfm = directory / "values.pfm"
    run(original, *bind, "--export", target, "--pass", "roughness", "--still", pfm)
    check_png(target, green)
    magic, size, scale, raw = pfm.read_bytes().split(b"\n", 3)
    assert (magic, size, float(scale)) == (b"PF", b"3 1", -1)
    values = struct.unpack("<9f", raw)
    for x, channel in enumerate(green):
        initial, direct, reloaded = pick(original, x), pick(original, x, *bind), pick(target, x)
        for sample in [direct, reloaded]:
            assert abs(sample["roughness"]-channel*0.8/255) < 1e-6
            assert all(abs(n-sample["roughness"]) < 1e-6 for n in values[3*x:3*x+3])
            for key in ["occlusion", "metallic", "clearcoat", "coat_roughness"]:
                assert abs(sample[key]-initial[key]) < 1e-6, (key, sample)

# File overrides can be in either order. The green channel is always
# supplied by the standalone file, the blue channel by the packed input.
one = directory / "constant.ppm"
one.write_bytes(b"P6\n1 1\n255\n" + bytes([0, 77, 139]))
mr = ["--map", f"0.metallic-roughness={one}"]
g = ["--map", f"0.roughness-g={scalar}"]
for options in [mr+g, g+mr]:
    pixel = pick(original, 1, *options)
    assert abs(pixel["roughness"]-0.8*12/255) < 1e-6
    assert abs(pixel["metallic"]-0.95*139/255) < 1e-6
run(original, *g, *g, "--lint", error="choose one roughness")
run(original, "--map", f"0.roughness-x={one}", "--lint", error="expected roughness channel")
two = directory / "wrong.ppm"
two.write_bytes(b"P6\n2 1\n255\n" + bytes(6))
before = target.read_bytes()
run(original, "--map", f"0.roughness={two}", "--export", target, error="dimensions must match")
assert target.read_bytes() == before
check_png(Path("build/rough-api.glb"), [255, 127, 0])


def chunk(name, body):
    return struct.pack(">I", len(body)) + name + body + struct.pack(">I", zlib.crc32(name + body))


# Cross the 3x1 metal map with an independently encoded 1x2 RGBA map.
# Source RGB deliberately disagrees with alpha on both rows.
alpha = directory / "vertical.png"
header = struct.pack(">IIBBBBB", 1, 2, 8, 6, 0, 0, 0)
data = bytes([0, 0, 22, 38, 42, 0, 12, 21, 33, 176])
alpha.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) +
                  chunk(b"IDAT", zlib.compress(data)) + chunk(b"IEND", b""))
cross = directory / "cross.glb"
run(original, "--map", f"0.smoothness-a={alpha}", "--export", cross)
rows = packed_rows(cross)
assert len(rows) == 2
for row, channel in zip(rows, [213, 79]):
    assert row == bytes([75, channel, 225, 15, channel, 200, 190, channel, 173])
for x in range(3):
    pixel = pick(cross, x)
    assert abs(pixel["roughness"] - 0.8 * (213 + 79) / (2 * 255)) < 1e-6
    assert abs(pixel["metallic"] - pick(original, x)["metallic"]) < 1e-6
print("scalar, smoothness and ORM picks, PFM pass, GLB bytes, ordering and rollback passed")
