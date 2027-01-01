"""Optional end-to-end checks for a locally served or deployed copy of the site."""

import json
import os
from pathlib import Path
import shutil
import sys
from urllib.parse import urljoin

from playwright.sync_api import sync_playwright


def game_assets(page, url):
    page.set_viewport_size({"width": 1080, "height": 730})
    page.click('nav a[href="#game-assets"]')
    page.wait_for_url(urljoin(url, "#game-assets"))
    stage = page.locator("#shield-canvas")
    stage.wait_for(state="visible")
    assert page.locator("#shield-download").get_attribute("href") == "wayfinder/wayfinder.glb"

    def capture():
        page.evaluate("new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))")
        return stage.screenshot()

    tide = capture()
    page.click("[data-team=Ember]")
    ember = capture()
    assert tide != ember and "Ember" in stage.get_attribute("aria-label")
    page.locator("#shield-light").press("End")
    assert capture() != ember
    images = set()
    for channel in ("1", "2", "3", "4"):
        page.select_option("#shield-channel", channel)
        assert page.is_disabled("#shield-light")
        result = capture()
        assert result not in {tide, ember} and result not in images
        images.add(result)
    page.click("[data-team=Tide]")
    # Paint changes must leave the relief alone.
    assert capture() == result
    page.click("#shield-reset")
    assert page.is_enabled("#shield-light") and capture() == tide
    stage.press("ArrowRight")
    rotated = capture()
    assert rotated != tide
    box = stage.bounding_box()
    x, y = box["x"] + box["width"]/2, box["y"] + box["height"]/2
    page.mouse.move(x, y)
    page.mouse.down()
    page.mouse.move(x + 110, y - 25)
    page.mouse.up()
    assert capture() != rotated
    page.click("#shield-reset")
    assert capture() == tide

    projects = page.locator(".asset-examples a[download]")
    assert projects.count() == 4
    for link in projects.all():
        asset = Path(__file__).resolve().parents[1] / "docs" / link.get_attribute("href")
        with page.expect_download() as downloaded:
            link.click()
        assert downloaded.value.suggested_filename == asset.name
        assert downloaded.value.path().read_bytes() == asset.read_bytes()

    # A slow first request may fail after WebGL has restored the viewer.
    pending = []
    page.route("**/wayfinder.glb", lambda route: pending.append(route), times=1)
    # Reload restores the previous scroll offset. After the last download
    # the lazy model can be above the viewport on taller landing pages.
    with page.expect_request("**/wayfinder.glb"):
        page.reload()
        page.locator("#shield").scroll_into_view_if_needed()
    if stage.evaluate("c => !!(window.loss = c.getContext('webgl2').getExtension('WEBGL_lose_context'))"):
        page.evaluate("loss.loseContext()")
        page.locator("#shield-help", has_text="Godot still").wait_for()
        page.evaluate("loss.restoreContext()")
        stage.wait_for(state="visible")
        restored = capture()
        pending[0].abort()
        assert capture() == restored
    else:
        pending[0].continue_()

    # A missing model still allows a team comparison and project download.
    page.route("**/wayfinder.glb", lambda route: route.abort())
    page.reload()
    page.locator("#shield").scroll_into_view_if_needed()
    page.locator("#shield-help", has_text="Godot still").wait_for()
    page.click("[data-team=Ember]")
    assert page.locator("#shield-still").get_attribute("src").endswith("godot-Ember.png")
    assert not stage.is_visible()
    page.unroute("**/wayfinder.glb")

    # A missing viewer script should leave a still and no inert controls.
    page.route("**/site/wayfinder.js*", lambda route: route.abort(), times=1)
    page.reload()
    assert page.is_visible("#shield-still") and page.is_visible("#shield-download")
    assert not page.is_visible(".shield-settings")


