"""Check static camera gates, pose sampling, lighting choices and error paths."""
import json
import math
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from cli import run
from export_animation import unpack

ROOT = Path("build/tests")
CRANE = ROOT/"crane.glb"
EXT = "KHR_lights_punctual"


def fail(*args, expected, film="orbit"):
    result = subprocess.run([f"build/tests/{film}", "--allow-files", ".", "--", *args],
                            capture_output=True, text=True)
    assert result.returncode == 2 and expected in result.stderr, (args, result.stderr)


def check(tmp):
    flags = ["--input", CRANE, "--at", "f12", "--clip", "0", "--size", "97x65"]

    def pick(*extra):
        return json.loads(run(*flags, *extra, "--pick", "48,32", "--json", "--lights"))

    original = pick()
    selected = pick("--input-camera", "0")
    assert original != selected
    assert selected["hit"] and abs(selected["depth"]-4.5) < 1e-5
    assert [l["kind"] for l in selected["lights"]] == ["point"]
    ortho = pick("--input-camera", "1")
    assert abs(ortho["depth"]-6.5) < 1e-5
    assert abs(ortho["units_per_pixel"]-6/97) < 1e-6
    imported = pick("--input-camera", "0", "--input-lights")
    assert sorted(l["kind"] for l in imported["lights"]) == ["point", "spot", "sun"]
    assert all(l["luma"] > 0 for l in imported["lights"])
    fail(*flags, "--input-camera", "2", "--lint", expected="missing input camera")
    fail("--input-lights", "--lint", expected="need --input")
    fail("--export-camera", "--lint", expected="GLB or glTF")
    fail(*flags, "--input-camera", "0", "--export-camera", "--export", tmp/"copy.glb",
         expected="already preserved")
    # The default stays with the film camera and direct lights. A glTF
    # export nevertheless retains the source asset's optical nodes.
    rounded = tmp/"round.gltf"
    run(*flags, "--export", rounded)
    doc, _ = unpack(rounded)
    source, _ = unpack(CRANE)
    for key in ("cameras", "extensions", "extensionsRequired"):
        assert doc[key] == source[key]
    assert set(doc["extensions"]) == {EXT, "KHR_materials_variants"}
    assert EXT in doc["extensionsUsed"] and EXT in doc["extensionsRequired"]
    assert doc["cameras"][1]["orthographic"] == {"xmag": 3, "ymag": 1.5, "znear": 0, "zfar": 22}
    labels = {n["name"]: n for n in doc["nodes"]}
    assert labels["View"]["camera"] == 0 and labels["Plan"]["camera"] == 1
    assert labels["Follow"]["extensions"][EXT]["light"] == 0
    assert labels["Carrier"]["translation"] == [0, 0, 0]
    assert {doc["nodes"][i]["name"] for i in labels["Carrier"]["children"]} == {"View", "Follow"}
    plain = tmp/"plain.glb"
    run("--at", "f0", "--export", plain)
    untouched, _ = unpack(plain)
    assert "cameras" not in untouched and EXT not in untouched.get("extensions", {})
    run("--at", "f0", "--size", "480x320", "--export-camera", "--export-lights", "--export", plain)
    authored, _ = unpack(plain)
    lens = authored["cameras"][0]["perspective"]
    assert lens["aspectRatio"] == 1.5 and "zfar" not in lens
    assert abs(lens["yfov"]-math.radians(33)) < 1e-6
    point, = authored["extensions"][EXT]["lights"]
    assert point["type"] == "point" and point["intensity"] == 105*683
    assert math.dist(point["color"], (1, 100/105, 95/105)) < 1e-6
    assert len(run("--input", plain, "--input-camera", "0", "--input-lights", "--scout", "--at", "f0")) > 0
    fail("--at", "f0", "--export-lights", "--export", tmp/"area.glb", film="estuary", expected="area light")
    assert not (tmp/"area.glb").exists()

    bad = tmp/"invalid.gltf"

    def malformed(key, value, expected):
        original = json.loads(rounded.read_bytes())
        target = original
        for item in key[:-1]:
            target = target[item]
        target[key[-1]] = value
        bad.write_text(json.dumps(original))
        fail("--input", bad, "--lint", "--at", "f0", expected=expected)

    malformed(["extensionsRequired"], [EXT, "KHR_magic_test"], "unsupported required glTF extension KHR_magic_test")
    malformed(["cameras", 0, "perspective", "aspectRatio"], 0, "camera aspect")
    malformed(["cameras", 0, "perspective", "zfar"], 0.01, "camera parameters")
    malformed(["cameras", 1, "orthographic", "xmag"], -1, "orthographic")
    malformed(["extensions", EXT, "lights", 0, "spot", "innerConeAngle"], 1.3, "punctual parameters")
    malformed(["extensions", EXT, "lights", 1, "range"], 0, "punctual parameters")
    malformed(["extensions", EXT, "lights", 2, "type"], "area", "punctual type")
    malformed(["nodes", 0, "camera"], 1000, "camera index out of bounds")
    malformed(["nodes", 0, "extensions"], {EXT: {"light": 1000}}, "light index out of bounds")
    # A finite far clip must affect both pixel inspection and rendering.
    for lens in doc["cameras"]:
        lens[lens["type"]]["zfar"] = 1
    bad.write_text(json.dumps(doc))
    for camera in ("0", "1"):
        args = ["--input", bad, "--input-camera", camera, "--at", "f0", "--size", "81x81"]
        assert not json.loads(run(*args, "--pick", "40,40", "--json"))["hit"]
        assert json.loads(run(*args, "--scout", "--json"))["behind"]
        assert "offscreen" in run(*args, "--qa", "--qa-all")
    print("Both camera projections, film and input lights, preserved bindings and rejected malformed optics")


if __name__ == "__main__":
    with TemporaryDirectory(dir=ROOT) as folder:
        check(Path(folder))
