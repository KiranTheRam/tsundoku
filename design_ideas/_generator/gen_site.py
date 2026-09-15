#!/usr/bin/env python3
import os, html, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gen_pages import (ROOT, frame, SCREENS, icon, cover, card, screen_settings,
                       THEME_TILES, statusbar, tabbar)

THEMES = [
 dict(slug="screentone", name="Screentone", sub="Light",
   tagline="Manga print: white stock, true black ink, halftone.",
   idea=("Every manga page in the library was printed as black ink on white paper with screentone "
         "for everything in between. Screentone makes that the app's own material. Covers sit on the "
         "page under a hard 3px registration shadow — no blur, the way a misregistered print looks. "
         "Progress bars and loading placeholders fill with halftone dots instead of solid colour, "
         "and an unread count is a black printer's mark rather than a coloured notification."),
   modes="both", default_mode="light",
   pal=[("bg","#FFFFFF","Page"),("bg-grouped","#F1F1EC","Grouped"),("ink","#000000","Ink"),
        ("ink-2","#4B4B4B","Ink 60%"),("accent","#DC1C24","Accent"),("hair","rgba(0,0,0,.18)","Rule")],
   pal_dark=[("bg","#101010","Page"),("bg-grouped","#070707","Grouped"),("ink","#F5F5F0","Ink"),
        ("ink-2","#A9A9A3","Ink 60%"),("accent","#FF3B41","Accent"),("hair","rgba(255,255,255,.20)","Rule")],
   type_note=("SF Pro at weight 800 with −0.025em tracking for every display header — the tight, heavy "
              "setting of a volume logo. Body text stays at the system default so long summaries "
              "remain comfortable."),
   geom="Radii tighten to 8 / 10 / 14pt. Nothing is blurred; separation comes from a 1px black rule "
        "and the offset shadow.",
   impl=[("cardCornerRadius","12 → 8"),
         ("cardShadow()","Replace the blurred shadow with an offset hard shadow: radius 0, x 3, y 3, colour .primary at 88%."),
         ("cardSurface()","Swap .regularMaterial for a solid Color(bg); keep the hairline but raise it to 18%."),
         ("displayHeader()","Drop .fontDesign(.rounded); use .font(.title2.weight(.heavy)).tracking(-0.8)."),
         ("SeriesCard badge","background(.tint) → background(theme.badge) — black fill, white number."),
         ("ProgressView","Custom ProgressViewStyle filling with a halftone Canvas pattern."),
         ("LoadingStates.swift","Redacted skeletons take the halftone fill instead of a flat grey."),]),

 dict(slug="spectrum", name="Spectrum", sub="Colorful",
   tagline="Hue is information, never decoration.",
   idea=("A colourful theme earns its colour by meaning something. Here hue answers two questions at "
         "a glance: where am I, and what am I looking at. Each destination owns a hue — Home coral, "
         "Library violet, Search amber, Downloads teal, Settings slate — and the tint of every control "
         "on screen follows it, so the tab bar, section symbols and buttons all shift together as you "
         "move. Inside a series the tint switches again to the content kind: magenta for manga, amber "
         "for comics, violet for books. The unread badge takes that same kind hue, so a shelf of mixed "
         "content reads as a shelf of mixed content."),
   modes="both", default_mode="light",
   pal=[("bg","#FBF8FF","Page"),("surface","#FFFFFF","Card"),("ink","#1A1030","Ink"),
        ("dest-home","#F2385A","Home"),("dest-library","#7C3AED","Library"),
        ("dest-downloads","#009C8C","Downloads"),("kind-manga","#E5187A","Manga"),
        ("kind-comics","#D96A00","Comics"),("kind-books","#6D3BEF","Books")],
   pal_dark=[("bg","#120E1C","Page"),("surface","#1E1830","Card"),("ink","#F3EEFF","Ink"),
        ("dest-home","#FF6B7C","Home"),("dest-library","#A78BFA","Library"),
        ("dest-downloads","#2DD4BF","Downloads"),("kind-manga","#FF4FA3","Manga"),
        ("kind-comics","#FFA033","Comics"),("kind-books","#A78BFA","Books")],
   type_note=("SF Rounded at weight 800 for display headers — the app already uses .rounded in "
              "displayHeader(), and this theme leans into it rather than fighting the friendliness."),
   geom="The most generous geometry of the set: 16 / 20 / 26pt radii, and rails breathe at 30pt.",
   impl=[("Color.accent","Becomes a computed property on the environment theme, keyed by the active "
                         "AppDestination — the tab selection already drives this in RootView."),
         ("AppDestination","Gains `var hue: Color`. The custom iPad dock in RootView.swift already "
                           "colours its active pill with Color.accentColor, so it inherits this free."),
         ("libraryContentType","Series.libraryContentType (.manga/.comics/.books) already exists and "
                               "maps straight onto the kind hues — no new model data."),
         ("SeriesCard badge","background(.tint) → background(series.kindHue)."),
         ("tint at app root","TsundokuApp.swift's .tint(Color(.accent)) moves down to each Tab so the "
                             "hue can vary per destination.")]),

 dict(slug="sumi", name="Sumi", sub="True black",
   tagline="The chrome holds no colour, so the artwork holds all of it.",
   idea=("Named for sumi ink. Every other theme decides what colour the app should be; this one "
         "decides the app should have none. The ground is true #000000 — pixels are off on OLED, and a "
         "cover appears to float with nothing around it. Text is a warm paper white rather than pure "
         "white so it reads as ink on a page instead of a backlit panel. A single brass hairline marks "
         "the one thing that is currently active, and that is the entire accent budget: unread counts "
         "are outlined rather than filled, and there are no shadows at all, because a shadow on true "
         "black is invisible. Spacing does the work shadows normally do."),
   modes="dark", default_mode="dark",
   pal=[("bg","#000000","Ground"),("surface","#0C0C0C","Card"),("surface-2","#151515","Raised"),
        ("ink","#F2F0EB","Paper white"),("ink-2","#98948C","Secondary"),("accent","#C9A227","Brass")],
   pal_dark=None,
   type_note=("SF Pro at weight 300 with a touch of positive tracking. On true black, heavy type "
              "blooms and closes up; a light weight at a larger size stays crisp and quiet."),
   geom="Radii 10 / 14 / 20pt, no shadow anywhere, and the largest rail spacing in the set (36pt). "
        "Covers get a 1px warm hairline so a dark cover cannot bleed into the ground.",
   impl=[("cardShadow() / floatingSurface()","Shadow opacity goes to zero; the hairline carries all "
                                             "separation. Keep the modifiers so call sites are untouched."),
         ("cardSurface()","Material → solid Color(#0C0C0C). Material over true black produces a grey "
                          "haze that defeats the point."),
         ("displayHeader()","font(.title2.weight(.light)).tracking(0.3), no .rounded."),
         ("SeriesCard badge","Outline style: Capsule().stroke(theme.accent) with accent-coloured text."),
         ("Dark-only","The theme forces .preferredColorScheme(.dark); the picker shows it as a "
                       "dark-only option rather than letting it invert.")]),

 dict(slug="kissa", name="Kissa", sub="Warm",
   tagline="A Shōwa coffee house: tan stock, brown ink, deep matcha.",
   idea=("Built for the long session rather than for browsing. A kissaten interior is where the "
         "palette comes from — aged paper, dark wood, and the deep green of the vinyl booths — so the "
         "ground is a genuinely tan stock rather than a barely-off-white, the ink is a warm brown-black, "
         "and the accent is a deep matcha green. The green matters: warm-on-warm is the obvious move "
         "and it makes everything muddy, so the one interactive colour is the one cool thing on screen "
         "and it never gets lost. Display headers are set in New York, the serif the EPUB reader "
         "already offers, so picking up the app and opening a book feel continuous."),
   modes="both", default_mode="light",
   pal=[("bg","#EDE3CB","Stock"),("bg-grouped","#E3D7B9","Grouped"),("surface","#F6EFDD","Card"),
        ("ink","#2C2820","Ink"),("ink-2","#6A6152","Secondary"),("accent","#1E5A46","Matcha")],
   pal_dark=[("bg","#1B1712","Night"),("bg-grouped","#13100C","Grouped"),("surface","#262119","Card"),
        ("ink","#F0E2C4","Ink"),("ink-2","#AFA189","Secondary"),("accent","#6FBF9B","Matcha")],
   type_note=("Two families, clearly distinct: New York at weight 600 for display headers, SF Pro for "
              "everything else. Serif headers over a sans body is the setting of a book's running "
              "heads, which is exactly what a section header is."),
   geom="The squarest geometry of the set — 6 / 10 / 16pt — because a book block has corners. "
        "Shadows are warm brown rather than neutral black.",
   impl=[("displayHeader()","fontDesign(.rounded) → .serif, weight .semibold. The EPUB reader already "
                            "ships New York as EPUBFontFamily.serif."),
         ("cardCornerRadius","12 → 6."),
         ("cardShadow()","Colour changes from .black to a warm brown at 24%."),
         ("Reader handoff","The EPUB reader's existing .sepia page theme becomes the paired default "
                           "when this app theme is active, so chrome and page agree."),
         ("Contrast","#2C2820 on #EDE3CB is 11.4:1; the matcha accent on stock is 6.2:1 — both clear AA "
                      "for body text and AAA for large.")]),

 dict(slug="clear", name="Clear", sub="High contrast",
   tagline="The legibility floor: no blur, no translucency, no shadow.",
   idea=("Not a mood — a floor. Everything in the app is a solid fill inside a 2px border, text sits at "
         "or above AAA contrast, the base size steps from 15 to 17pt and every target grows from 44 to "
         "52pt. This is the theme that is honest about the fact that the app's default material "
         "language, built on .regularMaterial, samples whatever is behind it — which over cover art can "
         "land anywhere. Removing the material removes the variable. It also gives the app a correct "
         "answer for Reduce Transparency and Increase Contrast instead of a translucent surface with "
         "the blur switched off."),
   modes="both", default_mode="light",
   pal=[("bg","#FFFFFF","Ground"),("bg-grouped","#E9E9EB","Grouped"),("ink","#000000","Ink"),
        ("ink-2","#2B2B2B","Secondary"),("accent","#0B4FD6","Accent"),("badge-bg","#B00020","Unread")],
   pal_dark=[("bg","#000000","Ground"),("bg-grouped","#0A0A0A","Grouped"),("ink","#FFFFFF","Ink"),
        ("ink-2","#E2E2E2","Secondary"),("accent","#7EA8FF","Accent"),("badge-bg","#FF6B7E","Unread")],
   type_note="SF Pro at weight 700 for headers, body stepped up to 17pt. No decorative weight below 400.",
   geom="Radii 10 / 12 / 16pt with a 2px border on every surface. Targets 52pt.",
   impl=[("cardSurface() / floatingSurface()","Material → solid Color(surface); lineWidth 1 → 2; "
                                              "hairline opacity .08 → .58."),
         ("Shadows","cardShadowOpacity and floatingShadowOpacity go to 0 — the border replaces them."),
         ("Tap targets","The 44pt frames in SeriesDetailView and the readers become a "
                        "theme.minTarget token so this theme can raise them to 52."),
         ("accessibilityReduceTransparency","When the system flag is on, any theme falls back to this "
                                            "theme's solid-fill surfaces rather than a blurless material."),
         ("Contrast","#0B4FD6 on white is 6.9:1; #B00020 on white is 8.3:1. Secondary text at #2B2B2B "
                      "is 14.9:1 — AAA at every size.")]),
]

