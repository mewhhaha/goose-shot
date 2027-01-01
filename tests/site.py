"""Check the Pages project paths, source links and film metadata without a browser."""

from fractions import Fraction
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import shutil
import subprocess as sp
import sys
import zipfile
from urllib.parse import unquote, urlsplit
from xml.etree import ElementTree

DOCS = Path("docs")
SITE = "https://mewhhaha.github.io/goose-shot/"
SOURCE = "https://github.com/mewhhaha/goose-shot/blob/main/"


class Page(HTMLParser):
    def __init__(self):
        super().__init__()
        self.tags = []
        self.ids = set()

    def handle_starttag(self, name, attributes):
        tag = dict(attributes)
        if "id" in tag:
            assert tag["id"] not in self.ids, tag
            self.ids.add(tag["id"])
        if name == "img":
            assert "alt" in tag, tag
        if name == "video":
            assert "src" not in tag and tag["preload"] == "none", tag
        self.tags.append(tag)


def check_links(page):
    icons = {node.get("id") for node in ElementTree.parse(DOCS / "site/icons.svg").iter()}
    assert (DOCS / ".nojekyll").is_file()
    for tag in page.tags:
        for attr in ("aria-controls", "aria-labelledby", "aria-describedby", "for"):
            for target in tag.get(attr, "").split():
                assert target in page.ids, (tag, target)
        urls = [tag[key] for key in ("href", "src", "poster", "data-loop") if key in tag]
        if "srcset" in tag:
            urls.extend(item.split()[0] for item in tag["srcset"].split(","))
        if tag.get("property") == "og:image":
            urls.append(tag["content"])
        for url in urls:
            if url.startswith(SOURCE):
                assert Path(urlsplit(url[len(SOURCE):]).path).is_file(), url
                continue
            if url.startswith(SITE):
                url = url[len(SITE):]
            elif url.startswith("https://"):
                continue
            parts = urlsplit(url)
            if parts.path:
                assert not parts.path.startswith("/") and ".." not in Path(parts.path).parts, url
                assert (DOCS / parts.path).is_file(), url
            if parts.fragment:
                assert parts.fragment in (icons if parts.path else page.ids), url


def guide_links(page):
    # Check local inline links in the guides and benchmark reports against
    # the actual files and headings in this checkout.
    routes = page.ids | {"film/" + tag["data-film"] for tag in page.tags if "data-film" in tag}
    if any("data-reel" in tag for tag in page.tags):
        routes.add("reel")
    for path in [Path("README.md"), *DOCS.rglob("*.md"), *Path("bench").rglob("*.md")]:
        text = path.read_text(encoding="utf-8")
        for link in re.findall(r"\]\(([^ )\n]+)\)", text):
            uri = urlsplit(link)
            if link.startswith(SITE):
                target = DOCS / (unquote(urlsplit(link[len(SITE):]).path) or "index.html")
                if target == DOCS / "index.html" and uri.fragment:
                    assert unquote(uri.fragment) in routes, (path, link)
            elif uri.netloc or uri.scheme:
                continue
            else:
                target = path.parent / unquote(uri.path) if uri.path else path
            assert target.exists(), (path, link)
            if uri.fragment and target.suffix == ".md":
                headings = re.findall(r"^#+ (.+)$", target.read_text(encoding="utf-8"), re.M)
                anchors = {re.sub(r"[^\w -]", "", h.lower()).replace(" ", "-") for h in headings}
                assert unquote(uri.fragment) in anchors, (path, link)


def agent_workflows():
    page = Page()
    page.feed((DOCS / "agents.html").read_text(encoding="utf-8"))
    page.close()
    check_links(page)
    for url in re.findall(r"\]\(([^ )\n]+)\)", (DOCS / "llms.txt").read_text()):
        raw = "https://raw.githubusercontent.com/mewhhaha/goose-shot/main/"
        assert url.startswith((raw, SITE)), url
        target = Path(url[len(raw):]) if url.startswith(raw) else DOCS / url[len(SITE):]
        assert target.is_file(), url

    data = DOCS / "site/agents"
    rows = json.loads((data / "samples.json").read_text())
    assert [r["degrees"] for r in rows] == list(range(0, 181, 15))
    assert (rows[0]["visible"], rows[0]["isolated"]) == (47343, 51935)
    assert (rows[-1]["visible"], rows[-1]["isolated"]) == (0, 49814)
    # At one sample per pixel the coverage counts can be recovered exactly
    # from the saved red/green occlusion image and grayscale mask.
    sys.path.insert(0, str(Path("scripts").resolve()))
    from review_image import read
    sys.path.pop(0)
    for row in rows:
        images = {k: read(data / v) for k, v in row["images"].items()}
        assert set(images) == {"beauty", "occlusion", "masks"}
        assert all(im.size == (320, 320) for im in images.values())
        mask = images["masks"].pixels[0::4]
        red = images["occlusion"].pixels[0::4]
        assert images["occlusion"].pixels[1::4] == mask
        assert sum(mask) == row["visible"] * 255
        assert sum(red) == (row["isolated"] - row["visible"]) * 255
        assert sum(b["pixels"] for b in row["blockers"]) == row["isolated"] - row["visible"]
        assert abs(float(row["turn"]) - row["degrees"] * 3.14159265 / 180) <= 0.005
    print(f"Checked {len(rows)} measured visibility examples")


