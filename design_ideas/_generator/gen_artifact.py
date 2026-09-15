#!/usr/bin/env python3
"""Emits a single self-contained mobile-first page of all five theme proposals.

Output is written to the path given as argv[1]. Unlike the desktop gallery this
is one file: no <link>, no navigation between pages, and the device frames scale
to the viewport. Theme attributes are renamed data-tsu / data-tsumode so they
cannot collide with the artifact host's own data-theme stamp on :root.
"""
import os, sys, re, html
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gen_pages import frame, icon, cover, SCREENS
from gen_site import THEMES

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "tsundoku-themes.html")


def component_css():
    """app.css from the device frame down, with the desktop gallery chrome removed."""
    css = open(os.path.join(HERE, "..", "assets", "app.css")).read()
    start = css.index("/* ===========================================================================\n   DEVICE FRAME")
    end = css.index("/* ---- specimen / component demo boxes")
    body = css[start:end]
    # the iPad dock block sits after the demo boxes; keep it
    dock = css[css.index("/* ---- iPad dock"):css.index("/* ---- specimen")]
    return body


def token_css():
    css = open(os.path.join(HERE, "..", "assets", "tokens.css")).read()
    # drop the :root defaults block's font definitions we redeclare, keep the rest
    return css


def rename(css):
    css = css.replace('[data-theme=', '[data-tsu=')
    css = css.replace('[data-mode=', '[data-tsumode=')
    return css


