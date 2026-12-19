"""Launch (Coming Soon) browser verification at every width.

Development tool. Runs in the pinned Playwright container against the
static preview of the production build (dist/):

    docker compose run --rm site-build      # build dist/
    docker compose up -d preview
    docker compose --profile tools run --rm screenshots python3 tools/screenshots/launch_check.py

At 320 px, 390 px, tablet (768 px), laptop (1280 px) and desktop (1440 px):

  every page   the navigation is Home, About, Resume, Contact; it fits, with
               no overlap and no horizontal overflow
  home         the hero (name, role, thesis, disciplines, About me) and the
               "More to come." section with View resume and Get in touch
  Contact      the nav's Contact and "Get in touch" reach this page's
               footer #contact, in view, without leaving the page
  résumé       every résumé link opens /resume.pdf in a new tab (the page
               stays) and is announced as a PDF opening in a new tab
  404          an unknown address answers 404 with the same navigation
  keyboard     the skip link comes first and works; Tab reaches every nav
               link, both Coming Soon actions and the contact links, each
               with a visible focus outline, in document order
  no-JS        every page shows the same navigation, hero, Coming Soon and
               contact links with JavaScript disabled

Captures (deterministic mode) and report.json go to
design/proof/latest/launch/. Exits 1 on any failure. The full
accessibility audit (axe, contrast, targets, reflow, motion) is
phase06.py, which audits whatever the preview publishes.
"""
import json
import os
import sys
from urllib.parse import urljoin, urlparse

from playwright.sync_api import sync_playwright

import stable

BASE = os.environ.get("PREVIEW_URL", "http://preview/")
OUT = "design/proof/latest/launch"
VIEWPORTS = {
    "narrow": {"width": 320, "height": 640},
    "mobile": {"width": 390, "height": 844},
    "tablet": {"width": 768, "height": 1024},
    "laptop": {"width": 1280, "height": 800},
    "desktop": {"width": 1440, "height": 900},
}
PAGES = {"home": "/", "about": "/about/", "404": "/no-such-page/"}
NAV = [("Home", "/"), ("About", "/about/"), ("Resume", "/resume.pdf"), ("Contact", "#contact")]
CONTACTS = ["https://github.com/AugmenTab", "https://www.linkedin.com/in/thebaum/", "mailto:tyler.baum@protonmail.com"]
RESUME_NOTE = "(PDF, opens in a new tab)"

NAV_JS = """() => {
  const links = [...document.querySelectorAll('.site-nav__link')];
  const boxes = links.map(a => { const r = a.getBoundingClientRect();
    return { label: a.childNodes[0].textContent.trim(), href: a.getAttribute('href'),
             x: r.left, y: r.top, r: r.right, b: r.bottom, h: r.height }; });
  const overlaps = [];
  for (let i = 0; i < boxes.length; i++) for (let j = i + 1; j < boxes.length; j++) {
    const a = boxes[i], b = boxes[j];
    if (a.x < b.r - 1 && b.x < a.r - 1 && a.y < b.b - 1 && b.y < a.b - 1) overlaps.push([a.label, b.label]);
  }
  return { nav: boxes.map(b => [b.label, b.href]), overlaps,
           outside: boxes.filter(b => b.x < 0 || b.r > innerWidth || b.h === 0).map(b => b.label),
           overflow: document.documentElement.scrollWidth > document.documentElement.clientWidth };
}"""

RESUME_JS = """() => [...document.querySelectorAll("a[href='/resume.pdf']")].map(a =>
  ({ target: a.target, rel: a.rel, note: (a.querySelector('.visually-hidden') || {}).textContent || '' }))"""

