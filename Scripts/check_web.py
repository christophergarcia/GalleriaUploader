#!/usr/bin/env python3
"""Local Chrome checks. Install playwright==1.66.1 and axe-playwright-python==0.1.10."""

import argparse
import random
from pathlib import Path
from time import monotonic
from urllib.parse import urljoin

from axe_playwright_python.sync_playwright import Axe
from playwright.sync_api import expect, sync_playwright

ROOT = Path(__file__).resolve().parents[1] / "Website"
URL = "https://preview.invalid/galleriauploader/"


def serve(route):
    # Keep the production path prefix while serving only local files.
    url = route.request.url
    path = (ROOT / (url.removeprefix(URL) or "index.html")).resolve()
    if url.startswith(URL) and ROOT in path.parents and path.is_file():
        route.fulfill(path=path)
    else:
        route.abort()


def audit(page):
    report = Axe().run(page, options={"runOnly": {"type": "tag", "values": [
        "wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"
    ]}, "resultTypes": ["violations"]})
    if report.violations_count:
        raise AssertionError(report.generate_report())
    # Chrome mobile can expand innerWidth to fit the overflow itself.
    width = page.evaluate("document.documentElement.scrollWidth")
    assert width <= page.viewport_size["width"], f"Page overflows to {width}px"


def check(browser, width, height, theme, options):
    print(f"{width}x{height} {theme} seed={options.seed}", flush=True)
    phone = width < 700

    def activate(control):
        if phone:
            control.tap()
        else:
            control.press("Enter")
            expect(control).to_be_focused()

    page = browser.new_page(viewport={"width": width, "height": height},
                            is_mobile=phone, has_touch=phone, color_scheme=theme)
    page.set_default_timeout(6000)
    page.route("**/*", serve)
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    session = page.context.new_cdp_session(page)
    page.goto(URL, wait_until="domcontentloaded")
    expect(page.get_by_role("heading", level=1)).to_be_visible()
    toggle = page.locator("#demo-toggle")
    expect(toggle).to_be_visible()
    ready = round(page.evaluate("performance.now()"))
    if not options.full:
        audit(page)
        print(f"Ready {ready} ms (essential check)", flush=True)
        assert not errors, errors
        page.close()
        return
    heap = session.send("Runtime.getHeapUsage")["usedSize"]
    scrolls = []
    for delta in (1450, -1450, 1450, -1450):
        before = page.evaluate("scrollY")
        start = monotonic()
        page.mouse.wheel(0, delta)
        page.wait_for_function("y => Math.abs(scrollY - y) > 100", arg=before)
        scrolls.append(round((monotonic() - start) * 1000, 1))

    page.keyboard.press("Tab")
    expect(page.locator(".brand")).to_be_focused()
    toggle.evaluate("b => b.scrollIntoView({behavior:'instant', block:'center'})")
    expect(page.locator(f"#hero-{theme}-btn")).to_have_attribute("aria-pressed", "true")
    for mode in (theme, "dark" if theme == "light" else "light"):
        button = page.get_by_role("button", name=mode.title(), exact=True)
        activate(button)
        expect(button).to_have_attribute("aria-pressed", "true")
        poster = page.locator("#hero-shot")
        expect(poster).to_have_js_property("src", urljoin(URL, f"assets/ios_{mode}.png"))
        expect(poster).to_have_attribute("alt", f"Three photos ready to upload to Sierra Nevada on iPhone in {mode} mode.")
        page.wait_for_function("""mode => {
            const v = document.querySelector('#hero-demo');
            return v.currentSrc.endsWith('demo-' + mode + '.mp4') && v.muted &&
                !v.paused && v.currentTime > .05 && v.videoWidth > 0;
        }""", arg=mode)
        expect(toggle).to_have_accessible_name("Pause demo")
        toggle.press("Space")
        expect(toggle).to_have_accessible_name("Play demo")
        expect(page.locator("#hero-demo")).to_have_js_property("paused", True)
        toggle.press("Enter")
        expect(toggle).to_have_accessible_name("Pause demo")

    page.locator(".hero-actions a[href='#tour']").click()
    expect(page.locator("#tour h2")).to_be_in_viewport()
    tabs = page.get_by_role("tab")
    expect(tabs).to_have_count(4)
    shot = page.locator("#tour-shot")
    for index in random.Random(options.seed).sample(range(4), 4):
        tab = tabs.nth(index)
        activate(tab)
        expect(tab).to_have_attribute("aria-selected", "true")
        expect(page.get_by_role("tab", selected=True)).to_have_count(1)
        expect(shot).to_have_js_property("src", urljoin(URL, tab.get_attribute("data-src")))
        expect(shot).to_have_attribute("alt", tab.get_attribute("data-alt"))
        shot.evaluate("img => img.decode()")
    tour = page.locator("#tour-toggle")
    tour.click()
    expect(tour).to_have_accessible_name("Pause tour")
    expect(tabs.nth((index + 1) % 4)).to_have_attribute("aria-selected", "true")
    tour.press("Enter")
    expect(tour).to_have_accessible_name("Play tour")
    peak = max(heap, session.send("Runtime.getHeapUsage")["usedSize"]) / (1024 ** 2)
    print(f"Ready {ready} ms, sampled heap {peak:.2f} MiB, scrolls {scrolls} ms", flush=True)
    if not options.push and (ready > 2500 or peak > 32 or max(scrolls) > 500):
        raise AssertionError("Release limit exceeded (2500 ms ready, 32 MiB heap, 500 ms per scroll)")
    audit(page)
    page.emulate_media(reduced_motion="reduce")
    page.reload()
    poster = page.locator("#hero-shot")
    poster.evaluate("img => { img.scrollIntoView({block:'center'}); return img.decode() }")
    expect(poster).to_be_in_viewport()
    expect(poster).to_have_accessible_name(f"Three photos ready to upload to Sierra Nevada on iPhone in {theme} mode.")
    expect(page.locator("#hero-demo")).to_have_js_property("paused", True)
    expect(toggle).to_have_accessible_name("Play demo")
    page.evaluate("document.documentElement.style.fontSize = '200%'")
    audit(page)
    assert not errors, errors
    page.close()


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without -O to enable all checks")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--push", action="store_true", help="Check essential UI and accessibility")
    parser.add_argument("--full", action="store_true", help="Run full 4-profile media, scroll, and budget matrix")
    parser.add_argument("--seed", type=int, default=20261224)
    args = parser.parse_args()
    profiles = ([(w, h, t) for w, h in ((390, 844), (1366, 900)) for t in ("light", "dark")]
                if args.full else [(390, 844, "light")])
    with sync_playwright() as api:
        chrome = api.chromium.launch(channel="chrome")
        print(f"Chrome {chrome.version}")
        for width, height, theme in profiles:
            check(chrome, width, height, theme, args)
        chrome.close()
    print("Product page checks passed")