HEAD = """<!doctype html><html lang="en" data-theme="{slug}" data-mode="{mode}"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<link rel="stylesheet" href="{base}assets/tokens.css">
<link rel="stylesheet" href="{base}assets/app.css">
</head><body>"""

def swatches(pal):
    out = []
    for name, val, label in pal:
        out.append(f"""<div class="sw"><span class="chip" style="background:{val}"></span>
          <span class="meta"><span class="nm">{label}</span>
          <span class="hx">{val}</span></span></div>""")
    return f'<div class="palette">{"".join(out)}</div>'

def theme_page(t):
    slug, name = t["slug"], t["name"]
    both = t["modes"] == "both"
    toggle = ""
    if both:
        toggle = """<div class="modebar">
          <button data-m="light" aria-pressed="true">Light</button>
          <button data-m="dark" aria-pressed="false">Dark</button>
          <span class="hint">Both appearances ship; the picker has a “Match system appearance” switch.</span>
        </div>"""
    else:
        toggle = ('<div class="modebar"><span class="hint">Dark only — this theme is defined by its '
                  'true-black ground, so it does not invert.</span></div>')

    shots = []
    for key in ["home", "library", "series", "downloads", "settings", "reader"]:
        label, cap, _ = SCREENS[key]
        shots.append(f"""<div class="shot">{frame(slug, key)}
          <div class="cap"><b>{label}</b>{cap}</div></div>""")

    # components
    comps = f"""
    <div class="demo comps">
      <div class="chip on">Manga</div><div class="chip">Light Novels</div>
      <div style="position:relative;width:96px;height:144px">{cover('bl', 96, 144, badge='12')}</div>
      <div style="width:150px"><div class="bar"><i style="width:44%"></i></div>
        <div style="font-size:12px;color:var(--ink-2);margin-top:6px">Page 92 of 209</div></div>
      <div class="float toast"><span class="sym">{icon('checkcirc')}</span>
        <div><div class="a">Progress saved to Kavita</div><div class="b">Page 67</div></div></div>
      <div class="skel"><div class="b1"></div><div class="b2"></div><div class="b3"></div></div>
    </div>
    <div class="demo" style="padding:0"><div class="dockwrap">
      <div class="dock">
        <div class="d on"><span class="sym">{icon('house')}</span>Home</div>
        <div class="d"><span class="sym">{icon('books')}</span>Library</div>
        <div class="d"><span class="sym">{icon('download')}</span>Downloads</div>
        <div class="d"><span class="sym">{icon('gear')}</span>Settings</div>
        <div class="sep"></div>
        <div class="sc on">Series</div><div class="sc">Collections</div><div class="sc">Readlists</div>
        <div class="sep"></div>
        <div class="srch">{icon('search')}</div>
      </div></div></div>"""

    spec = f"""<div class="demo specimen">
      <p class="d1">Assassination Classroom</p>
      <p class="d2">Continue Reading</p>
      <p class="bd">A class of misfits is given one year to assassinate their teacher — an
        indestructible creature who happens to be the best teacher any of them has ever had.</p>
      <p class="sc">9 of 27 books read · Ongoing</p>
      <div class="rule"></div>
      <p class="tf">{html.escape(t['type_note'])}</p>
    </div>"""

    rows = "".join(f"<tr><td>{html.escape(a)}</td><td>{html.escape(b)}</td></tr>" for a, b in t["impl"])

    pal_block = swatches(t["pal"])
    if t.get("pal_dark"):
        pal_block += ('<p class="note" style="margin:22px 0 10px">Dark appearance</p>'
                      + swatches(t["pal_dark"]))

    return (HEAD.format(slug=slug, mode=t["default_mode"], base="../",
                        title=f"{name} — Tsundoku theme") + f"""
<div class="wrap">
  <a class="back" href="../index.html">← All themes</a>
  <div class="gal-head">
    <h1>{name}</h1>
    <p class="lede">{html.escape(t['tagline'])}</p>
  </div>

  <h2 class="sec">The idea</h2>
  <p class="note">{html.escape(t['idea'])}</p>

  <h2 class="sec">Screens</h2>
  {toggle}
  <div class="screens">{''.join(shots)}</div>

  <h2 class="sec">Palette</h2>
  {pal_block}

  <h2 class="sec">Type</h2>
  {spec}

  <h2 class="sec">Components</h2>
  <p class="note" style="margin-bottom:16px">Chips, unread badge, progress, the sync toast, a loading
  placeholder, and the custom iPad dock from <code>RootView.swift</code>.</p>
  {comps}

  <h2 class="sec">Geometry</h2>
  <p class="note">{html.escape(t['geom'])}</p>

  <h2 class="sec">What changes in code</h2>
  <table class="impl"><tr><th>Site</th><th>Change</th></tr>{rows}</table>
</div>
<script>
(function(){{
  var bs = document.querySelectorAll('.modebar button');
  bs.forEach(function(b){{
    b.addEventListener('click', function(){{
      document.documentElement.dataset.mode = b.dataset.m;
      bs.forEach(function(o){{ o.setAttribute('aria-pressed', String(o === b)); }});
    }});
  }});
}})();
</script>
</body></html>""")


