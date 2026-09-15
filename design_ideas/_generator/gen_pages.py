#!/usr/bin/env python3
"""Emits the design_ideas mockup pages: index + one page per theme."""
import os, html

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

# ---------------------------------------------------------------- icons ------
def _svg(body, fill=False, w=1.8):
    mode = 'fill="currentColor" stroke="none"' if fill else \
           f'fill="none" stroke="currentColor" stroke-width="{w}" stroke-linecap="round" stroke-linejoin="round"'
    return (f'<svg viewBox="0 0 24 24" width="1em" height="1em" aria-hidden="true" '
            f'style="display:block" {mode}>{body}</svg>')

I = {
 "house":      _svg('<path d="M3.2 11.2 12 4l8.8 7.2"/><path d="M5.4 12.6V19a1 1 0 0 0 1 1h11.2a1 1 0 0 0 1-1v-6.4"/>'),
 "books":      _svg('<rect x="3.3" y="4.5" width="3.6" height="15" rx="1"/><rect x="8.4" y="4.5" width="3.6" height="15" rx="1"/><path d="M14.6 5.6l3.4-.9a1 1 0 0 1 1.2.7l3 11a1 1 0 0 1-.7 1.2l-2.6.7"/>'),
 "search":     _svg('<circle cx="10.8" cy="10.8" r="6.3"/><path d="M15.4 15.4 20.5 20.5"/>'),
 "download":   _svg('<circle cx="12" cy="12" r="8.3"/><path d="M12 8.1v7.4M8.9 12.4 12 15.5l3.1-3.1"/>'),
 "gear":       _svg('<circle cx="12" cy="12" r="3.1"/><path d="M12 2.9v2.4M12 18.7v2.4M21.1 12h-2.4M5.3 12H2.9M18.4 5.6l-1.7 1.7M7.3 16.7l-1.7 1.7M18.4 18.4l-1.7-1.7M7.3 7.3 5.6 5.6"/>'),
 "play":       _svg('<path d="M8.4 5.4v13.2l10.4-6.6z"/>', fill=True),
 "playcirc":   _svg('<path d="M12 2.2A9.8 9.8 0 1 0 21.8 12 9.81 9.81 0 0 0 12 2.2zm-1.5 13.9V7.9l6.3 4.1z"/>', fill=True),
 "pin":        _svg('<path d="M14.6 2.6 21.4 9.4l-2.5 1.1-1.1 3.6-3.1 3.1-6.1-6.1 3.1-3.1 3.6-1.1z"/><path d="M8.6 15.4 3.4 20.6"/>'),
 "sparkles":   _svg('<path d="M12 3.2 13.6 8 18.4 9.6 13.6 11.2 12 16l-1.6-4.8L5.6 9.6 10.4 8z"/><path d="M18.4 15.2l.8 2.2 2.2.8-2.2.8-.8 2.2-.8-2.2-2.2-.8 2.2-.8z"/>'),
 "history":    _svg('<path d="M3.6 12a8.4 8.4 0 1 0 2.5-6"/><path d="M3.3 3.4v3.4h3.4"/><path d="M12 7.7V12l3 1.8"/>'),
 "bookpages":  _svg('<path d="M4.4 4.6h5.1A2.5 2.5 0 0 1 12 7.1v12.3a2.1 2.1 0 0 0-2.1-2.1H4.4z"/><path d="M19.6 4.6h-5.1A2.5 2.5 0 0 0 12 7.1v12.3a2.1 2.1 0 0 1 2.1-2.1h5.5z"/>'),
 "bookmark":   _svg('<path d="M6.4 3.8h11.2a1 1 0 0 1 1 1v15.4L12 15.9l-6.6 4.3V4.8a1 1 0 0 1 1-1z"/>'),
 "ellipsis":   _svg('<circle cx="5.6" cy="12" r="1.6"/><circle cx="12" cy="12" r="1.6"/><circle cx="18.4" cy="12" r="1.6"/>', fill=True),
 "elcirc":     _svg('<circle cx="12" cy="12" r="8.3"/><circle cx="8.2" cy="12" r="1.15" fill="currentColor" stroke="none"/><circle cx="12" cy="12" r="1.15" fill="currentColor" stroke="none"/><circle cx="15.8" cy="12" r="1.15" fill="currentColor" stroke="none"/>'),
 "xmark":      _svg('<path d="M5.6 5.6 18.4 18.4M18.4 5.6 5.6 18.4"/>'),
 "chevR":      _svg('<path d="M9 4.8 16.2 12 9 19.2"/>', w=2.2),
 "chevL":      _svg('<path d="M15 4.8 7.8 12 15 19.2"/>', w=2.2),
 "arrowup":    _svg('<path d="M12 19.4V4.9M6.2 10.7 12 4.9l5.8 5.8"/>'),
 "checkcirc":  _svg('<path d="M12 2.2A9.8 9.8 0 1 0 21.8 12 9.81 9.81 0 0 0 12 2.2zm-1.3 14.3-4-4 1.5-1.5 2.5 2.5 5.4-5.4L17.6 9z"/>', fill=True),
 "circle":     _svg('<circle cx="12" cy="12" r="8.3"/>'),
 "warn":       _svg('<path d="M12 3.4 22 20.1H2z"/><path d="M12 9.4v4.6" stroke="#fff" stroke-width="1.9"/><circle cx="12" cy="16.9" r="1.1" fill="#fff" stroke="none"/>', fill=True),
 "pause":      _svg('<path d="M12 2.2A9.8 9.8 0 1 0 21.8 12 9.81 9.81 0 0 0 12 2.2zM11 16H9V8h2zm4 0h-2V8h2z"/>', fill=True),
 "backward":   _svg('<path d="M18.4 5.6v12.8L8.9 12zM6.6 5.2h-2v13.6h2z"/>', fill=True),
 "forward":    _svg('<path d="M5.6 5.6v12.8L15.1 12zM17.4 5.2h2v13.6h-2z"/>', fill=True),
 "refresh":    _svg('<path d="M20 12a8 8 0 1 1-2.6-5.9"/><path d="M20.4 3.4v4.2h-4.2"/>'),
 "info":       _svg('<circle cx="12" cy="12" r="8.3"/><path d="M12 11v5.3"/><circle cx="12" cy="7.9" r="1.05" fill="currentColor" stroke="none"/>'),
 "palette":    _svg('<path d="M12 3.3c-4.8 0-8.7 3.6-8.7 8.1s3.9 8.1 8.7 8.1c1 0 1.7-.7 1.7-1.6 0-.5-.2-.9-.5-1.2a1.6 1.6 0 0 1 1.2-2.7h2A4.4 4.4 0 0 0 20.7 10c-.5-3.8-4.2-6.7-8.7-6.7z"/><circle cx="7.6" cy="11.2" r="1.15" fill="currentColor" stroke="none"/><circle cx="10.4" cy="7.4" r="1.15" fill="currentColor" stroke="none"/><circle cx="15" cy="7.9" r="1.15" fill="currentColor" stroke="none"/>'),
 "arrowdown":  _svg('<path d="M12 4.6V19M6.2 13.2 12 19l5.8-5.8"/>'),
 "textsize":   _svg('<path d="M3.4 19.4 8.8 5.2l5.4 14.2M5.2 15h7.2M15.6 19.4l3.1-8.2 3.1 8.2M16.6 16.7h4.2"/>'),
 "cloud":      _svg('<path d="M7.4 18.6a4.3 4.3 0 0 1-.3-8.6 5.6 5.6 0 0 1 10.8-1.2 3.9 3.9 0 0 1-.6 9.8z"/>'),
}