def performance(page):
    revision = page.get_attribute("#timing-data", "data-revision")

    def cases(name):
        return json.loads(Path(f"bench/results/{name}-{revision}.json").read_bytes())["runs"]

    def compare(goose, blood, settings, seconds=False):
        assert page.inner_text("#factor") == f"{blood/goose:.2f}×"
        assert page.inner_text(".stats span") == settings
        for selector, value in ((".ours", goose), (".theirs", blood)):
            unit = f"{value:.3f} s" if seconds else f"{value:.2f} ms"
            assert page.inner_text(selector+" strong") == unit
        fraction = page.locator(".ours .track div").evaluate("el => parseFloat(el.style.width)")
        assert abs(fraction - 100*goose/blood) < 0.001

    for mode, field in (("warm", "median_ms"), ("first", "first_frame_ms")):
        page.select_option("#workload", mode)
        assert page.is_visible("#light-options") and not page.is_visible("#film-options")
        for name in ("pottery", "skyline"):
            page.select_option("#scene-choice", name)
            for run in cases(name):
                if run["mode"] == "rgb":
                    cpus = run["cores"]
                    page.select_option("#cpu-choice", str(cpus))
                    page.select_option("#spp-choice", str(run["spp"]))
                    compare(run["goose_shot"][field], run["bloodshot"][field],
                            f"1080p · {cpus} CPU" + ("s" if cpus > 1 else ""))
                    assert name.title() in page.inner_text("#method")
    for mode, who in (("full", "goose_shot"), ("preview", "preview")):
        page.select_option("#workload", mode)
        assert page.is_visible("#film-options") and not page.is_visible("#light-options")
        for name in ("celadon-move", "celadon"):
            page.select_option("#frame-choice", name)
            for run in cases(name):
                page.select_option("#size-choice", run["size"])
                compare(run[who]["median_s"], run["bloodshot"]["median_s"],
                        run["size"].split("x")[1] + "p · 4 CPUs", seconds=True)
                assert ("soften" in page.inner_text("#method")) == (mode == "preview")
    page.select_option("#workload", "warm")
    assert page.input_value("#scene-choice") == "skyline" and page.input_value("#spp-choice") == "4"


