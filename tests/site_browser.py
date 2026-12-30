"""Optional end-to-end checks for a locally served or deployed copy of the site."""

import os
import shutil
import sys
from urllib.parse import urljoin

from playwright.sync_api import sync_playwright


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

    for width in (320, 390, 550, 720, 721, 850, 1024, 1280, 1920):
        page.set_viewport_size({"width": width, "height": 820})
        assert page.evaluate("document.documentElement.scrollWidth === innerWidth"), width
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
    for mode, factor in (("first", "9.70×"), ("full", "1.91×"), ("preview", "11.73×"), ("warm", "12.40×")):
        page.select_option("#workload", mode)
        assert page.text_content("#factor") == factor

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
    page.close()


if __name__ == "__main__":
    target = sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:4173/"
    chromium = os.getenv("CHROME_PATH") or shutil.which("chromium") or shutil.which("google-chrome")
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=chromium)
        check(browser, target)
        browser.close()
    print("Browser checks passed for", target)