HOME_JS = """() => {
  const vis = s => { const e = document.querySelector(s); if (!e) return null;
    const r = e.getBoundingClientRect(); const st = getComputedStyle(e);
    return { text: e.textContent.trim().replace(/\\s+/g, ' '), shown: r.width > 0 && r.height > 0
             && st.visibility !== 'hidden' && st.display !== 'none' && parseFloat(st.opacity) > 0 }; };
  return {
    role: vis('.hero__role'), name: vis('.hero__name'), thesis: vis('.hero__thesis'),
    disciplines: [...document.querySelectorAll('.hero__disciplines li')].map(l => l.textContent.trim()),
    heroLinks: [...document.querySelectorAll('.hero a')].map(a => a.getAttribute('href')),
    plates: [...document.querySelectorAll('.stage__plate')].filter(i => i.complete && i.naturalWidth > 0).length,
    title: vis('.coming-soon__title'), body: vis('.coming-soon__body'),
    actions: [...document.querySelectorAll('.coming-soon__actions a')].map(a =>
      [a.querySelector('.button__label').textContent.trim(), a.getAttribute('href')]),
    sections: [...document.querySelectorAll('section[id]')].map(s => s.id),
  };
}"""

FOCUS_JS = """() => { const e = document.activeElement;
  if (!e || e === document.body) return null;
  const r = e.getBoundingClientRect(); const s = getComputedStyle(e);
  return { href: e.getAttribute('href'), cls: e.className,
           ring: s.outlineStyle !== 'none' && parseFloat(s.outlineWidth) > 0,
           inView: r.bottom > 0 && r.top < innerHeight && r.right > 0 && r.left < innerWidth,
           index: [...document.querySelectorAll('*')].indexOf(e) }; }"""

IN_VIEW_JS = """(sel) => { const r = document.querySelector(sel).getBoundingClientRect();
  return r.top < innerHeight && r.bottom > 0; }"""


def check(failures, ok, message):
    if not ok:
        failures.append(message)
    return ok


def check_nav(page, label, failures):
    info = page.evaluate(NAV_JS)
    check(failures, info["nav"] == [list(n) for n in NAV], f"{label}: nav is {info['nav']}")
    check(failures, not info["overlaps"], f"{label}: nav links overlap {info['overlaps']}")
    check(failures, not info["outside"], f"{label}: nav links outside the viewport {info['outside']}")
    check(failures, not info["overflow"], f"{label}: horizontal overflow")
    resume = page.evaluate(RESUME_JS)
    for link in resume:
        check(failures, link["target"] == "_blank" and "noopener" in link["rel"].split()
              and RESUME_NOTE in link["note"], f"{label}: résumé link {link}")
    contacts = page.eval_on_selector_all("#contact a", "as => as.map(a => a.getAttribute('href'))")
    check(failures, contacts == CONTACTS, f"{label}: contact links {contacts}")
    check(failures, page.locator("#contact").count() == 1
          and page.locator("footer #contact").count() == 1, f"{label}: one #contact, in the footer")
    return {"nav": info["nav"], "resumeLinks": len(resume), "contacts": contacts}


def follow_contact(page, selector, label, failures):
    path = urlparse(page.url).path
    page.evaluate("window.scrollTo(0, 0)")
    page.click(selector)
    page.wait_for_function("() => { const r = document.querySelector('#contact').getBoundingClientRect();"
                           " return r.top < innerHeight && r.bottom > 0; }", timeout=3000)
    got = {"hash": page.evaluate("location.hash"), "path": page.evaluate("location.pathname"),
           "inView": page.evaluate(IN_VIEW_JS, "#contact")}
    check(failures, got == {"hash": "#contact", "path": path, "inView": True},
          f"{label}: {selector} -> {got}")
    page.evaluate("history.replaceState(null, '', location.pathname)")
    return got


def follow_resume(context, page, selector, label, failures):
    requested = []
    listener = lambda r: requested.append(r.url) if r.is_navigation_request() else None  # noqa: E731
    context.on("request", listener)
    try:
        before = page.url
        with context.expect_page(timeout=10000) as opened:
            page.click(selector)
        popup = opened.value
        for _ in range(100):
            if any(u.endswith("/resume.pdf") for u in requested):
                break
            popup.wait_for_timeout(100)
        ok = any(u.endswith("/resume.pdf") for u in requested)
        check(failures, ok, f"{label}: {selector} did not load the résumé in a new tab ({requested})")
        check(failures, page.url == before, f"{label}: the page navigated to {page.url}")
        popup.close()
        return ok
    except Exception as err:  # noqa: BLE001 - no new tab is a failure
        failures.append(f"{label}: {selector} opened no new tab ({type(err).__name__})")
        return False
    finally:
        context.remove_listener("request", listener)


