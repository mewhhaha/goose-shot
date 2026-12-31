"""Optional end-to-end checks for Trace, served from docs/ or GitHub Pages."""

import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import sys
import tempfile
from urllib.parse import urljoin, urlsplit

from playwright.sync_api import sync_playwright

from export_animation import unpack


DOCS = Path(__file__).resolve().parents[1] / "docs"
VIDEO = DOCS / "gallery" / "trace-cat.mp4"
STILL = VIDEO.with_suffix(".png")


def download(page, selector):
    with page.expect_download() as downloaded:
        page.click(selector)
    return downloaded.value


def project(page):
    return json.loads(download(page, "#save").path().read_bytes())


def model(page):
    with tempfile.TemporaryDirectory() as tmp:
        target = Path(tmp) / "trace.glb"
        download(page, "#export").save_as(target)
        return unpack(target)[0]


def coordinate(page, x, y):
    box = page.locator("#source").bounding_box()
    w, h = box["width"], box["height"]
    scale = min(w / 3, h / 2)  # all test sources are 3:2
    return box["x"] + w / 2 + (x - .5) * 3 * scale, box["y"] + h / 2 + (y - .5) * 2 * scale


def drag(page, origin, end):
    page.mouse.move(*coordinate(page, *origin))
    page.mouse.down()
    page.mouse.move(*coordinate(page, *end), steps=3)
    page.mouse.up()


def frame(page, n):
    page.locator("#frame").evaluate("""(el, n) => {
        el.value = n
        el.dispatchEvent(new Event('input'))
    }""", n)
    assert page.input_value("#frame") == str(n)


def ready(page):
    page.locator("#editor:not([inert])").wait_for()
    assert page.is_enabled("#export"), page.inner_text("#status")


def set_number(page, selector, number):
    page.fill(selector, str(number))
    page.locator(selector).press("Tab")


def preview(page):
    def pixels():
        data = page.locator("#preview").evaluate("c => c.toDataURL()")
        return hashlib.sha256(data.encode()).digest()

    base = pixels()
    page.click("#wire")
    assert pixels() != base
    page.click("#wire")
    page.locator("#preview").press("ArrowRight")
    rotated = pixels()
    assert rotated != base
    box = page.locator("#preview").bounding_box()
    page.mouse.move(box["x"] + 50, box["y"] + 50)
    page.mouse.down()
    page.mouse.move(box["x"] + 110, box["y"] + 60)
    page.mouse.up()
    assert pixels() != rotated
    page.click("#reset-camera")
    assert pixels() == base
    page.click("#play")
    page.wait_for_function("document.querySelector('#frame').valueAsNumber > 0")
    page.click("#play")
    assert page.get_attribute("#play", "aria-label") == "Play"