def icon(name): return I[name]

# ---------------------------------------------------------------- covers -----
def art(c1, c2, motif):
    base = f"linear-gradient(150deg, {c1} 0%, {c2} 100%)"
    if motif == "rays":
        m = (f"repeating-conic-gradient(from 200deg at 50% 88%, rgba(255,255,255,.30) 0deg 7deg,"
             f" transparent 7deg 16deg)")
        return f"background-image:{m},{base}"
    if motif == "moon":
        m = f"radial-gradient(circle at 64% 27%, rgba(255,255,255,.88) 0 17%, transparent 17.6%)"
        return f"background-image:{m},{base}"
    if motif == "band":
        m = (f"linear-gradient(112deg, transparent 0 36%, rgba(255,255,255,.30) 36% 46%,"
             f" transparent 46% 56%, rgba(0,0,0,.24) 56% 64%, transparent 64%)")
        return f"background-image:{m},{base}"
    if motif == "dots":
        m = ("radial-gradient(circle at center, rgba(0,0,0,.42) 2.1px, transparent 2.3px)")
        return f"background-image:{m},{base};background-size:9px 9px, auto"
    if motif == "arc":
        m = (f"radial-gradient(circle at 50% 122%, rgba(255,255,255,.34) 0 44%, transparent 44.6%),"
             f"radial-gradient(circle at 50% 122%, rgba(0,0,0,.20) 0 62%, transparent 62.5%)")
        return f"background-image:{m},{base}"
    if motif == "grid":
        m = ("repeating-linear-gradient(0deg, rgba(0,0,0,.24) 0 1.5px, transparent 1.5px 13px),"
             "repeating-linear-gradient(90deg, rgba(255,255,255,.18) 0 1.5px, transparent 1.5px 13px)")
        return f"background-image:{m},{base}"
    return f"background-image:{base}"