def keyboard_walk(page, label, failures):
    page.goto(urljoin(BASE, "/"), wait_until="networkidle")
    stops = []
    for _ in range(40):
        page.keyboard.press("Tab")
        st = page.evaluate(FOCUS_JS)
        if st is None or (stops and st["index"] == stops[0]["index"]):
            break
        stops.append(st)
    hrefs = [s["href"] for s in stops]
    check(failures, hrefs and hrefs[0] == "#main" and "skip-link" in stops[0]["cls"],
          f"{label}: the first Tab stop is not the skip link ({hrefs[:1]})")
    expected = ["/", "/about/", "/resume.pdf", "#contact", "/about/", "/resume.pdf", "#contact"] + CONTACTS
    pos = 0
    for href in hrefs:
        if pos < len(expected) and href == expected[pos]:
            pos += 1
    check(failures, pos == len(expected), f"{label}: Tab order {hrefs} lacks {expected[pos:]}")
    check(failures, all(a["index"] < b["index"] for a, b in zip(stops, stops[1:])), f"{label}: Tab order is not document order")
    for s in stops:
        check(failures, s["ring"], f"{label}: no focus outline on {s['href']}")
        check(failures, s["inView"], f"{label}: focus off screen on {s['href']}")
    # The skip link moves focus past the navigation.
    page.goto(urljoin(BASE, "/"), wait_until="networkidle")
    page.keyboard.press("Tab")
    page.keyboard.press("Enter")
    page.keyboard.press("Tab")
    after = page.evaluate(FOCUS_JS)
    check(failures, after is not None and after["href"] == "/about/" and "button" in after["cls"],
          f"{label}: after the skip link, Tab reaches {after}")
    # Enter on Contact (keyboard) reaches the footer.
    page.goto(urljoin(BASE, "/about/"), wait_until="networkidle")
    page.focus(".site-nav__link[href='#contact']")
    page.keyboard.press("Enter")
    page.wait_for_timeout(300)
    check(failures, page.evaluate("location.hash") == "#contact" and page.evaluate(IN_VIEW_JS, "#contact"),
          f"{label}: Enter on Contact did not reach #contact")
    return hrefs