def game_assets(page):
    # The small WebGL viewer only needs the subset exported by Wayfinder.
    # Catch incompatible geometry before publishing a broken preview.
    assert "game-assets" in page.ids and "shield-canvas" in page.ids
    link, = [t for t in page.tags if t.get("id") == "shield-download"]
    data = (DOCS / link["href"]).read_bytes()
    assert data[:8] == b"glTF\x02\0\0\0"
    model = json.loads(data[20:20+int.from_bytes(data[12:16], "little")])
    teams = [t["data-team"] for t in page.tags if "data-team" in t]
    assert teams == [v["name"] for v in model["extensions"]["KHR_materials_variants"]["variants"]]
    for team in teams:
        assert (DOCS / "wayfinder" / f"godot-{team}.png").is_file()
    assert all(image["mimeType"] == "image/png" and "bufferView" in image for image in model["images"])
    faces = 0
    for node in model["nodes"]:
        assert node["translation"] == [0]*3 and node["scale"] == [1]*3 and len(node["rotation"]) == 4
        if "mesh" not in node:
            assert node["rotation"] == [0, 0, 0, 1]
            continue
        primitive, = model["meshes"][node["mesh"]]["primitives"]
        assert primitive.get("mode", 4) == 4
        assert {"POSITION", "NORMAL", "TEXCOORD_0"} <= primitive["attributes"].keys()
        faces += model["accessors"][primitive["indices"]]["count"] // 3
    assert faces == 5220
    projects = {"cascade": "cascade", "postmark": "postmark", "footfall": "main", "alder-ford": "valley"}
    links = [tag for tag in page.tags if "project" in tag.get("class", "").split()]
    assert len(links) == len(projects)
    for link, (project, scene) in zip(links, projects.items()):
        assert link["href"] == f"gallery/{project}-godot.zip" and "download" in link
        assert project.replace("-", " ") in link["aria-label"].lower()
        with zipfile.ZipFile(DOCS / link["href"]) as archive:
            assert archive.testzip() is None
            assert f'res://{scene}.tscn'.encode() in archive.read("project.godot")
            assert archive.read(scene + ".tscn")
            if project == "cascade":
                assert archive.read("cascade.glb") == (DOCS / "gallery/cascade.glb").read_bytes()
            if project == "footfall":
                assert archive.read("meadow.jpg") == Path("examples/game/footfall/meadow.jpg").read_bytes()
                for name in ("dog", "cat", "horse"):
                    assert archive.read(name + ".glb")[:4] == b"glTF"
                    assert json.loads(archive.read(name + "-gallop.gltf"))["animations"]


def movie(path, frames, fps, aspect):
    assert path.is_file(), path
    # Keep the MP4 index ahead of the media data for streaming playback.
    data = path.read_bytes()
    assert 0 < data.find(b"moov") < data.find(b"mdat"), path
    if not shutil.which("ffprobe"):
        return
    probe = sp.check_output(["ffprobe", "-v", "error", "-show_streams", "-of", "json", path])
    stream, = json.loads(probe)["streams"]
    assert stream["codec_name"] == "h264" and stream["pix_fmt"] == "yuv420p", path
    assert Fraction(stream["width"], stream["height"]) == aspect, path
    if frames is not None:
        assert int(stream["nb_frames"]) == frames and Fraction(stream["avg_frame_rate"]) == fps, path


def trace(index):
    assert any(tag.get("href") == "trace.html" for tag in index.tags)
    page = Page()
    page.feed((DOCS / "trace.html").read_text(encoding="utf-8"))
    page.close()
    check_links(page)
    assert {"file", "save", "export", "joint", "track", "resolution", "frame", "project-colors"} <= page.ids
    assert (DOCS / "site/trace.wasm").read_bytes()[:8] == b"\0asm\1\0\0\0"
    project = json.loads((DOCS / "site/trace-cat.json").read_text())
    assert len(project["joints"]) == 23 and len(project["poses"]) == 36
    assert sum(project["runs"]) == project["width"] * project["height"]
    movie(DOCS / "gallery/trace-cat.mp4", 72, 24, Fraction(3, 2))