# title, subtitle, c1, c2, motif, kind
S = {
 "op":   ("One Piece", "Digital Colored · Vol. 2", "#E8481F", "#FFC13B", "rays",  "manga"),
 "sao":  ("Sword Art Online 19", "Moon Cradle",     "#241A63", "#8A6BE0", "moon",  "books"),
 "wnl":  ("We Never Learn", "Vol. 10",              "#FF4E93", "#3FD0E6", "band",  "manga"),
 "ac":   ("Assassination Classroom", "Vol. 12",     "#F2CE00", "#161616", "dots",  "manga"),
 "rdnd": ("Rascal Does Not Dream", "Bunny Girl Senpai", "#0C6D79", "#F5A623", "arc", "books"),
 "fr":   ("Frieren", "Vol. 5",                      "#35754F", "#E7DFC2", "arc",   "manga"),
 "bl":   ("Blue Lock", "Vol. 8",                    "#0A2A84", "#25CDF2", "rays",  "manga"),
 "csm":  ("Chainsaw Man", "Vol. 3",                 "#BF2F19", "#1B1B1B", "band",  "manga"),
 "wha":  ("Witch Hat Atelier", "Vol. 7",            "#472A7D", "#DEB247", "dots",  "manga"),
 "vs":   ("Vinland Saga", "Vol. 4",                 "#374656", "#C4973A", "grid",  "comics"),
 "saga": ("Saga", "Vol. 1",                         "#741C48", "#F0A257", "band",  "comics"),
 "did":  ("Delicious in Dungeon", "Vol. 6",         "#875929", "#EDD696", "arc",   "manga"),
}

def cover(key, w=None, h=None, badge=None, play=False, cls=""):
    t, sub, c1, c2, m, kind = S[key]
    dim = f"width:{w}px;height:{h}px;" if w else ""
    return f"""<div class="cover {cls}" style="{dim}" data-kind="{kind}">
      <div class="art" style="{art(c1,c2,m)}"></div>
      <div class="cap">{html.escape(t)}<span class="vol">{html.escape(sub)}</span></div>
      <div class="rule"></div>
      {f'<div class="badge">{badge}</div>' if badge else ''}
      {f'<div class="play">{icon("play")}</div>' if play else ''}
    </div>"""

def card(key, badge=None, play=False):
    t = S[key][0]
    return f"""<div class="cardcol" data-kind="{S[key][5]}">
      {cover(key, badge=badge, play=play)}
      <div class="t">{html.escape(t)}</div>
    </div>"""

# ---------------------------------------------------------------- chrome -----
def statusbar():
    return ('<div class="statusbar"><span>9:41</span><span class="right">'
            '<span class="bars"><i></i><i></i><i></i><i></i></span>'
            '<svg viewBox="0 0 20 15" width="17" height="13" fill="currentColor" aria-hidden="true">'
            '<path d="M10 12.6 7.4 10a3.7 3.7 0 0 1 5.2 0zM4.6 7.2A7.7 7.7 0 0 1 15.4 7.2l-1.5 1.5a5.6 5.6 0 0 0-7.8 0zM1.8 4.4a11.6 11.6 0 0 1 16.4 0l-1.5 1.5a9.5 9.5 0 0 0-13.4 0z"/></svg>'
            '<span class="batt"></span></span></div>')

def tabbar(active="home", dlbadge=2):
    tabs = [("home","Home","house"),("library","Library","books"),("search","Search","search"),
            ("downloads","Downloads","download"),("settings","Settings","gear")]
    out = []
    for k, label, ico in tabs:
        on = " on" if k == active else ""
        dot = f'<span class="dot">{dlbadge}</span>' if (k=="downloads" and dlbadge) else ""
        out.append(f'<div class="tab{on}"><span class="sym">{icon(ico)}{dot}</span>{label}</div>')
    return f'<div class="tabbar">{"".join(out)}</div><div class="homebar"></div>'

