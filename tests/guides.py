"""Compile and run the Goose blocks in the README and user guides."""

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import shutil
import subprocess as sp
import tempfile


def programs():
    for path in [Path("README.md"), *sorted(Path("docs").rglob("*.md"))]:
        blocks = re.findall(r"^```goose\n(.*?)^```", path.read_text(encoding="utf-8"), flags=re.M | re.S)
        for i, block in enumerate(blocks):
            yield f"{path.stem}{i}", block


def fragments(parts):
    """Supply the local variables and draw callback assumed by short examples."""
    take = parts.pop
    code = [take("rigging0")]
    callbacks = []

    def draw(body):
        name = f"snippet{len(callbacks)}"
        code.append(f"fn {name}(s: Scene&, f: Frame) {{\n{body}\n}}")
        callbacks.append(f"{name}(s, f);")

    for name in ("catalog0", "films0", "modeling1", "modeling2", "modeling3",
                 "textures0", "textures1", "textures2", "simulation1"):
        draw(take(name))
    draw("var strands = groom::State {};\n" + take("groom1"))
    draw("let pool = water::Pool {\n" + take("water1") + "};")
    draw("""
        var arm = rig::Skeleton {};
        let shoulder = rig::joint(arm, -1, v(0,0.5,0));
        let elbow = rig::joint(arm, shoulder, v(1,0,0));
        var rest = Mesh {};
        sphere(rest, 0.25, 1);
        var sculpt = Mesh {};
        sphere(sculpt, 0.27, 1);
        let material = Material {};
    """ + take("rigging1") + take("rigging2") + take("rigging3"))
    draw("var state = qa::State {}; let number = f.number;\n" + take("qa0"))
    code.append("fn draw(s: Scene&, f: Frame) {")
    code.extend(callbacks)
    code.append("let pose = fingertip(f.time); }")
    code.append(take("grade0"))
    assert not parts, f"unexercised snippets: {list(parts)}"
    return "\n".join(code)


def check(tmp):
    blocks = dict(programs())
    count = len(blocks)
    (tmp / "build").mkdir()
    (tmp / "assets").mkdir()

    def run(name, *args):
        path = tmp / f"{name}.goose"
        binary = tmp / name
        source = blocks.pop(name).replace('"../src"', '"../../src"')
        source = source.replace('"../readers"', '"../../readers"')
        source = source.replace('"../studies"', '"../../studies"')
        path.write_text(source, encoding="utf-8")
        sp.run(["scripts/build", path, binary], check=True)
        return sp.check_output([binary.resolve(), "--allow-files", ".", "--allow-fork",
                                "--", *args], cwd=tmp, text=True)

    (tmp / "readers").mkdir()
    shutil.copyfile("readers/triangle.ply", tmp / "readers/triangle.ply")
    assert run("readers0").strip() == "1 instance, 1 face"

    # Reuse actual outputs as input assets for the image and interchange guides.
    assert not run("images0")
    assert (tmp / "pair.exr").read_bytes()[:4] == b"v/1\x01"
    shutil.copyfile(tmp / "pair.png", tmp / "albedo.png")
    shutil.copyfile(tmp / "pair.png", tmp / "assets/fabric.png")
    hdr = b"#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y 1 +X 1\n" + bytes([128, 128, 128, 129])
    (tmp / "studio.hdr").write_bytes(hdr)
    (tmp / "assets/studio.hdr").write_bytes(hdr)
    assert run("images1").splitlines() == ["2 by 1 RGB texture", "1 by 1 linear environment"]
    assert "Baked texture" in run("bake_texture0")
    shutil.copyfile(tmp / "build/stone.glb", tmp / "model.glb")
    assert run("interchange0").splitlines() == ["1 instances"]
    assert (tmp / "model.obj").read_text().count("\nf ") > 0

    blocks["grade1"] += """
        fn main() {
            let plate = [float3_1];
            assert(preview(plate, 1, 1) == "");
        }
    """
    run("grade1")
    assert (tmp / "preview.png").is_file()
    # The mesher guide leaves the mask and the destination to the caller.
    blocks["trace-mesh0"] += """
        fn main() {
            var m = Mesh {};
            var mask: u8[48*48] = [0; 48*48];
            for y in 12..36 { for x in 8..40 { mask[y*48+x] = 1; } }
            assert(build(m, mask[..], 48, 48) == "" && m.faces.len > 0);
        }
    """
    run("trace-mesh0")
    # The carving guide reads the sheet that ships with the gallery.
    (tmp / "docs/gallery").mkdir(parents=True)
    shutil.copyfile("docs/gallery/carve-sheet.jpg", tmp / "docs/gallery/carve-sheet.jpg")
    run("carve0")
    assert (tmp / "build/carved-cat.glb").read_bytes()[:4] == b"glTF"
    # The binding guide starts from the carved model.
    shutil.copyfile(tmp / "build/carved-cat.glb", tmp / "build/tabby.glb")
    run("bind0")
    assert b"Creep" in (tmp / "build/tabby-creep.glb").read_bytes()
    # Each remaining program lints one frame in its own process.
    names = [name for name, source in blocks.items() if "fn main(" in source and "import " in source]
    with ThreadPoolExecutor(4) as pool:
        list(pool.map(lambda name: run(name, "--lint", "--at", "f0"), names))
    combined = fragments(blocks)
    blocks["fragments"] = combined
    run("fragments", "--lint", "--at", "f0")
    print(f"{count} Goose documentation blocks compiled and ran")


if __name__ == "__main__":
    Path("build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir="build") as directory:
        check(Path(directory))