def postmark(browser, url):
    """Use the published replay ZIP and WASM, including the custom GLB download."""
    page = browser.new_page(permissions=["clipboard-read", "clipboard-write"], reduced_motion="reduce")
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.on("response", lambda r: errors.append(r.url) if r.status >= 400 else None)
    page.goto(url)
    page.locator('h3 a[href="postmark.html"]').click()
    page.wait_for_url(urljoin(url, "postmark.html"))
    surface = page.locator("#surface")
    surface.wait_for(state="visible")
    page.evaluate("document.fonts.ready")
    for width in (320, 390, 412, 700, 896, 1080, 1440):
        page.set_viewport_size({"width": width, "height": 920})
        assert page.evaluate("document.documentElement.scrollWidth === innerWidth"), width
        assert surface.bounding_box()["height"] > 260
    assert page.inner_text("#key") == "f76"
    assert page.inner_text("#height") == "47 cm"
    assert page.locator("#play").get_attribute("aria-label") == "Play animation"
    assert not page.is_visible("#bones") and not page.is_visible("#fallback")
    assert not page.evaluate("performance.getEntriesByType('resource').some(r => r.name.endsWith('.mp4'))")

    surface.focus()
    upright = surface.screenshot()
    surface.press("ArrowRight")
    assert surface.screenshot() != upright
    surface.press("Home")
    assert surface.screenshot() == upright
    page.click("#skeleton")
    assert page.locator("#bones").is_visible()
    page.click("[data-take=yield]")
    assert page.inner_text("#height") == "21 cm" and page.inner_text("#effort") == "100%"
    assert page.inner_text("#key") == "f86" and page.is_visible("#mark")
    page.click("[data-take=resist]")
    assert page.inner_text("#height") == "39 cm" and page.inner_text("#key") == "f86"
    page.click('[data-tall="1"]')
    assert "Tall" in surface.get_attribute("aria-label")
    assert page.inner_text("#height") == "39 cm"
    page.click("[data-take=lift]")
    assert "the face" in page.inner_text("#hint")
    page.click("#next")
    assert page.inner_text("#key") == "f78"
    page.click("#prev")
    assert page.inner_text("#key") == "f77"
    page.locator("#strength").press("ArrowLeft")
    assert page.inner_text("#strength-out") == "0.95×"
    assert not page.locator('[data-take][aria-pressed=true]').count()
    page.locator("#brace").press("End")
    page.locator("#load").press("End")
    page.locator("#impact").press("End")
    page.locator("#hit_time").press("ArrowRight")
    assert page.inner_text("#key") == "f85"
    page.click("[data-format=still]")
    assert page.inner_text("#command").endswith("--at f85 --still build/postmark.png")
    page.click("[data-format=clip]")
    page.click("#copy")
    page.wait_for_function("document.querySelector('#copy span').textContent === 'Copied'")
    assert page.evaluate("navigator.clipboard.readText()") == (
        "./goose-shot rig/postmark --set tall=1 --set strength=0.95 --set brace=1 --set load=0.5 "
        "--set impact=1 --set hit_time=1.26 --set stage=0 --export-animation build/postmark.glb"
    )
    with page.expect_download() as downloaded:
        page.click("#bake")
    assert downloaded.value.suggested_filename == "postmark-tall.glb"
    glb = downloaded.value.path().read_bytes()
    assert glb[:4] == b"glTF" and int.from_bytes(glb[8:12], "little") == len(glb)
    model = json.loads(glb[20:20+int.from_bytes(glb[12:16], "little")])
    assert len(model["skins"][0]["joints"]) == 28
    assert model["animations"][0]["extras"]["gooseShot"] == {
        "film": "rig/postmark", "tall": 1, "strength": .95, "brace": 1, "load": .5,
        "impact": 1, "hit_time": 1.26,
    }

    page.click('[data-tall="0"]')
    assert "Save all 181 poses" in page.inner_text("#save-note")
    page.click('[data-tall="1"]')
    # Read all three states on the click. Slow software rendering can
    # finish the replay between separate round trips to the browser.
    page.evaluate("""() => document.addEventListener("click", event => {
        if (event.target.closest("#replay"))
            window.replaying = document.querySelector("#pause-icon").checkVisibility() &&
                !document.querySelector("#play-icon").checkVisibility() &&
                document.querySelector("#slow").getAttribute("aria-pressed") === "true";
    }, {once: true})""")
    page.click("#replay")
    assert page.evaluate("window.replaying")
    page.wait_for_function("document.querySelector('#play').getAttribute('aria-label') === 'Play animation'")
    assert page.inner_text("#key") == "f116"
    assert page.is_visible("#play-icon") and not page.is_visible("#pause-icon")
    assert page.get_attribute("#slow", "aria-pressed") == "false"
    page.locator("#frame").press("Home")
    assert page.is_disabled("#prev") and page.inner_text("#key") == "f0"
    page.click("#slow")
    page.click("#play")
    page.wait_for_function("document.querySelector('#frame').valueAsNumber > 1")
    page.click("#play")
    assert page.get_attribute("#slow", "aria-pressed") == "true"
    page.locator("#frame").press("End")
    assert page.is_disabled("#next") and page.inner_text("#key") == "f180"
    assert surface.evaluate("c => c.getContext('webgl2').getError()") == 0
    if surface.evaluate("c => !!(window.loss = c.getContext('webgl2').getExtension('WEBGL_lose_context'))"):
        page.evaluate("loss.loseContext()")
        page.locator("#fallback").wait_for(state="visible")
        page.evaluate("loss.restoreContext()")
        surface.wait_for(state="visible")
        assert page.inner_text("#key") == "f180" and page.is_visible("#bones")
    page.locator("#response").scroll_into_view_if_needed()
    page.locator("#trace").wait_for(state="visible")
    assert page.inner_text("#weak") == "21 cm" and page.inner_text("#strong") == "39 cm"
    with page.expect_download() as downloaded:
        page.click("#csv")
    assert downloaded.value.suggested_filename == "postmark-impact.csv"
    data = downloaded.value.path().read_text().splitlines()
    assert len(data) == 193
    for row, height in ((data[39], 21), (data[135], 39)):
        cells = row.split(",")
        assert cells[0] == "86" and round(float(cells[6])*100) == height
    assert page.locator("video").count() == 3
    for video, duration in zip(page.locator("video").all(), [4, 3, 4]):
        video.evaluate("v => v.play()")
        assert video.evaluate("v => v.duration") == duration
        video.evaluate("v => v.pause()")
    page.locator("#pair").evaluate("v => v.currentTime = 2.5")
    page.locator("#stamp", has_text="f108").wait_for()
    # The comparison video is available before either the solver or the
    # chart. Start it while the WASM request is still in flight.
    pending = []
    page.route("**/site/postmark.wasm", lambda route: pending.append(route), times=1)
    page.reload(wait_until="domcontentloaded")
    pair = page.locator("#pair")
    pair.evaluate("v => { v.playbackRate = 0.25; return v.play() }")
    pending.pop().continue_()
    page.locator("#response").scroll_into_view_if_needed()
    page.locator("#trace").wait_for(state="visible")
    stamp = page.inner_text("#stamp")
    page.wait_for_function("""stamp => !document.querySelector('#pair').paused &&
        document.querySelector('#stamp').textContent !== stamp""", arg=stamp, timeout=5000)
    pair.evaluate("v => v.pause()")

    page.route("**/site/postmark.wasm", lambda route: route.abort(), times=1)
    page.reload()
    page.locator("#status", has_text="couldn’t start").wait_for()
    assert page.is_visible("#fallback a[download]") and not page.is_visible("#bake")
    assert not errors, errors
    page.close()
    page = browser.new_page(java_script_enabled=False)
    page.goto(urljoin(url, "postmark.html"))
    assert page.is_visible("#fallback img") and page.is_visible("#fallback a[download]")
    assert not page.is_visible("#studio") and not page.is_visible("#source")
    page.close()