def footfall(index):
    assert any(tag.get("href") == "footfall.html" for tag in index.tags)
    page = Page()
    page.feed((DOCS / "footfall.html").read_text(encoding="utf-8"))
    page.close()
    check_links(page)
    assert {"surface", "bones", "fallback", "bake", "command", "copy", "phase", "stride",
            "csv", "comparison", "dense", "frame", "settings", "marks", "reading", "clear",
            "portrait", "foot"} <= page.ids
    for key, values in {"animal": "012", "study": "012", "gait": "1203", "lead": "10"}.items():
        attr = "data-" + key
        assert [tag[attr] for tag in page.tags if attr in tag] == list(values)
    assert (DOCS / "site/footfall.wasm").read_bytes()[:8] == b"\0asm\1\0\0\0"
    records = json.loads((DOCS / "site/footfall-reference.json").read_text())
    assert [r["animal"] for r in records] == ["dog", "cat", "horse"]
    assert [r["period_frames"] for r in records] == [18, 18, 27]
    assert [len(r["comparison"]) for r in records] == [9, 8, 3]
    for name in ("dog", "cat", "horse"):
        movie(DOCS / f"gallery/footfall-{name}-gallop.mp4", 120, 30, Fraction(16, 9))
    print("Checked Footfall studio, fallback movies and running references")


def postmark(index):
    assert any(tag.get("href") == "postmark.html" for tag in index.tags)
    page = Page()
    page.feed((DOCS / "postmark.html").read_text(encoding="utf-8"))
    page.close()
    check_links(page)
    assert {"surface", "bones", "fallback", "bake", "command", "copy"} <= page.ids
    assert [t["data-take"] for t in page.tags if "data-take" in t] == ["wave", "yield", "resist", "lift"]
    assert [t["data-tall"] for t in page.tags if "data-tall" in t] == ["0", "1"]
    ranges = {t["id"]: tuple(float(t[k]) for k in ("min", "max", "value"))
              for t in page.tags if t.get("type") == "range"}
    assert ranges == {"frame": (0, 180, 76), "strength": (.2, 2, 1), "brace": (0, 1, .4),
                      "load": (0, .5, 0), "impact": (-1, 1, 0), "hit_time": (0, 3, 1.28)}
    assert (DOCS / "site/postmark.wasm").read_bytes()[:8] == b"\0asm\1\0\0\0"
    assert [t["src"] for t in page.tags if t.get("type") == "video/mp4"] == [
        "gallery/postmark-impact.mp4", "gallery/postmark.mp4", "gallery/catch.mp4"]
    movie(DOCS / "gallery/postmark-impact.mp4", 96, 24, Fraction(9, 5))
    movie(DOCS / "gallery/postmark.mp4", 180, 60, Fraction(9, 5))
    movie(DOCS / "gallery/catch.mp4", 120, 30, Fraction(16, 9))
    print("Checked Postmark controls, solver and both animation studies")


def check_films(page, binaries):
    names = set()
    for tag in page.tags:
        name = tag.get("data-film") or tag.get("data-art")
        if "data-reel" in tag:
            movie(DOCS / tag["href"], 384, 24, Fraction(16, 9))
        if not name:
            continue
        assert name not in names, name
        names.add(name)
        scene = "data-film" in tag
        source = (Path("examples") if scene else DOCS) / (name + ".goose")
        assert source.is_file(), source
        info = {}
        if binaries:
            info = json.loads(sp.check_output([binaries / name, "--allow-files", ".", "--", "--info"]))
        if scene:
            count, fps = int(tag["data-count"]), int(tag["data-fps"])
            assert 0 <= int(tag["data-frame"]) < count, name
            assert (DOCS / "gallery" / (name + ".png")).is_file(), name
            assert (DOCS / (tag["data-guide"] + ".md")).is_file(), name
            movie(DOCS / tag["href"], count, fps, Fraction(16, 9))
            if binaries:
                assert (info["frames"], info["fps"]) == (count, fps), name
        else:
            movie(DOCS / tag["data-loop"], info.get("frames"), info.get("fps"), Fraction(3, 2))
    assert names and "viewer" in page.ids
    print(f"Checked Pages links and {len(names)} Goose scenes")


if __name__ == "__main__":
    page = Page()
    page.feed((DOCS / "index.html").read_text(encoding="utf-8"))
    page.close()
    check_links(page)
    sp.run([sys.executable, "bench/page_timings.py"], check=True)
    guide_links(page)
    agent_workflows()
    game_assets(page)
    postmark(page)
    footfall(page)
    trace(page)
    check_films(page, Path(sys.argv[1]) if len(sys.argv) > 1 else None)