def secheader(title, ico, trail=None):
    tr = f'<span class="trail">{trail}</span>' if trail else ""
    return f'<div class="secheader"><span class="sym">{icon(ico)}</span>{title}{tr}</div>'

# ---------------------------------------------------------------- screens ----
def screen_home():
    cr = "".join(card(k, badge=b, play=True) for k, b in [("op","14"),("sao","2"),("wnl","3")])
    ru = "".join(card(k, badge=b) for k, b in [("fr","5"),("bl",None),("csm","2")])
    hist = "".join(f"""<div class="hrow card"><span class="sym">{icon('bookpages')}</span>
        <div class="body"><div class="a">{a}</div><div class="b">{b}</div></div>
        <div class="t">{t}</div></div>""" for a, b, t in [
        ("One Piece", "Digital Colored Vol. 2 · Page 17", "12 min ago"),
        ("Sword Art Online 19", "Moon Cradle · Page 14", "2 hr ago"),
        ("We Never Learn", "Volume 10 · Page 11", "yesterday")])
    return f"""{statusbar()}<div class="screen"><div class="scroll">
      <div class="navlarge"><h1>Home</h1></div>
      <div style="height:10px"></div>
      <div class="rail">{secheader("Continue Reading","playcirc")}
        <div class="railrow">{cr}</div></div>
      <div class="rail">{secheader("Recently Updated","sparkles")}
        <div class="railrow">{ru}</div></div>
      {secheader("Recent History","history")}
      {hist}
    </div>{tabbar("home")}</div>"""

def screen_library():
    chips = "".join(f'<div class="chip{" on" if on else ""}">{n}</div>'
                    for n, on in [("All Libraries",False),("Manga",True),("Light Novels",False),("Comics",False)])
    grid = "".join(card(k, badge=b) for k, b in
                   [("ac","27"),("sao","2"),("wha",None),("vs","4"),("saga","1"),("did","6")])
    return f"""{statusbar()}<div class="screen"><div class="scroll">
      <div class="seg" style="margin-top:6px"><span class="on">Series</span><span>Collections</span><span>Readlists</span></div>
      <div class="libbar">
        <div class="top"><span class="lbl"><span class="sym">{icon('books')}</span>Kavita Library</span>
          <span class="sel">Manga</span><span class="ref">{icon('refresh')}</span></div>
        <div class="chiprow">{chips}</div>
      </div>
      <div class="grid">{grid}</div>
    </div>{tabbar("library")}</div>"""

def _brow(num, title, meta, act="elcirc", hot=False, pill=None):
    p = f'<span class="pill">{pill}</span>' if pill else ""
    cls = "act hot" if hot else "act"
    return f"""<div class="brow"><div class="num">{num}</div>
      <div class="body"><div class="a">{title}</div>
      <div class="b">{meta}{p}</div></div>
      <span class="{cls}">{icon(act)}</span></div>"""

def screen_series():
    t, sub, c1, c2, m, kind = S["ac"]
    books = (_brow("10","Volume 10","180 pages")
           + _brow("11","Volume 11",'<span>Downloaded</span><span class="dot">·</span><span>172 pages</span>')
           + _brow("12","Volume 12","184 pages", pill="Reading"))
    return f"""{statusbar()}<div class="screen" data-kind="{kind}"><div class="scroll">
      <div class="navinline"><span class="sym">{icon('chevL')}</span>
        <span class="ttl">Assassination Classroom</span>
        <span class="sym">{icon('pin')}</span><span class="sym">{icon('elcirc')}</span></div>
      <div class="hero">
        {cover("ac", 130, 195, cls="poster")}
        <div class="meta"><h2>Assassination Classroom</h2>
          <span class="kv"><span class="sym">{icon('books')}</span>Ongoing</span>
          <span class="kv" style="color:var(--ink-2)">9 of 27 books read</span>
          <div class="bar"><i style="width:33%"></i></div>
          <span class="gen">Action · Comedy · School</span>
        </div>
      </div>
      <div class="summary">A class of misfits is given one year to assassinate their teacher — an
        indestructible creature who happens to be the best teacher any of them has ever had.</div>
      <div class="grouphead">Continue Reading</div>
      <div class="list">{_brow("12","Volume 12",'<span>Page 44 of 184</span>', act="playcirc", hot=True)}</div>
      <div class="grouphead" style="display:flex"><span style="font-weight:600;color:var(--ink);font-size:15px">Books</span>
        <span style="margin-left:auto;color:var(--accent);display:flex;align-items:center;gap:5px">
        <span style="font-size:13px">{icon('arrowup')}</span>Ascending</span></div>
      <div class="list">{books}</div>
    </div>{tabbar("home")}</div>"""