def footfall(browser, url):
    """Check leads, recordings, impact controls and a browser-generated dense file."""
    import csv

    data = Path(__file__).resolve().parents[1] / "docs/site/footfall-reference.json"
    expected = {f"{study['animal']}-{row['source_frame']}-{row['field']}": row
                for study in json.loads(data.read_text()) for row in study["comparison"]}

    def check_measurement(anchor):
        # Compare the live, skinned mesh with the independent GLB measurements
        # checked by footfall_download.py. The page shows three decimal places.
        row = expected[anchor]
        assert page.url.endswith("#" + anchor)
        assert page.inner_text("#key") == f"f{row['key']}"
        assert page.inner_text("#recorded") == f"Observed {row['source_h']:.3f} H"
        reading = page.inner_text("#skin")
        label, value, units = reading.split()
        assert label == "Rig" and units == "H"
        assert abs(float(value) - row["skin_h"]) <= .00056, (anchor, reading, row)

    page = browser.new_page(permissions=["clipboard-read", "clipboard-write"], reduced_motion="reduce")
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.on("response", lambda r: errors.append(r.url) if r.status >= 400 else None)
    page.goto(url)
    page.locator('h3 a[href="footfall.html"]').click()
    page.wait_for_url(urljoin(url, "footfall.html"))
    surface = page.locator("#surface")
    surface.wait_for(state="visible")
    page.evaluate("document.fonts.ready")
    for width in (320, 390, 412, 700, 896, 1080, 1440):
        page.set_viewport_size({"width": width, "height": 960})
        assert page.evaluate("document.documentElement.scrollWidth === innerWidth"), width
        assert surface.bounding_box()["height"] >= 240
    assert page.inner_text("#key") == "f8" and page.inner_text("#contact-state") == "Flight"
    assert page.locator("#tracks .recorded").count() == 4
    assert not page.evaluate("performance.getEntriesByType('resource').some(r => r.name.endsWith('.mp4'))")
    surface.focus()

    def pose_image():
        # Keep the camera comparison independent of button hover and
        # the keyboard focus outline when switching input devices.
        return surface.screenshot(style="""
            #surface { outline: none !important }
            .scene-top, .scene-bottom { visibility: hidden !important }
        """)

    initial = pose_image()
    surface.press("ArrowRight")
    assert pose_image() != initial
    surface.press("Home")
    assert pose_image() == initial
    surface.press("f")
    assert page.get_attribute("#portrait", "aria-pressed") == "true"
    assert pose_image() != initial
    page.click("#portrait")
    assert page.get_attribute("#portrait", "aria-pressed") == "false"
    assert pose_image() == initial
    page.click("#portrait")
    surface.press("Home")
    assert page.get_attribute("#portrait", "aria-pressed") == "false"
    assert pose_image() == initial
    page.click("#foot")
    assert page.get_attribute("#foot", "aria-pressed") == "true"
    close = pose_image()
    assert close != initial
    page.click("#portrait")
    assert page.get_attribute("#foot", "aria-pressed") == "false" and pose_image() != close
    page.click("#foot")
    assert page.get_attribute("#portrait", "aria-pressed") == "false" and pose_image() == close
    page.click("#foot")
    assert pose_image() == initial

    # At f7 the greyhound's lower lip projects 0.146 m below the aim
    # when looking down toward the face. Keep it above the Head button.
    page.set_viewport_size({"width": 390, "height": 844})
    page.click("#prev")
    assert page.inner_text("#key") == "f7"
    surface.press("f")
    for key in ["ArrowLeft"] * 4 + ["ArrowUp"] * 8:
        surface.press(key)
    assert surface.evaluate("""canvas => {
        const gl = canvas.getContext("webgl2");
        const program = gl.getParameter(gl.CURRENT_PROGRAM);
        const uniform = key => gl.getUniform(program, gl.getUniformLocation(program, key));
        const scale = uniform("projection")[1] * uniform("units");
        const lip = canvas.clientHeight * (1 + .146 * scale) / 2;
        return lip < document.querySelector(".scene-bottom").offsetTop;
    }""")
    surface.press("Home")
    page.click("#next")
    page.click("#skeleton")
    assert page.is_visible("#bones")

    # Look down the trail at the first forefoot landing. The green
    # toe markers must stay above the buttons, including on a phone.
    page.click('[data-animal="2"]')
    for _ in range(3):
        page.click("#prev")
    assert page.inner_text("#key") == "f8"
    surface.scroll_into_view_if_needed()
    box = surface.bounding_box()
    page.mouse.move(box["x"] + .72*box["width"], box["y"] + .69*box["height"])
    page.mouse.down()
    page.mouse.move(box["x"] + .34*box["width"], box["y"] + .39*box["height"])
    page.mouse.up()
    assert page.locator("#bones").evaluate("""canvas => {
        const {width:w, height:h} = canvas;
        const data = canvas.getContext("2d").getImageData(0, 0, w, h).data;
        const limit = document.querySelector(".scene-bottom").offsetTop * h/canvas.clientHeight;
        let lowest = -1;
        for (let i=0; i<data.length; i+=4) {
            if (data[i] === 129 && data[i+1] === 255 && data[i+2] === 192)
                lowest = Math.floor(i/(4*w));
        }
        return lowest >= 0 && lowest < limit;
    }""")
    surface.press("Home")
    page.click('[data-animal="0"]')
    page.set_viewport_size({"width": 1440, "height": 960})
    page.click("[data-take=yield]")
    assert page.inner_text("#key") == "f98" and page.inner_text("#effort") == "98%"
    assert page.inner_text("#bend") == "8.11°"
    page.click("[data-take=brace]")
    assert page.inner_text("#key") == "f98" and page.inner_text("#bend") == "0.73°"
    page.locator("#phase").press("Home")
    assert page.inner_text("#key") == "f90"
    page.locator("#phase").press("ArrowRight")
    assert page.inner_text("#key") == "f91"
    page.locator("#phase").press("End")
    assert page.inner_text("#key") == "f108" and page.input_value("#phase") == "18"
    page.locator("#phase").press("ArrowLeft")
    assert page.inner_text("#key") == "f107"
    page.click("#replay")
    page.wait_for_function("document.querySelector('#play').getAttribute('aria-label') === 'Play animation'")
    assert page.inner_text("#key") == "f130"
    for gait in ("1", "2", "0"):
        page.click(f'[data-gait="{gait}"]')
        assert page.is_hidden("#leads") and page.is_hidden("#observed")
        assert not page.locator("#tracks .recorded").count()
        assert page.locator("#tracks .baked").count() >= 4
        assert f"--set gait={gait}" in page.inner_text("#command")
    page.click('[data-study="1"]')
    assert page.locator("#results tr").count() == 8
    page.click("#portrait")
    page.get_by_role("button", name="View cat frame 9 for Rump rise").click()
    assert page.get_attribute("#portrait", "aria-pressed") == "false"
    assert page.is_visible("#marks")
    check_measurement("cat-148-rump_rise")
    page.get_by_role("button", name="View cat frame 9 for Tail drop").click()
    assert page.is_visible("#marks")
    check_measurement("cat-148-tail_drop")
    page.get_by_role("button", name="View cat frame 0 for Toe span").click()
    assert page.inner_text("#key") == "f0" and page.inner_text("#contact-state") == "Left hind"
    assert page.get_attribute("#stride", "aria-pressed") == page.get_attribute("#side", "aria-pressed") == "true"
    assert page.get_attribute('[data-lead="1"]', "aria-pressed") == "true"
    assert page.is_disabled("#replay") and page.is_hidden("#bones")
    assert page.get_attribute("#frame", "max") == "18"
    check_measurement("cat-115-span")
    assert page.is_visible("#marks") and page.is_hidden("#orbit")
    assert page.locator("#marks").evaluate("""c => c.getContext("2d").getImageData(
        0,0,c.width,c.height).data.some(x => x !== 0)""")
    page.click("#play")
    page.wait_for_function("Number(document.querySelector('#frame').value) > 0")
    assert page.is_hidden("#marks") and page.is_hidden("#reading") and "#" not in page.url
    page.click("#play")
    assert page.is_visible("#play-icon") and not page.is_visible("#pause-icon")
    page.click('[data-lead="0"]')
    assert "mirrored" in page.inner_text("#observed")
    page.click('[data-animal="2"]')
    assert page.get_attribute("#frame", "max") == "27" and "horse" in page.inner_text("#compare-title")
    page.click('[data-lead="1"]')
    page.click("#play")
    page.locator("#impact").press("ArrowRight")
    assert page.get_attribute("#stride", "aria-pressed") == "false"
    page.wait_for_function("Number(document.querySelector('#frame').value) > 27")
    page.click('[data-take="yield"]')
    assert page.get_attribute("#frame", "max") == "240"
    page.locator("#strength").press("ArrowRight")
    page.locator("#hit_time").press("ArrowLeft")
    page.check("#dense")
    page.click("#copy")
    command = page.inner_text("#command")
    assert page.evaluate("navigator.clipboard.readText()") == command
    assert command == ("./goose-shot rig/footfall --set animal=2 --set gait=3 --set lead_left=1 "
                       "--set strength=0.55 --set brace=0.15 --set impact=0.8 --set hit_time=1.49 "
                       "--set stage=0 --animation-substeps 8 --export-animation build/horse-gallop-left.glb")
    with page.expect_download() as save:
        page.click("#bake")
    assert save.value.suggested_filename == "horse-gallop-left.glb"
    glb = save.value.path().read_bytes()
    assert glb[:4] == b"glTF" and int.from_bytes(glb[8:12], "little") == len(glb)
    model = json.loads(glb[20:20+int.from_bytes(glb[12:16], "little")])
    clip, = model["animations"]
    assert all(model["accessors"][s["input"]]["count"] == 1921 for s in clip["samplers"])
    assert clip["extras"]["gooseShot"] == {
        "film": "rig/footfall", "animal": 2, "gait": 3, "lead_left": 1, "strength": .55,
        "brace": .15, "impact": .8, "hit_time": 1.49, "animation_substeps": 8,
    }
    with page.expect_download() as trace:
        page.click("#csv")
    assert trace.value.suggested_filename == "horse-gallop-left.csv"
    rows = list(csv.DictReader(trace.value.path().read_text().splitlines()))
    assert len(rows) == 241 and rows[0]["HindR_planted"] == "1"
    assert .11 < float(rows[98]["angle_rad"]) < .13 and float(rows[240]["seconds"]) == 4
    page.goto(urljoin(url, "footfall.html#horse-0-clearance"))
    page.reload()
    page.locator("#marks").wait_for(state="visible")
    check_measurement("horse-0-clearance")
    assert "Muybridge" in page.inner_text("#image")
    page.click("#chart-help")
    page.locator("#marks").wait_for(state="hidden")
    assert page.url.endswith("#comparison") and page.is_hidden("#reading")
    page.get_by_role("button", name="View horse frame 11 for Toe span").click()
    assert page.url.endswith("#horse-9-span") and page.is_visible("#marks")
    if surface.evaluate("c => !!(window.loss = c.getContext('webgl2').getExtension('WEBGL_lose_context'))"):
        page.evaluate("loss.loseContext()")
        page.locator("#fallback").wait_for(state="visible")
        page.evaluate("""() => new Promise(resolve => {
            addEventListener("hashchange", () => resolve(), {once: true});
            location.hash = "#dog-209-crossover";
        })""")
        page.evaluate("loss.restoreContext()")
        page.locator("#marks").wait_for(state="visible")
        assert page.inner_text("#key") == "f16" and page.inner_text("#measure") == "Crossover"
        check_measurement("dog-209-crossover")
    page.click('[data-study="0"]')
    for key, image in [(5, 161), (7, 168)]:
        page.get_by_role("button", name=f"View dog frame {key} for Paw drop").click()
        check_measurement(f"dog-{image}-paw_drop")
        assert page.is_visible("#marks")
    for slug, key, focus in (("cat-stride", "f9", "false"), ("cat-paw", "f11", "true")):
        page.goto(urljoin(url, "footfall.html#" + slug))
        page.locator("#key", has_text=key).wait_for()
        assert page.get_attribute("#foot", "aria-pressed") == focus
        assert page.get_attribute('[data-lead="1"]', "aria-pressed") == "true"
        assert page.inner_text("#contact-state") == "Right fore" and page.is_hidden("#marks")
    page.goto(urljoin(url, "footfall.html#dog-paw"))
    page.locator('#foot[aria-pressed="true"]').wait_for()
    assert page.is_hidden("#marks") and page.is_hidden("#reading")
    assert page.inner_text("#key") == "f13" and page.inner_text("#contact-state") == "Right fore"
    landing = pose_image()
    page.click("#next")
    assert page.get_attribute("#foot", "aria-pressed") == "true" and pose_image() != landing
    assert "#" not in page.url
    page.get_by_role("button", name="View dog frame 6 for Tail lift").click()
    assert page.get_attribute("#foot", "aria-pressed") == "false"
    check_measurement("dog-245-tail_lift")
    page.click("#clear")
    assert page.is_visible("#orbit") and page.is_hidden("#marks") and "#" not in page.url
    page.route("**/site/footfall.wasm*", lambda route: route.abort(), times=1)
    page.reload()
    page.locator("#status", has_text="couldn’t start").wait_for()
    assert page.is_visible("#fallback a[download]") and not page.is_visible("#bake")
    assert not errors, errors
    page.close()
    page = browser.new_page(java_script_enabled=False)
    page.goto(urljoin(url, "footfall.html"))
    assert page.locator("#fallback video:visible").count() == 3 and page.is_visible("#fallback a[download]")
    assert not page.is_visible("#studio") and not page.is_visible("#source")
    page.close()