GALLERY = r"""
/* ---------------------------------------------------------------------------
   Page chrome. Deliberately achromatic: the only colour on this page belongs to
   the mockups. Neutrals carry a slight blue-ink bias rather than being pure grey.
   --------------------------------------------------------------------------- */
:root {
  --g-ground: #F4F4F3;
  --g-surface: #FFFFFF;
  --g-sunk: #EAEAE9;
  --g-ink: #141519;
  --g-ink-2: #5A5D64;
  --g-ink-3: #8B8E96;
  --g-rule: #E0E0E2;
  --g-rule-2: #CFCFD3;
  --g-shadow: 0 1px 2px rgba(18,20,26,.05), 0 8px 28px rgba(18,20,26,.07);

  --g-display: "Literata", ui-serif, Georgia, serif;
  --g-body: "Archivo", -apple-system, BlinkMacSystemFont, system-ui, sans-serif;
  --g-mono: ui-monospace, "SF Mono", Menlo, monospace;

  --g-step: 1.5rem;
}
@media (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) {
    --g-ground: #0F1012;
    --g-surface: #17181B;
    --g-sunk: #101114;
    --g-ink: #EDEDEF;
    --g-ink-2: #A0A3AB;
    --g-ink-3: #6E7178;
    --g-rule: #26282D;
    --g-rule-2: #34373D;
    --g-shadow: 0 1px 2px rgba(0,0,0,.5), 0 10px 30px rgba(0,0,0,.45);
  }
}
:root[data-theme="dark"] {
  --g-ground: #0F1012;
  --g-surface: #17181B;
  --g-sunk: #101114;
  --g-ink: #EDEDEF;
  --g-ink-2: #A0A3AB;
  --g-ink-3: #6E7178;
  --g-rule: #26282D;
  --g-rule-2: #34373D;
  --g-shadow: 0 1px 2px rgba(0,0,0,.5), 0 10px 30px rgba(0,0,0,.45);
}

* { box-sizing: border-box; }
html { overflow-x: clip; }
body {
  margin: 0;
  overflow-x: clip;
  max-width: 100vw;
  background: var(--g-ground);
  color: var(--g-ink);
  font-family: var(--g-body);
  font-size: 16px;
  line-height: 1.6;
  -webkit-font-smoothing: antialiased;
  text-rendering: optimizeLegibility;
}
.page { width: 100%; max-width: 720px; margin: 0 auto; padding-inline: 20px; }

h1, h2, h3 { font-family: var(--g-display); font-weight: 600; text-wrap: balance;
  letter-spacing: -.012em; margin: 0; }
p { margin: 0; }
strong { font-weight: 600; color: var(--g-ink); }
code { font-family: var(--g-mono); font-size: .86em; background: var(--g-sunk);
  padding: .12em .38em; border-radius: 4px; color: var(--g-ink-2); }

/* ---- masthead ------------------------------------------------------------ */
.mast { padding-block: 44px 26px; }
.mast .kicker { font-size: 12.5px; letter-spacing: .08em; text-transform: uppercase;
  color: var(--g-ink-3); font-weight: 600; margin-bottom: 14px; }
.mast h1 { font-size: clamp(34px, 9vw, 46px); line-height: 1.08; margin-bottom: 16px; }
.mast .lede { font-size: 17.5px; color: var(--g-ink-2); line-height: 1.55; }

/* ---- sticky jump bar; each chip carries its own theme's real colours ------ */
.jump { position: sticky; top: env(safe-area-inset-top, 0px); z-index: 40;
  background: color-mix(in srgb, var(--g-ground) 88%, transparent);
  -webkit-backdrop-filter: blur(14px); backdrop-filter: blur(14px);
  border-bottom: 1px solid var(--g-rule); margin-bottom: 8px; }
.jump .inner { display: flex; gap: 8px; overflow-x: auto; padding: 10px 20px;
  max-width: 720px; margin: 0 auto; scrollbar-width: none; }
.jump .inner::-webkit-scrollbar { display: none; }
.jump a { flex: none; display: flex; align-items: center; gap: 7px; text-decoration: none;
  color: var(--g-ink); font-size: 13.5px; font-weight: 500; white-space: nowrap;
  padding: 6px 12px 6px 7px; border: 1px solid var(--g-rule-2); border-radius: 999px; }
.jump a:focus-visible { outline: 2px solid var(--g-ink); outline-offset: 2px; }
.jump .sw { display: flex; border-radius: 999px; overflow: hidden; flex: none;
  box-shadow: inset 0 0 0 1px rgba(128,128,128,.28); }
.jump .sw i { width: 7px; height: 18px; display: block; }

/* ---- theme section ------------------------------------------------------- */
.theme { padding-block: 40px 8px; border-top: 1px solid var(--g-rule);
  content-visibility: auto; contain-intrinsic-size: auto 1400px; }
.theme:first-of-type { border-top: none; }
.theme > * + * { margin-top: var(--g-step); }
.theme .head { display: flex; align-items: baseline; gap: 10px; flex-wrap: wrap; }
.theme h2 { font-size: clamp(27px, 7vw, 34px); line-height: 1.12; }
.theme .role { font-size: 13px; font-weight: 600; color: var(--g-ink-3);
  letter-spacing: .05em; text-transform: uppercase; }
.theme .tagline { font-size: 18px; color: var(--g-ink); font-family: var(--g-display);
  font-style: italic; line-height: 1.45; }
.theme .idea { font-size: 16px; color: var(--g-ink-2); line-height: 1.62; }

/* ---- device strip: mirrors the app's own horizontal rails ----------------- */
.strip { margin-inline: -20px; }
.strip .track { display: flex; gap: 14px; overflow-x: auto; scroll-snap-type: x mandatory;
  padding: 4px 20px 10px; scrollbar-width: none; -webkit-overflow-scrolling: touch; }
.strip .track::-webkit-scrollbar { display: none; }
.slide { flex: none; scroll-snap-align: center; width: var(--fw, 393px); }
/* The frame is authored at 393x852 and scaled down. Taking it out of flow means
   its unscaled box never widens the document; .box reserves the scaled size. */
.slide .box { position: relative; width: var(--fw, 393px); height: var(--fh, 852px); }
.slide .frame { position: absolute; top: 0; left: 0;
  transform: scale(var(--fs, 1)); transform-origin: top left; }
.slide .cap { margin-top: 12px; font-size: 13.5px; color: var(--g-ink-3); line-height: 1.45; }
.slide .cap b { display: block; color: var(--g-ink); font-weight: 600; font-size: 14.5px; }
.striphint { font-size: 12.5px; color: var(--g-ink-3); display: flex; align-items: center; gap: 6px; }

/* ---- mockup light/dark switch (switches the mockup, not this page) -------- */
.modesw { display: flex; align-items: center; gap: 10px; flex-wrap: wrap;
  font-size: 13px; color: var(--g-ink-3); }
.modesw .seg { display: inline-flex; background: var(--g-sunk); border-radius: 9px; padding: 2px; }
.modesw button { font: inherit; font-family: var(--g-body); font-size: 13px; font-weight: 500;
  border: 0; background: none; color: var(--g-ink-2); padding: 5px 13px; border-radius: 7px;
  cursor: pointer; }
.modesw button[aria-pressed="true"] { background: var(--g-surface); color: var(--g-ink);
  box-shadow: 0 1px 2px rgba(18,20,26,.14); }
.modesw button:focus-visible { outline: 2px solid var(--g-ink); outline-offset: 1px; }

/* ---- palette ------------------------------------------------------------- */
.pal { display: grid; grid-template-columns: repeat(auto-fill, minmax(96px, 1fr)); gap: 8px; }
.pal div { border-radius: 9px; overflow: hidden; background: var(--g-surface);
  border: 1px solid var(--g-rule); }
.pal span.c { display: block; height: 44px; }
.pal span.m { display: block; padding: 6px 8px 7px; }
.pal span.n { display: block; font-size: 11.5px; color: var(--g-ink-2); line-height: 1.3; }
.pal span.h { display: block; font-family: var(--g-mono); font-size: 10px; color: var(--g-ink-3); }
.palnote { font-size: 13px; color: var(--g-ink-3); margin-top: -10px; }

/* ---- disclosure ---------------------------------------------------------- */
details { border: 1px solid var(--g-rule); border-radius: 12px; background: var(--g-surface); }
details summary { cursor: pointer; padding: 14px 16px; font-size: 14.5px; font-weight: 600;
  list-style: none; display: flex; align-items: center; justify-content: space-between; gap: 10px; }
details summary::-webkit-details-marker { display: none; }
details summary::after { content: "+"; font-family: var(--g-mono); color: var(--g-ink-3);
  font-size: 17px; line-height: 1; }
details[open] summary::after { content: "–"; }
details summary:focus-visible { outline: 2px solid var(--g-ink); outline-offset: -2px; border-radius: 12px; }
details .inner { padding: 0 16px 6px; }
details dl { margin: 0; }
details dt { font-family: var(--g-mono); font-size: 12px; color: var(--g-ink);
  padding-top: 13px; border-top: 1px solid var(--g-rule); }
details dd { margin: 4px 0 13px; font-size: 14px; color: var(--g-ink-2); line-height: 1.5; }

/* ---- closing sections ---------------------------------------------------- */
.close { padding-block: 40px; border-top: 1px solid var(--g-rule); }
.close h2 { font-size: 24px; margin-bottom: 16px; }
.close > p { font-size: 16px; color: var(--g-ink-2); line-height: 1.62; }
.rules { display: grid; gap: 14px; margin-top: 20px; padding: 0; list-style: none; }
.rules li { padding-left: 16px; border-left: 2px solid var(--g-rule-2); font-size: 15px;
  color: var(--g-ink-2); line-height: 1.55; }
.rules li b { color: var(--g-ink); font-weight: 600; }
.qs { counter-reset: q; display: grid; gap: 16px; margin-top: 20px; padding: 0; list-style: none; }
.qs li { display: grid; grid-template-columns: 26px 1fr; gap: 12px; font-size: 15px;
  color: var(--g-ink-2); line-height: 1.55; }
.qs li::before { counter-increment: q; content: counter(q); font-family: var(--g-mono);
  font-size: 12px; color: var(--g-ink-3); border: 1px solid var(--g-rule-2);
  border-radius: 999px; width: 26px; height: 26px; display: grid; place-items: center;
  margin-top: 1px; }
.qs li b { color: var(--g-ink); font-weight: 600; }
footer { padding-block: 30px 56px; font-size: 13px; color: var(--g-ink-3); line-height: 1.6;
  border-top: 1px solid var(--g-rule); }

@media (prefers-reduced-motion: reduce) { * { animation: none !important; transition: none !important; } }
"""

