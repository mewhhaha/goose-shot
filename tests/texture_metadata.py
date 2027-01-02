"""Verify labels at each texture binding. Shared pixels can have several owners."""
from copy import deepcopy
import json
import subprocess

from export_animation import unpack
from texture_samplers import fixture, render, root, run, source


def label(item):
    return {key: item[key] for key in ("name", "extras") if key in item}


def binding(doc, info):
    texture = doc["textures"][info["index"]]
    return (label(texture), label(doc["images"][texture["source"]]),
            label(doc["samplers"][texture["sampler"]]))


def check(original, saved):
    assert len(original["materials"]) == len(saved["materials"])
    for src, dst in zip(original["materials"], saved["materials"]):
        for key in ("baseColorTexture", "metallicRoughnessTexture"):
            field = src["pbrMetallicRoughness"].get(key)
            if field is not None:
                got = binding(saved, dst["pbrMetallicRoughness"][key])
                want = binding(original, field)
                assert got == want, (key, got, want)


def verify():
    doc = fixture()
    doc["images"][0].update(name='Woven "sheet" ⛵', extras={"id": 9007199254740993, "weave": [2, 4]})
    for i, t in enumerate(doc["textures"]):
        t.update(name=["A", "B\n🧵", ""][i], extras=[False, None, "bound"][i])
    for i, sampler in enumerate(doc["samplers"]):
        sampler.update(name=f"Sample {i}", extras=[{"scale": 4}, [True], 0][i])
    source.write_text(json.dumps(doc))
    before = render("named")
    out = root / "named.glb"
    run("--export", out)
    after = render("named-copy", model=out)
    assert before.read_bytes() == after.read_bytes()
    saved, _ = unpack(out)
    check(doc, saved)
    assert len(saved["images"]) == 1
    assert len(saved["samplers"]) == len(saved["textures"]) == 3

    # Equal modes and shared pixels do not imply equal labels. Reuse
    # alias 0 in a different transfer curve and alias 1 on a second slot.
    doc["samplers"] = [{**doc["samplers"][0], "name": name} for name in ("left", "right")]
    doc["textures"][2]["sampler"] = 0
    for material, alias in zip(doc["materials"], [0, 1, 1]):
        material["pbrMetallicRoughness"]["metallicRoughnessTexture"] = {"index": alias}
    source.write_text(json.dumps(doc))
    previous = source
    for ext in ("glb", "gltf", "glb"):
        output = root / ("named-again." + ext)
        run("--export", output, model=previous)
        saved, _ = unpack(output)
        check(doc, saved)
        assert len(saved["images"]) == len(saved["samplers"]) == 2
        assert len(saved["textures"]) == 5
        previous = output

    # Removing labels allows the anonymous sampler and texture aliases
    # to collapse as before. The shared image keeps its metadata.
    for key in ("textures", "samplers"):
        for record in doc[key]:
            record.pop("name")
            record.pop("extras")
    source.write_text(json.dumps(doc))
    run("--export", out)
    saved, _ = unpack(out)
    check(doc, saved)
    assert len(saved["images"]) == len(saved["textures"]) == 2
    assert len(saved["samplers"]) == 1

    # Preserve distinct named samplers even when the textures are anonymous.
    for i, record in enumerate(doc["samplers"]):
        record["name"] = f"copy {i}"
    source.write_text(json.dumps(doc))
    run("--export", out)
    saved, _ = unpack(out)
    check(doc, saved)
    assert len(saved["images"]) == len(saved["samplers"]) == 2 and len(saved["textures"]) == 4
    prior = out.read_bytes()
    for key in ("images", "textures", "samplers"):
        bad = deepcopy(doc)
        bad[key][0]["name"] = 42
        source.write_text(json.dumps(bad))
        result = subprocess.run(["build/tests/orbit", "--allow-files", ".", "--allow-fork", "--",
                                 "--input", source, "--at", "f0", "--export", out],
                                capture_output=True, text=True)
        assert result.returncode == 2 and "invalid glTF map metadata" in result.stderr + result.stdout
        assert out.read_bytes() == prior
    source.write_text(json.dumps(doc))
    print("Image, texture and sampler labels survived shared pixels, aliases and transfer curves")


if __name__ == "__main__":
    verify()