def screen_downloads():
    def d(sym, series, book, pct, state, count, err=None, col=None):
        style = f'style="color:{col}"' if col else ""
        return f"""<div class="r" style="align-items:flex-start">
          <span class="sym" {style}>{icon(sym)}</span>
          <div class="body"><div class="a">{series}</div>
            <div class="b" style="margin-bottom:6px">{book}</div>
            <div class="bar"><i style="width:{pct}%"></i></div>
            <div style="display:flex;font-size:12px;color:var(--ink-2);margin-top:5px">
              <span>{state}</span><span style="margin-left:auto">{count}</span></div>
            {f'<div style="font-size:12px;color:#D9433F;margin-top:4px">{err}</div>' if err else ''}
          </div></div>"""
    rows = (d("checkcirc","One Piece","Digital Colored Vol. 2",100,"Complete","209/209",col="#2E9E58")
          + d("download","Blue Lock","Volume 8",64,"Downloading","87/136")
          + d("pause","Witch Hat Atelier","Volume 7",31,"Paused","58/188")
          + d("warn","Saga","Volume 1",12,"Failed","22/184",
              err="The server closed the connection. Tap to retry.", col="#D9433F"))
    return f"""{statusbar()}<div class="screen grouped" style="background:var(--bg-grouped)"><div class="scroll">
      <div class="navlarge"><h1>Downloads</h1></div>
      <div style="height:12px"></div>
      <div class="grouphead">1.4 GB stored on this device</div>
      <div class="list">{rows}</div>
    </div>{tabbar("downloads")}</div>"""

THEME_TILES = [
    ("Screentone", "#FFFFFF", "#000000", "#DC1C24"),
    ("Spectrum",   "#FBF8FF", "#1A1030", "#F2385A"),
    ("Sumi",       "#000000", "#F2F0EB", "#C9A227"),
    ("Kissa",      "#EDE3CB", "#2C2820", "#1E5A46"),
    ("Clear",      "#FFFFFF", "#000000", "#0B4FD6"),
]

def screen_settings(current):
    tiles = []
    for name, bg, ink, acc in THEME_TILES:
        on = name.lower() == current
        ring = ("box-shadow:0 0 0 2.5px var(--accent), 0 0 0 5px var(--bg);" if on else
                "box-shadow:inset 0 0 0 1px var(--hair);")
        tiles.append(f"""<div style="flex:none;width:62px;text-align:center">
          <div style="height:78px;border-radius:12px;background:{bg};{ring}
               position:relative;overflow:hidden;margin-bottom:7px">
            <div style="position:absolute;left:8px;right:8px;top:9px;height:6px;border-radius:3px;background:{ink};opacity:.85"></div>
            <div style="position:absolute;left:8px;width:22px;top:21px;height:5px;border-radius:3px;background:{ink};opacity:.35"></div>
            <div style="position:absolute;left:8px;right:8px;bottom:9px;height:26px;border-radius:7px;background:{acc}"></div>
          </div>
          <div style="font-size:11px;font-weight:{'600' if on else '400'};
               color:var(--{'ink' if on else 'ink-2'})">{name}</div></div>""")
    servers = f"""<div class="r"><div class="body"><div class="a">Kavita</div>
        <div class="b">Kavita · Home server</div></div>
        <span class="sym" style="color:var(--accent);width:auto">{icon('checkcirc')}</span></div>
      <div class="r"><div class="body"><div class="a">Komga</div>
        <div class="b">Komga · Home server</div></div></div>"""
    return f"""{statusbar()}<div class="screen grouped" style="background:var(--bg-grouped)"><div class="scroll">
      <div class="navlarge"><h1>Settings</h1></div>
      <div style="height:12px"></div>
      <div class="grouphead">Appearance</div>
      <div class="list">
        <div class="r" style="display:block;padding:14px 14px 12px">
          <div style="display:flex;gap:10px;margin-bottom:2px">{''.join(tiles)}</div>
        </div>
        <div class="r"><span class="sym">{icon('palette')}</span>
          <div class="body"><div class="a">Match system appearance</div></div>
          <span style="width:51px;height:31px;border-radius:999px;background:var(--accent);
            position:relative;flex:none"><i style="position:absolute;right:2px;top:2px;width:27px;
            height:27px;border-radius:999px;background:#fff;box-shadow:0 1px 3px rgba(0,0,0,.3)"></i></span></div>
        <div class="r"><span class="sym">{icon('textsize')}</span>
          <div class="body"><div class="a">Reader themes</div></div>
          <span class="val">Follows app</span><span class="chev">{icon('chevR')}</span></div>
      </div>
      <div class="grouphead">Content servers</div>
      <div class="list">{servers}</div>
      <div class="grouphead">Synchronization</div>
      <div class="list">
        <div class="r"><span class="sym">{icon('cloud')}</span>
          <div class="body"><div class="a">iCloud metadata</div></div>
          <span class="val" style="color:#2E9E58">Available</span></div>
        <div class="r"><div class="body"><div class="a">Sync problems</div></div>
          <span class="val">0</span><span class="chev">{icon('chevR')}</span></div>
      </div>
    </div>{tabbar("settings")}</div>"""