JS = r"""
(function () {
  // Device frames are authored at 393x852. Scale them to whatever width the
  // viewport actually gives the strip, and reserve the scaled box so the
  // surrounding layout stays correct.
  var W = 393, H = 852;
  function fit() {
    var track = document.querySelector('.strip .track');
    if (!track) return;
    var avail = track.clientWidth - 40;           // the track's own side padding
    var s = Math.min(1, Math.max(0.3, avail / W));
    var r = document.documentElement.style;
    r.setProperty('--fs', s);
    r.setProperty('--fw', (W * s) + 'px');
    r.setProperty('--fh', (H * s) + 'px');
  }
  fit();
  window.addEventListener('resize', fit, { passive: true });
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(fit);

  // Each theme section switches its own mockups between appearances. This is
  // the mockup's appearance, not the page's.
  document.querySelectorAll('[data-modesw]').forEach(function (bar) {
    var target = document.getElementById(bar.getAttribute('data-modesw'));
    if (!target) return;
    bar.querySelectorAll('button').forEach(function (b) {
      b.addEventListener('click', function () {
        target.setAttribute('data-tsumode', b.dataset.m);
        bar.querySelectorAll('button').forEach(function (o) {
          o.setAttribute('aria-pressed', String(o === b));
        });
      });
    });
  });
})();
"""