def agents(browser, url):
    permissions = ["clipboard-read", "clipboard-write"]
    page = browser.new_page(permissions=permissions, reduced_motion="reduce")
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.on("response", lambda r: errors.append(r.url) if r.status >= 400 else None)
    page.set_viewport_size({"width": 375, "height": 812})
    page.goto(url, wait_until="networkidle")
    page.locator(".menu-button").press("Enter")
    page.locator('nav a[href="agents.html"]').press("Enter")
    page.wait_for_url(urljoin(url, "agents.html"))
    page.locator("#angle").wait_for(state="visible")
    page.evaluate("document.fonts.ready")
    for width in (320, 375, 640, 721, 841, 1024, 1440):
        page.set_viewport_size({"width": width, "height": 900})
        assert page.evaluate("document.documentElement.scrollWidth === innerWidth"), width
        assert page.locator(".terminal pre").evaluate("el => el.scrollWidth <= el.clientWidth"), width
    assert page.inner_text("#percent") == "91.2%" and page.text_content("#verdict") == "Pass"
    page.locator("#minimum").press("End")
    assert page.text_content("#verdict") == "Fail"
    assert "--min-visible 1.00" in page.text_content("#command")
    page.locator("#minimum").press("Home")
    page.locator("#angle").press("End")
    assert "49,814" in page.text_content("#pixels") and page.text_content("#verdict") == "Fail"
    assert "Grip" in page.text_content("#blockers") and "Rim" in page.text_content("#blockers")
    page.click("#copy-check")
    page.wait_for_function("document.querySelector('#copy-check span').textContent === 'Copied'")
    assert page.evaluate("navigator.clipboard.readText()") == page.text_content("#command")
    assert page.text_content("#command") == (
        "./goose-shot visibility game/wayfinder --draft --object Enamel --set turn=3.14 --min-visible 0.01"
    )
    page.locator("#angle").press("Home")
    for degree in range(0, 181, 15):
        for mode in ("occlusion", "masks", "beauty"):
            page.locator(f"[data-view={mode}]").press("Enter")
            assert page.locator("#sample").get_attribute("src").endswith(f"{mode}-{degree}.png")
            page.wait_for_function(
                "() => { const i = document.querySelector('#sample'); return i.complete && i.naturalWidth === 320 }"
            )
        page.locator("#angle").press("ArrowRight")
    assert not errors, errors
    page.close()
    page = browser.new_page(java_script_enabled=False)
    page.goto(urljoin(url, "agents.html"))
    assert page.is_visible("#fallback") and not page.is_visible("#angle")
    assert "47,343" in page.text_content("#pixels")
    page.close()


