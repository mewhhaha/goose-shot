"""Check the Pages project paths, source links and film metadata without a browser."""

from fractions import Fraction
from html.parser import HTMLParser
import json
from pathlib import Path
import shutil
import subprocess as sp
import sys
from urllib.parse import urlsplit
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
        urls = [tag[key] for key in ("href", "src", "data-loop") if key in tag]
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
    check_films(page, Path(sys.argv[1]) if len(sys.argv) > 1 else None)