SCREEN_ORDER = ["home", "library", "series", "downloads", "settings", "reader"]

CHIPS = {
  "screentone": ["#FFFFFF", "#000000", "#DC1C24"],
  "spectrum":   ["#F2385A", "#7C3AED", "#009C8C"],
  "sumi":       ["#000000", "#C9A227", "#F2F0EB"],
  "kissa":      ["#EDE3CB", "#1E5A46", "#2C2820"],
  "clear":      ["#FFFFFF", "#0B4FD6", "#B00020"],
}

ROLE = {"screentone": "Light", "spectrum": "Colorful", "sumi": "True black",
        "kissa": "Warm", "clear": "High contrast"}


def strip(slug, mode, keys, sect_id):
    slides = []
    for k in keys:
        label, cap, _ = SCREENS[k]
        slides.append(
            f'<div class="slide"><div class="box">{frame(slug, k)}</div>'
            f'<div class="cap"><b>{label}</b>{html.escape(cap)}</div></div>')
    return (f'<div class="strip"><div class="track" id="{sect_id}" '
            f'data-tsu="{slug}" data-tsumode="{mode}">{"".join(slides)}</div></div>')


def palette(pal):
    out = []
    for name, val, label in pal:
        out.append(f'<div><span class="c" style="background:{val}"></span>'
                   f'<span class="m"><span class="n">{label}</span>'
                   f'<span class="h">{val}</span></span></div>')
    return f'<div class="pal">{"".join(out)}</div>'


def theme_section(t):
    slug = t["slug"]
    sid = "s-" + slug
    both = t["modes"] == "both"
    mode = t["default_mode"]

    sw = ""
    if both:
        sw = (f'<div class="modesw" data-modesw="{sid}">'
              f'<span class="seg">'
              f'<button type="button" data-m="light" aria-pressed="{str(mode=="light").lower()}">Light</button>'
              f'<button type="button" data-m="dark" aria-pressed="{str(mode=="dark").lower()}">Dark</button>'
              f'</span><span>Both appearances ship.</span></div>')
    else:
        sw = ('<div class="modesw"><span>Dark only — the theme is defined by its '
              'true-black ground, so it does not invert.</span></div>')

    pal = palette(t["pal"])
    if t.get("pal_dark"):
        pal += '<p class="palnote">Dark appearance</p>' + palette(t["pal_dark"])

    rows = "".join(f"<dt>{html.escape(a)}</dt><dd>{html.escape(b)}</dd>" for a, b in t["impl"])

    return f"""
<section class="theme" id="{slug}">
  <div class="head"><h2>{t['name']}</h2><span class="role">{ROLE[slug]}</span></div>
  <p class="tagline">{html.escape(t['tagline'])}</p>
  <p class="idea">{html.escape(t['idea'])}</p>
  {sw}
  {strip(slug, mode, SCREEN_ORDER, sid)}
  <p class="striphint">Swipe for {len(SCREEN_ORDER)} screens</p>
  {pal}
  <p class="idea"><strong>Type.</strong> {html.escape(t['type_note'])}</p>
  <p class="idea"><strong>Geometry.</strong> {html.escape(t['geom'])}</p>
  <details><summary>What changes in code</summary><div class="inner"><dl>{rows}</dl></div></details>
</section>"""