def check(browser, url):
    errors = []
    context = browser.new_context(viewport={"width": 1280, "height": 720}, reduced_motion="reduce",
                                  permissions=["clipboard-read", "clipboard-write"])
    page = context.new_page()
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.on("response", lambda r: errors.append(f"{r.status} {r.url}") if r.status >= 400 else None)
    page.goto(url, wait_until="networkidle")
    page.evaluate("document.fonts.ready")
    assert not page.evaluate("performance.getEntriesByType('resource').some(r => r.name.endsWith('.mp4'))")

    for width in (320, 390, 550, 720, 721, 850, 851, 1011, 1024, 1141, 1280, 1920):
        page.set_viewport_size({"width": width, "height": 820})
        assert page.evaluate("document.documentElement.scrollWidth === innerWidth"), width
        if width > 720:
            brand = page.locator(".mast .brand").bounding_box()
            first = page.locator("nav a").first.bounding_box()
            assert first["x"] >= brand["x"] + brand["width"] + 10, width
            assert page.locator('nav a[href="#game-assets"]').bounding_box()["height"] == first["height"], width
        assert page.locator(".art-controls").evaluate(
            "el => el.getBoundingClientRect().left >= 0 && el.getBoundingClientRect().right <= innerWidth"
        ), width

    page.set_viewport_size({"width": 390, "height": 844})
    page.click(".menu-button")
    page.click('nav a[href="#quickstart"]')
    assert page.url.endswith("#quickstart") and not page.is_visible("nav")
    page.click("#copy")
    page.wait_for_function("document.querySelector('#copy span').textContent === 'Copied'")
    assert page.evaluate("navigator.clipboard.readText()") == page.text_content("#commands")
    performance(page)

    page.click("[data-art=glide]")
    assert page.locator(".source").get_attribute("href").endswith("/docs/glide.goose")
    assert not page.locator("#motion").get_attribute("src")
    page.route("**/clips/glide.mp4", lambda route: route.abort())
    page.click("#play-art")
    page.locator("#art-error").wait_for(state="visible")
    page.unroute("**/clips/glide.mp4")
    page.click("#play-art")
    page.wait_for_function("document.querySelector('#motion').currentTime > 0")
    assert not page.is_visible("#art-error")
    page.click("[data-art=flight]")
    page.wait_for_function("""() => {
        const v = document.querySelector('#motion')
        return v.currentSrc.endsWith('/flight.mp4') && v.currentTime > 0 && !v.paused
    }""")
    page.click("#play-art")
    assert page.locator("#motion").evaluate("v => v.paused")
    page.set_viewport_size({"width": 1280, "height": 720})
    page.click("#play-art")
    page.wait_for_function("!document.querySelector('#motion').paused")
    page.click("[data-reel]")
    page.wait_for_function("document.querySelector('#viewer video').currentTime > 0")
    assert page.locator("#motion").evaluate("v => v.paused")
    assert page.locator("#viewer video").evaluate("v => v.duration") == 16
    assert page.inner_text("#open-frame") == "Contact sheet"
    page.keyboard.press("Escape")
    page.wait_for_url(urljoin(url, "#quickstart"))

    films = page.locator("[data-film]")
    page.click("#view-all")
    films.first.click()
    for film in films.all():
        name = film.get_attribute("data-film")
        page.wait_for_url(urljoin(url, "#film/" + name))
        assert page.inner_text("#view-title").lower() == name
        page.wait_for_function("document.querySelector('#viewer video').currentTime > 0")
        assert page.locator("#viewer video").evaluate("v => v.currentSrc") == urljoin(url, film.get_attribute("href"))
        assert page.locator("#open-source").get_attribute("href").endswith(f"/examples/{name}.goose")
        assert page.locator("#open-frame").get_attribute("href") == f"gallery/{name}.png"
        page.keyboard.press("ArrowRight")
    assert page.inner_text("#view-title") == films.first.locator("strong").inner_text()
    page.go_back()
    page.locator("#viewer").wait_for(state="hidden")
    page.wait_for_function("!document.querySelector('#viewer video').hasAttribute('src')")
    page.wait_for_function("document.activeElement === document.querySelector('[data-film]')")

    game_assets(page, url)

    # A direct URL has no gallery opener. Restore focus explicitly on close.
    page = context.new_page()
    page.goto(urljoin(url, "#film/tide"))
    page.locator("#viewer").wait_for(state="visible")
    assert page.locator("#viewer video").evaluate("v => v.paused")
    page.keyboard.press("Escape")
    page.wait_for_url(urljoin(url, "#showcase"))
    assert page.evaluate("document.activeElement.id") == "showcase-title"
    assert not errors, errors
    context.close()

    # With scripting disabled the gallery should still be fully navigable.
    page = browser.new_page(java_script_enabled=False)
    page.goto(url)
    assert page.locator("#films").evaluate("el => el.scrollWidth <= el.clientWidth")
    assert page.locator("a.film").count() > 0 and not page.is_visible("#view-all")
    assert page.is_visible("#shield-still") and page.is_visible("#shield-download")
    assert not page.is_visible(".shield-settings")
    assert page.locator(".asset-examples a[download]:visible").count() == 4
    assert not page.is_visible("#workload") and not page.is_visible("#scene-choice")
    assert page.is_visible("#method") and page.is_visible("#factor")
    page.close()


if __name__ == "__main__":
    target = sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:4173/"
    chromium = os.getenv("CHROME_PATH") or shutil.which("chromium") or shutil.which("google-chrome")
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=chromium)
        check(browser, target)
        agents(browser, target)
        postmark(browser, target)
        footfall(browser, target)
        browser.close()
    print("Browser checks passed for", target)