def video(page):
    initial = project(page)
    assert initial["joints"] and initial["poses"] and "runs" in initial
    assert page.is_checked("#project-colors")
    glb = model(page)
    assert glb.get("images") and len(glb["skins"][0]["joints"]) == len(initial["joints"])
    assert glb["animations"][0]["channels"]
    page.uncheck("#project-colors")
    assert "images" not in model(page)
    page.click("#review")
    page.locator("#joint-info", has_text="Check pose").wait_for()

    # The last 12 Hz key rounds up to frame 18 at 6 Hz, just beyond this
    # three-second clip. It remains editable, but tracking ends at frame 17.
    page.click("#go-rest")
    set_number(page, "#fps", initial["fps"] // 2)
    assert page.get_attribute("#frame", "max") == page.input_value("#to") == "17"
    page.click("#prev-key")
    assert page.inner_text("#time") == "2.92 s"
    page.click("#set-to")
    assert page.input_value("#to") == "17"
    page.click("#track")
    page.locator("#status", has_text="Tracking complete").wait_for()
    reduced = project(page)
    assert reduced["poses"][-1] == initial["poses"][-1]
    assert math.isclose(reduced["poses"][-2]["time"], 17 / 6)
    page.click("#undo")
    page.click("#undo")
    assert project(page) == initial

    # Insert a correction strictly between two tracked keys. Existing keys,
    # including low-confidence observations, must remain byte-for-byte intact.
    page.click("#go-rest")
    set_number(page, "#fps", initial["fps"] * 2)
    page.click("#next")
    x, y = initial["poses"][0]["points"][0]
    drag(page, (x, y), (x + .03, y + .02))
    corrected = project(page)
    k = corrected["poses"][1]
    assert k["manual"] and math.isclose(k["time"], 1 / corrected["fps"])
    assert math.dist((x, y), k["points"][0]) > .02
    assert corrected["poses"][:1] + corrected["poses"][2:] == initial["poses"]
    page.click("#undo")
    assert project(page)["poses"] == initial["poses"]
    page.click("#redo")
    assert project(page) == corrected

    # Cancel on the first progress update even on very fast machines.
    page.evaluate("""() => {
        const observer = new MutationObserver(() => {
            observer.disconnect()
            document.querySelector('#cancel').click()
        })
        observer.observe(document.querySelector('#progress'), {attributes:true, attributeFilter:['max']})
    }""")
    page.click("#track")
    page.locator("#status", has_text="Cancelled").wait_for()
    assert project(page) == corrected
    frame(page, 5)
    page.click("#set-from")
    page.click("#go-rest")
    page.click("#set-to")
    page.click("#track")
    page.locator("#status", has_text="Tracking complete").wait_for()
    tracked = project(page)
    assert k in tracked["poses"] and len(tracked["poses"]) > len(corrected["poses"])
    assert initial["poses"][-1] == tracked["poses"][-1]

    # Reopening JSON works without a decoder. Attaching media retains edits.
    page.set_input_files("#file", {"name": "saved.json", "mimeType": "application/json",
                                   "buffer": json.dumps(tracked).encode()})
    page.locator("#attach").wait_for()
    assert page.is_disabled("#track") and page.is_disabled("#project-colors")
    assert project(page) == tracked and "images" not in model(page)
    page.set_input_files("#media-file", VIDEO)
    page.locator("#status", has_text="Attached").wait_for()
    assert page.is_enabled("#track") and not page.is_checked("#project-colors")
    assert project(page) == tracked
    page.set_input_files("#file", VIDEO)
    page.locator("#filename", has_text=VIDEO.name).wait_for()
    assert not page.is_checked("#project-colors")
    frame(page, 6)
    page.click("#rest")
    page.locator("#status", has_text="Rest frame set").wait_for()
    assert project(page)["restTime"] == .5
    page.click("#suggest")
    page.click("#rig-options button[value=quadruped]")
    page.locator("#status", has_text="Suggested skeleton").wait_for()
    set_number(page, "#to", 9)
    page.click("#track")
    page.locator("#status", has_text="Tracking complete").wait_for()
    assert project(page)["poses"][-1]["time"] == .75


def still(page):
    # Simulate a file drop without exposing the local path to the page.
    page.evaluate("""() => {
        const input = document.createElement('input')
        input.type = 'file'; input.id = 'drop-file'; input.hidden = true
        document.body.append(input)
    }""")
    page.set_input_files("#drop-file", STILL)
    page.locator("#drop-file").evaluate("""e => {
        const transfer = new DataTransfer()
        transfer.items.add(e.files[0])
        document.dispatchEvent(new DragEvent('drop', {dataTransfer:transfer}))
    }""")
    page.locator("#filename", has_text=STILL.name).wait_for()
    ready(page)
    assert page.is_disabled("#track") and not page.is_checked("#project-colors")
    page.select_option("#resolution", "80")
    initial = project(page)
    page.click("[data-tool=mask]")
    drag(page, (.05, .06), (.14, .06))
    assert project(page)["runs"] != initial["runs"]
    page.click("#erase")
    drag(page, (.05, .06), (.14, .06))
    assert project(page)["runs"] == initial["runs"]
    page.click("#auto")
    ready(page)
    assert project(page)["runs"] == initial["runs"]
    page.click("[data-tool=draw]")
    page.click("#suggest")
    page.click("#rig-options button[value=auto]")
    page.locator("#status", has_text="Suggested skeleton").wait_for()
    assert project(page)["joints"]
    page.click("#clear")
    page.click("#continue")
    page.locator("#joint-count", has_text="0 joints").wait_for()

    drag(page, (.3, .56), (.48, .54))
    page.mouse.click(*coordinate(page, .64, .56))
    page.mouse.click(*coordinate(page, .30, .56))
    page.mouse.click(*coordinate(page, .26, .42))
    page.fill("#name", "Tail")
    page.locator("#name").press("Tab")
    rig = project(page)
    assert [j["parent"] for j in rig["joints"]] == [-1, 0, 1, 0]
    assert rig["joints"][-1]["name"] == "Tail"
    page.click("[data-tool=move]")
    drag(page, (.26, .42), (.24, .45))
    assert math.isclose(project(page)["joints"][-1]["x"], .24, abs_tol=.005)
    page.click("#delete")
    assert len(project(page)["joints"]) == 3
    page.keyboard.press("Control+z")
    assert len(project(page)["joints"]) == 4
    page.click("#next")
    page.locator("#source").press("Shift+ArrowUp")
    assert project(page)["poses"][0]["manual"]
    page.click("#clear")
    page.locator("#confirm button[value=cancel]").click()
    assert len(project(page)["joints"]) == 4

    # Two paws can coincide at a crossing. Prefer the one the user selected
    # explicitly, and leave the other branch at its original pose.
    overlap = project(page)
    overlap["poses"] = []
    overlap["joints"].append(dict(overlap["joints"][-1], name="Hidden paw", z=-.05))
    page.set_input_files("#file", {"name": "overlap.json", "mimeType": "application/json",
                                   "buffer": json.dumps(overlap).encode()})
    page.locator("#filename", has_text="overlap.json").wait_for()
    page.select_option("#joint", "4")
    paw = overlap["joints"][-1]
    origin = (paw["x"], paw["y"])
    drag(page, origin, (.35, .45))
    points = project(page)["poses"][0]["points"]
    assert math.dist(points[3], origin) < 1e-6 and math.dist(points[4], origin) > .05
    page.click("#undo")
    assert project(page) == overlap


def check(browser, url):
    target = urljoin(url, "trace.html")
    page = browser.new_page(viewport={"width": 1280, "height": 900}, has_touch=True)
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.on("request", lambda r: errors.append(r.url) if
            urlsplit(r.url).netloc not in ("", urlsplit(target).netloc) or r.method != "GET" else None)
    page.goto(target)
    ready(page)
    preview(page)
    video(page)
    still(page)

    # The saved demo plus its still stay usable if video decoding fails.
    page.route("**/trace-cat.mp4", lambda r: r.abort())
    page.set_viewport_size({"width": 390, "height": 844})
    page.reload()
    ready(page)
    assert page.is_disabled("#track") and page.is_checked("#project-colors")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    assert page.locator("#preview").bounding_box()["y"] < 650
    page.tap("#next")
    assert page.input_value("#frame") == "1"
    page.tap("#guide")
    page.locator("#help").wait_for()
    page.keyboard.press("Escape")
    assert not errors, errors
    page.close()


if __name__ == "__main__":
    target = sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:4173/"
    chromium = os.getenv("CHROME_PATH") or shutil.which("chromium") or shutil.which("google-chrome")
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=chromium)
        check(browser, target)
        browser.close()
    print("Trace browser checks passed for", target)