def build():
    jump = "".join(
        f'<a href="#{t["slug"]}"><span class="sw">'
        + "".join(f'<i style="background:{c}"></i>' for c in CHIPS[t["slug"]])
        + f'</span>{t["name"]}</a>' for t in THEMES)

    sections = "".join(theme_section(t) for t in THEMES)

    css = rename(token_css()) + rename(component_css()) + GALLERY

    return f"""<title>Five Themes for Tsundoku</title>
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Archivo:wght@400;500;600&family=Literata:ital,opsz,wght@0,7..72,500;0,7..72,600;1,7..72,400&display=swap">
<style>{css}</style>

<header class="page mast">
  <p class="kicker">Design proposal</p>
  <h1>Five themes for Tsundoku</h1>
  <p class="lede">Tsundoku shows other people's artwork. Everything the app draws is a frame around a
  cover, so a theme is really one decision: what should the frame do about the picture inside it?
  Each of these five answers that differently.</p>
</header>

<nav class="jump" aria-label="Jump to a theme"><div class="inner">{jump}</div></nav>

<div class="page">
  <section class="close" style="border-top:none;padding-top:26px">
    <p>The app ships one look today — system light and dark with a fixed periwinkle accent
    (<code>#466AFA</code>) and <code>.regularMaterial</code> surfaces. These proposals keep the
    structure exactly as built: the same screens, the same custom iPad dock, the same reader. What
    changes is the token set behind <code>DesignSystem.swift</code>. Every screen below is rendered
    from the same markup with only that token block swapped — which is the point, and also how it
    would be built.</p>
  </section>

  {sections}

  <section class="close">
    <h2>What they share</h2>
    <p>Three rules hold across the set, because they come from decisions already in the codebase
    rather than from taste.</p>
    <ul class="rules">
      <li><b>Reader chrome stays dark.</b> <code>AGENTS.md</code> fixes this: the panels float over
        page artwork of unknown brightness, so they stay opaque near-black in every theme. Only the
        tint inside them — the scrubber fill, the active bookmark — follows the theme.</li>
      <li><b>Page content stays neutral.</b> A theme never colours a manga page or an EPUB body. The
        reader keeps its own Dark, Black, Light and Sepia page themes; an app theme only proposes
        which to pair with by default.</li>
      <li><b>Covers keep the 2:3 crop.</b> <code>SeriesCardMetrics.coverAspectRatio</code> is
        unchanged. Themes vary the corner radius and what sits on top of a cover, never its
        silhouette.</li>
    </ul>
  </section>

  <section class="close">
    <h2>Open questions</h2>
    <p>Three calls I'd want from you before any of this gets built.</p>
    <ol class="qs">
      <li><span><b>Does the default change?</b> Every mockup assumes the current blue stays available
        as an unchanged sixth option, so an existing install sees nothing different until it opts
        in.</span></li>
      <li><span><b>Are alternate app icons in scope?</b> Themes are more convincing with matching
        icons via <code>setAlternateIconName</code>. Not included here.</span></li>
      <li><span><b>Should an app theme set the EPUB page theme, or only suggest it?</b> The pairings
        above assume suggest, and let the reader's own setting win once touched — <code>AGENTS.md</code>
        is firm that reader settings persist, so silently overwriting a saved theme would break
        that.</span></li>
    </ol>
  </section>

  <footer>
    <p>Mockups only — no app code has been changed. Cover artwork is generated placeholder art; the
    series names come from the real library so the screens read at true density. The full set,
    including a desktop gallery and the implementation spec, is in <code>design_ideas/</code>.</p>
  </footer>
</div>

<script>{JS}</script>
"""


out = os.path.abspath(OUT)
with open(out, "w", encoding="ascii", errors="xmlcharrefreplace") as f:
    f.write(build())
print("wrote", out, os.path.getsize(out), "bytes")