def main() -> int:
    os.makedirs(OUT, exist_ok=True)
    failures = []
    report = {"base": BASE, "viewports": {}}
    with sync_playwright() as p:
        browser = p.chromium.launch()
        report["browser"] = browser.version
        for vp, size in VIEWPORTS.items():
            ctx = stable.new_context(browser, size)
            page = ctx.new_page()
            r = {}
            for name, path in PAGES.items():
                label = f"{vp}/{name}"
                response = page.goto(urljoin(BASE, path), wait_until="networkidle")
                expected = 404 if name == "404" else 200
                check(failures, response.status == expected, f"{label}: HTTP {response.status}")
                stable.settle(page)
                r[name] = check_nav(page, label, failures)
                current = page.eval_on_selector_all(".site-nav__link[aria-current]", "as => as.map(a => a.getAttribute('href'))")
                want = {"home": ["/"], "about": ["/about/"], "404": []}[name]
                check(failures, current == want, f"{label}: aria-current on {current}")
                r[name]["contact"] = follow_contact(page, ".site-nav__link[href='#contact']", label, failures)
                r[name]["resumeOpens"] = follow_resume(ctx, page, ".site-nav__link[href='/resume.pdf']", label, failures)
                # resting state for the captures: no hover, no focus
                page.mouse.move(0, size["height"] - 1)
                page.evaluate("document.activeElement && document.activeElement.blur(); window.scrollTo(0, 0)")
                stable.settle(page)
                page.screenshot(path=f"{OUT}/{name}-{vp}.png")
                if name == "home":
                    home = page.evaluate(HOME_JS)
                    r["hero"] = home
                    check(failures, home["role"] and home["role"]["shown"] and home["role"]["text"] == "Software Engineer", f"{label}: role {home['role']}")
                    check(failures, home["name"] and home["name"]["shown"] and home["name"]["text"] == "Tyler Baum", f"{label}: name {home['name']}")
                    check(failures, home["thesis"] and home["thesis"]["text"] == "Building precise systems for ambitious ideas.", f"{label}: thesis {home['thesis']}")
                    check(failures, home["disciplines"] == ["Language design", "Systems engineering", "Audio technology", "Simulation"], f"{label}: disciplines {home['disciplines']}")
                    check(failures, home["heroLinks"] == ["/about/"], f"{label}: hero links {home['heroLinks']}")
                    check(failures, home["plates"] == 3, f"{label}: {home['plates']} of 3 hero plates loaded")
                    check(failures, home["title"] and home["title"]["shown"] and home["title"]["text"] == "More to come.", f"{label}: Coming Soon title {home['title']}")
                    check(failures, home["body"] and home["body"]["shown"], f"{label}: Coming Soon body {home['body']}")
                    check(failures, home["actions"] == [["View resume", "/resume.pdf"], ["Get in touch", "#contact"]], f"{label}: actions {home['actions']}")
                    check(failures, home["sections"] == ["top", "coming-soon", "contact"], f"{label}: sections {home['sections']}")
                    r["getInTouch"] = follow_contact(page, ".coming-soon a[href='#contact']", label + " Get in touch", failures)
                    r["viewResume"] = follow_resume(ctx, page, ".coming-soon a[href='/resume.pdf']", label + " View resume", failures)
                    page.mouse.move(0, size["height"] - 1)
                    page.evaluate("document.activeElement && document.activeElement.blur()")
                    page.locator("#coming-soon").scroll_into_view_if_needed()
                    stable.settle(page)
                    page.locator("#coming-soon").screenshot(path=f"{OUT}/coming-soon-{vp}.png")
                    page.locator(".site-footer").screenshot(path=f"{OUT}/footer-{vp}.png")
            ctx.close()
            # Keyboard: reduced motion, so focus scrolling is instant (smooth
            # scrolling would be measured mid-flight).
            ctx = stable.new_context(browser, size, reduced_motion="reduce")
            r["keyboard"] = keyboard_walk(ctx.new_page(), f"{vp}/keyboard", failures)
            ctx.close()
            # No JavaScript: the same pages, navigation and content.
            ctx = stable.new_context(browser, size, java_script_enabled=False)
            page = ctx.new_page()
            nojs = {}
            for name, path in PAGES.items():
                page.goto(urljoin(BASE, path), wait_until="networkidle")
                info = page.evaluate(NAV_JS)
                sections = page.eval_on_selector_all("section[id]", "ss => ss.map(s => s.id)")
                nojs[name] = {"nav": info["nav"], "sections": sections}
                check(failures, info["nav"] == [list(n) for n in NAV], f"{vp}/{name} no-JS: nav {info['nav']}")
                check(failures, "contact" in sections, f"{vp}/{name} no-JS: no #contact")
                if name == "home":
                    check(failures, sections == ["top", "coming-soon", "contact"], f"{vp}/home no-JS: sections {sections}")
            r["noJavaScript"] = nojs
            ctx.close()
            report["viewports"][vp] = r
        browser.close()
    report["failures"] = failures
    with open(f"{OUT}/report.json", "w") as fh:
        json.dump(report, fh, indent=2, ensure_ascii=False)
    widths = ', '.join(f"{k} {v['width']}px" for k, v in VIEWPORTS.items())
    print(f"Launch check of {BASE} at {widths}")
    print(f"  pages: {', '.join(PAGES)}; captures and report.json in {OUT}/")
    if failures:
        print("FAILED:")
        for f in failures:
            print(f"  - {f}")
        return 1
    print("PASS: navigation, hero, Coming Soon, Contact, résumé, 404, keyboard and no-JS at every width")
    return 0


if __name__ == "__main__":
    sys.exit(main())