def index_page():
    cards = []
    CHIPS = {
      "screentone": ["#FFFFFF", "#000000", "#DC1C24", "#F1F1EC", "#4B4B4B"],
      "spectrum":   ["#F2385A", "#7C3AED", "#009C8C", "#D96A00", "#FBF8FF"],
      "sumi":       ["#000000", "#C9A227", "#F2F0EB", "#151515", "#98948C"],
      "kissa":      ["#EDE3CB", "#1E5A46", "#2C2820", "#F6EFDD", "#6A6152"],
      "clear":      ["#FFFFFF", "#000000", "#0B4FD6", "#B00020", "#E9E9EB"],
    }
    for t in THEMES:
        chips = "".join(f'<i style="background:{v}"></i>' for v in CHIPS[t["slug"]])
        tag = "Light" if t["default_mode"] == "light" else "Dark"
        if t["modes"] == "both":
            tag = "Light + dark"
        cards.append(f"""<a class="tcard" href="themes/{t['slug']}.html">
          <h3>{t['name']}</h3>
          <p>{html.escape(t['tagline'])}</p>
          <div class="chips">{chips}</div>
          <div style="margin-top:12px"><span class="tag">{tag}</span></div>
        </a>""")

    # side-by-side Home comparison, scaled
    sc = 0.46
    comp = []
    for t in THEMES:
        comp.append(f"""<div class="shot">
          <div style="width:{int(393*sc)}px;height:{int(852*sc)}px;overflow:visible">
            <div class="scaled" style="transform:scale({sc})"
                 data-theme="{t['slug']}" data-mode="{t['default_mode']}">
              {frame(t['slug'], 'home')}
            </div></div>
          <div class="cap" style="max-width:{int(393*sc)}px;margin-top:22px">
            <b>{t['name']}</b>{t['sub']}</div></div>""")

    sc2 = 0.46
    comp2 = []
    for t in THEMES:
        comp2.append(f"""<div class="shot">
          <div style="width:{int(393*sc2)}px;height:{int(852*sc2)}px;overflow:visible">
            <div class="scaled" style="transform:scale({sc2})"
                 data-theme="{t['slug']}" data-mode="{t['default_mode']}">
              {frame(t['slug'], 'library')}
            </div></div>
          <div class="cap" style="max-width:{int(393*sc2)}px;margin-top:22px">
            <b>{t['name']}</b></div></div>""")

    return (HEAD.format(slug="screentone", mode="light", base="",
                        title="Tsundoku — theme proposals") + f"""
<div class="wrap">
  <div class="gal-head">
    <h1>Five themes for Tsundoku</h1>
    <p class="lede">Tsundoku shows other people's artwork. Everything the app draws is a frame around
    a cover, so a theme is really one decision: what should the frame do about the picture inside it?
    Each of these five answers that differently.</p>
  </div>

  <p class="note">The app ships one look today — system light/dark with a fixed periwinkle accent
  (<code>#466AFA</code>) and <code>.regularMaterial</code> surfaces. These proposals keep the existing
  structure exactly as built: the same screens, the same custom iPad dock, the same reader.
  What changes is the token set behind
  <code>DesignSystem.swift</code>. Every screen below is rendered from the same markup, with only the
  token block swapped — which is the point, and also how it would be built.</p>

  <h2 class="sec">The set</h2>
  <div class="themecards">{''.join(cards)}</div>

  <h2 class="sec">Home, all five</h2>
  <div class="screens">{''.join(comp)}</div>

  <h2 class="sec">Library, all five</h2>
  <div class="screens">{''.join(comp2)}</div>

  <h2 class="sec">What they share</h2>
  <p class="note">Three rules hold across the set, because they come from decisions already made in
  the codebase rather than from taste.</p>
  <ul class="note" style="line-height:1.75">
    <li><strong>Reader chrome stays dark.</strong> <code>AGENTS.md</code> fixes this: the panels float
      over page artwork of unknown brightness, so they stay opaque near-black in every theme. Only the
      tint inside them — the scrubber fill, the active bookmark — follows the theme.</li>
    <li><strong>Page content stays neutral.</strong> A theme never colours a manga page or an EPUB body.
      The EPUB reader keeps its own Dark / Black / Light / Sepia page themes; an app theme only proposes
      which of those to pair with by default.</li>
    <li><strong>Covers keep the 2:3 crop.</strong> <code>SeriesCardMetrics.coverAspectRatio</code> is
      unchanged. Themes vary the corner radius and what sits on top of a cover, never its silhouette.</li>
  </ul>

  <h2 class="sec">How to read these files</h2>
  <p class="note">Open <code>index.html</code> in a browser and click into a theme. On macOS the
  mockups resolve to the real iOS typefaces — SF Pro, SF Rounded and New York — so the type is
  accurate rather than approximated. Cover artwork is generated placeholder art; the series names are
  from the real library so the screens read at true density.
  <a href="SPEC.md">SPEC.md</a> has the implementation notes in one place.</p>
</div>
</body></html>""")


os.makedirs(os.path.join(ROOT, "themes"), exist_ok=True)
for t in THEMES:
    p = os.path.join(ROOT, "themes", t["slug"] + ".html")
    with open(p, "w") as f:
        f.write(theme_page(t))
    print("wrote", p)
with open(os.path.join(ROOT, "index.html"), "w") as f:
    f.write(index_page())
print("wrote index.html")
