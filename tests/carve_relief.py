"""Measure geometry against the standing cat and inspect the exported maps."""
import json
from pathlib import Path
import struct
import subprocess
import tempfile

from carve_cli import ROOT, run
from export_animation import unpack
from png_reader import decode_png


def inspect(path):
    doc, data = unpack(path)
    prim, = doc["meshes"][0]["primitives"]
    attrs = prim["attributes"]
    material, = doc["materials"]

    def buffer(index):
        view = doc["bufferViews"][index]
        start = view.get("byteOffset", 0)
        return data[start:start + view["byteLength"]]

    def image(slot):
        source = doc["textures"][slot["index"]]["source"]
        return buffer(doc["images"][source]["bufferView"])

    if "normalTexture" in material:
        slot = material["normalTexture"]
        assert slot.get("texCoord", 0) == 0 and slot.get("scale", 1) == 1
        tangent = doc["accessors"][attrs["TANGENT"]]
        assert tangent["type"] == "VEC4" and tangent["count"] == doc["accessors"][attrs["POSITION"]]["count"]
        rows = decode_png(image(slot), 3)
        assert len(rows) == 512 and all(len(row) == 3 * 512 for row in rows)
        # A neutral background and real variations in both tangent axes.
        assert rows[0][:3] == bytes([128, 128, 255])
        for channel in (0, 1):
            values = b"".join(row[channel::3] for row in rows)
            assert min(values) < 100 and max(values) > 156
    else:
        assert len(doc["images"]) == 1 and "TANGENT" not in attrs

    def attribute(key, fmt):
        acc = doc["accessors"][attrs[key]]
        view = doc["bufferViews"][acc["bufferView"]]
        start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        stride = view.get("byteStride", struct.calcsize(fmt))
        return [struct.unpack_from(fmt, data, start + i * stride) for i in range(acc["count"])]

    indices = buffer(doc["accessors"][prim["indices"]]["bufferView"])
    color = image(material["pbrMetallicRoughness"]["baseColorTexture"])
    return attribute("POSITION", "<3f"), attribute("TEXCOORD_0", "<2f"), indices, color


def check(folder):
    exe = folder / "truth"
    cat, rgb, normals, depth = [folder / p for p in ("cat.glb", "sheet.png", "n.png", "d.png")]
    subprocess.run(["scripts/build", "bench/carve.goose", exe], check=True)
    subprocess.run(["./goose-shot", "rig/footfall", "--set", "animal=1", "--set", "gait=-1",
                    "--set", "stage=0", "--at", "f0", "--export", cat], check=True)

    def truth(*args):
        return subprocess.check_output([exe, "--allow-files", ".", "--", *args])

    truth("draw", cat, rgb, "0", "0", normals, depth)
    base = folder / "plain.glb"

    def face(path):
        # Freeze horizontal registration so a different fit can't earn an improvement.
        return json.loads(truth("score", cat, path, "face", base))["face_true_to_carved"]["mean"]

    args = [rgb, "--texture", "512", "--triangles", "4000"]
    plain = run(*args, "--out", base)
    assert "relief" not in plain
    original = inspect(base)
    before = face(base)
    for name, sheet in (("normals", normals), ("depth", depth), ("bake", normals)):
        out = folder / (name + ".glb")
        kind = "depth" if name == "depth" else "normals"
        opts = ["--bake-only"] if name == "bake" else []
        report = run(*args, "--out", out, "--" + kind, sheet, *opts)
        assert report["relief"] == kind and report["triangles"] == plain["triangles"]
        result = inspect(out)
        assert result[1:] == original[1:]
        if name == "bake":
            assert report["displaced"] == 0 and result == original
        else:
            assert report["displaced"] > 0 and result[0] != original[0]
            # UV seams must stay welded and all moves must stay inside the cap.
            welded = {}
            for p, q in zip(original[0], result[0]):
                assert welded.setdefault(p, q) == q
                assert sum((x-y)**2 for x, y in zip(p, q)) <= 0.020001**2
            after = face(out)
            print(f"{kind} face mean, fraction of height, {before:.8f} -> {after:.8f}")
            assert after < before


if __name__ == "__main__":
    (ROOT / "build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build") as tmp:
        check(Path(tmp))