def screen_reader():
    page = """<div class="readerpage"><div class="panelgrid">
      <div class="pnl wide"><div class="tone"></div>
        <div class="fig" style="left:8%;bottom:0;width:26%;height:72%;border-radius:40% 40% 0 0"></div>
        <div class="fig" style="left:58%;bottom:0;width:20%;height:52%;border-radius:36% 36% 0 0"></div>
        <div class="bub" style="right:6%;top:10%;width:38%;height:30%"></div></div>
      <div class="pnl"><div class="tone" style="opacity:.28"></div>
        <div class="fig" style="left:22%;bottom:0;width:48%;height:66%;border-radius:44% 44% 0 0"></div></div>
      <div class="pnl">
        <div class="fig" style="left:14%;top:22%;width:70%;height:12%;border-radius:6px"></div>
        <div class="fig" style="left:14%;top:44%;width:52%;height:12%;border-radius:6px"></div>
        <div class="fig" style="left:14%;top:66%;width:62%;height:12%;border-radius:6px"></div></div>
      <div class="pnl wide"><div class="tone" style="opacity:.75"></div>
        <div class="bub" style="left:7%;top:14%;width:34%;height:44%"></div>
        <div class="fig" style="right:8%;bottom:0;width:30%;height:80%;border-radius:38% 38% 0 0"></div></div>
    </div></div>"""
    chrome = f"""<div class="readerchrome">
      <div class="rpanel rtop"><span class="sym">{icon('xmark')}</span>
        <div class="body"><div class="a">One Piece</div>
          <div class="b">Digital Colored Comics Vol. 2</div></div>
        <span class="sym">{icon('bookmark')}</span><span class="sym">{icon('elcirc')}</span></div>
      <div class="rpanel rbot">
        <div class="rslider"><div class="trk"></div><div class="fil" style="width:32%"></div>
          <div class="knb" style="left:calc(32% - 11px)"></div></div>
        <div class="rnav"><span class="sym">{icon('backward')}</span>
          <div class="mid">Page 67 of 209<div class="sub">Right to left</div></div>
          <span class="sym">{icon('forward')}</span></div>
      </div></div>"""
    return f'{statusbar()}<div class="screen" style="position:relative">{page}{chrome}</div>'

SCREENS = {
 "home":      ("Home", "Continue Reading and Recently Updated rails, then recent history rows.", screen_home),
 "library":   ("Library", "Scope picker, library chips, and the adaptive series grid.", screen_library),
 "series":    ("Series detail", "Poster, progress, and the book list with per-book actions.", screen_series),
 "downloads": ("Downloads", "All four download states, including how a failure reads.", screen_downloads),
 "settings":  ("Settings", "Where the theme is chosen. This picker is the proposed UI.", None),
 "reader":    ("Reader", "Chrome stays dark in every theme; only its tint follows the theme.", screen_reader),
}

def frame(theme, which, dest=None, extra=""):
    if which == "settings":
        inner = screen_settings(theme)
    else:
        inner = SCREENS[which][2]()
    d = f' data-dest="{dest or which}"' if dest is not False else ""
    k = ' data-kind="manga"' if which == "series" else ""
    return f'<div class="frame"{d}{k}{extra}>{inner}</div>'
