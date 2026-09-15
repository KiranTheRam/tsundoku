#!/usr/bin/env python3
"""Emits design_ideas/assets/tokens.css — the per-theme token contract."""
import os

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

BASE = """/* ---------------------------------------------------------------------------
   tokens.css — the theme contract.

   Every value below has a counterpart in Tsundoku/UI/Shared/DesignSystem.swift
   (see ../SPEC.md for the mapping). A theme is nothing but one block of these
   custom properties; no component stylesheet knows a theme name.
   --------------------------------------------------------------------------- */

:root {
  /* Typefaces resolve to the real iOS faces when viewed on macOS. */
  --font-body: -apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif;
  --font-rounded: ui-rounded, "SF Pro Rounded", -apple-system, system-ui, sans-serif;
  --font-serif: ui-serif, "New York", Charter, Georgia, serif;
  --font-mono: ui-monospace, "SF Mono", Menlo, monospace;

  /* Defaults a theme may override. */
  --font-display: var(--font-body);
  --display-weight: 700;
  --display-track: -0.01em;
  --fs-base: 15px;
  --tap: 44px;
  --border-w: 1px;
  --tex: none;
  --tex-size: auto;
  --rail-gap: 28px;
  --badge-style: solid;
}

/* ===========================================================================
   SCREENTONE — light. Manga print: white stock, true black ink, halftone.
   =========================================================================== */
[data-theme="screentone"] {
  --bg: #FFFFFF;
  --bg-grouped: #F1F1EC;
  --surface: #FFFFFF;
  --surface-2: #FFFFFF;
  --hair: rgba(0,0,0,.18);
  --ink: #000000;
  --ink-2: #4B4B4B;
  --ink-3: #8C8C8C;
  --accent: #DC1C24;
  --accent-ink: #FFFFFF;
  --accent-soft: rgba(220,28,36,.10);
  --badge-bg: #000000;
  --badge-ink: #FFFFFF;
  --progress: #000000;
  --progress-track: rgba(0,0,0,.14);
  --r-card: 8px;
  --r-panel: 10px;
  --r-dock: 14px;
  --shadow-card: 4px 4px 0 #000000;
  --shadow-float: 4px 4px 0 #000000;
  --display-weight: 800;
  --display-track: -0.025em;
  --tex: radial-gradient(circle at center, rgba(0,0,0,.34) 1.1px, transparent 1.3px);
  --tex-size: 6px 6px;
  --rail-gap: 26px;
}
[data-theme="screentone"][data-mode="dark"] {
  --bg: #101010;
  --bg-grouped: #070707;
  --surface: #181818;
  --surface-2: #1F1F1F;
  --hair: rgba(255,255,255,.20);
  --ink: #F5F5F0;
  --ink-2: #A9A9A3;
  --ink-3: #6E6E69;
  --accent: #FF3B41;
  --accent-ink: #14100F;
  --accent-soft: rgba(255,59,65,.16);
  --badge-bg: #F5F5F0;
  --badge-ink: #101010;
  --progress: #F5F5F0;
  --progress-track: rgba(255,255,255,.16);
  --shadow-card: 4px 4px 0 #F5F5F0;
  --shadow-float: 4px 4px 0 #F5F5F0;
  --tex: radial-gradient(circle at center, rgba(245,245,240,.30) 1.1px, transparent 1.3px);
}

/* ===========================================================================
   SPECTRUM — colorful. Hue is information: it names the destination you are
   in and the kind of thing you are looking at.
   =========================================================================== */
[data-theme="spectrum"] {
  --bg: #FBF8FF;
  --bg-grouped: #F2ECFB;
  --surface: #FFFFFF;
  --surface-2: #FFFFFF;
  --hair: rgba(38,14,74,.10);
  --ink: #1A1030;
  --ink-2: #5D5478;
  --ink-3: #928AA8;
  --accent: #F2385A;
  --accent-ink: #FFFFFF;
  --accent-soft: rgba(242,56,90,.12);
  --badge-bg: #E5187A;
  --badge-ink: #FFFFFF;
  --progress: var(--accent);
  --progress-track: rgba(38,14,74,.12);
  --r-card: 16px;
  --r-panel: 20px;
  --r-dock: 26px;
  --shadow-card: 0 6px 18px rgba(60,20,120,.16);
  --shadow-float: 0 10px 28px rgba(60,20,120,.20);
  --font-display: var(--font-rounded);
  --display-weight: 800;
  --display-track: -0.02em;
  --rail-gap: 30px;

  /* Destination hues — set on the frame via data-dest. */
  --dest-home: #F2385A;
  --dest-library: #7C3AED;
  --dest-search: #E07B00;
  --dest-downloads: #009C8C;
  --dest-settings: #5B6B84;
  /* Content-kind hues. */
  --kind-manga: #E5187A;
  --kind-comics: #D96A00;
  --kind-books: #6D3BEF;
  --kind: var(--kind-manga);
}
[data-theme="spectrum"][data-mode="dark"] {
  --bg: #120E1C;
  --bg-grouped: #0B0812;
  --surface: #1E1830;
  --surface-2: #261F3C;
  --hair: rgba(255,255,255,.11);
  --ink: #F3EEFF;
  --ink-2: #ADA2C6;
  --ink-3: #7A6F94;
  --accent: #FF6B7C;
  --accent-ink: #1A0A10;
  --accent-soft: rgba(255,107,124,.16);
  --progress-track: rgba(255,255,255,.14);
  --shadow-card: 0 6px 20px rgba(0,0,0,.5);
  --shadow-float: 0 12px 30px rgba(0,0,0,.6);
  --dest-home: #FF6B7C;
  --dest-library: #A78BFA;
  --dest-search: #FBBF24;
  --dest-downloads: #2DD4BF;
  --dest-settings: #94A3B8;
  --kind-manga: #FF4FA3;
  --kind-comics: #FFA033;
  --kind-books: #A78BFA;
  --badge-ink: #16101F;
}

/* ===========================================================================
   SUMI — true black, dark only. The chrome holds no colour, so every colour
   on screen belongs to the artwork.
   =========================================================================== */
[data-theme="sumi"] {
  --bg: #000000;
  --bg-grouped: #000000;
  --surface: #0C0C0C;
  --surface-2: #151515;
  --hair: rgba(242,240,235,.15);
  --ink: #F2F0EB;
  --ink-2: #98948C;
  --ink-3: #605D57;
  --accent: #C9A227;
  --accent-ink: #0A0A0A;
  --accent-soft: rgba(201,162,39,.14);
  --badge-bg: transparent;
  --badge-ink: #C9A227;
  --badge-style: outline;
  --progress: #C9A227;
  --progress-track: rgba(242,240,235,.14);
  --r-card: 10px;
  --r-panel: 14px;
  --r-dock: 20px;
  --shadow-card: none;
  --shadow-float: none;
  --display-weight: 300;
  --display-track: 0.012em;
  --rail-gap: 36px;
}

/* ===========================================================================
   KISSA — warm, for long sessions. A Shōwa-era coffee house: tan stock,
   brown ink, deep matcha green.
   =========================================================================== */
[data-theme="kissa"] {
  --bg: #EDE3CB;
  --bg-grouped: #E3D7B9;
  --surface: #F6EFDD;
  --surface-2: #FAF5E8;
  --hair: rgba(62,50,28,.20);
  --ink: #2C2820;
  --ink-2: #6A6152;
  --ink-3: #958B77;
  --accent: #1E5A46;
  --accent-ink: #F6EFDD;
  --accent-soft: rgba(30,90,70,.13);
  --badge-bg: #1E5A46;
  --badge-ink: #F6EFDD;
  --progress: #1E5A46;
  --progress-track: rgba(62,50,28,.18);
  --r-card: 6px;
  --r-panel: 10px;
  --r-dock: 16px;
  --shadow-card: 0 2px 6px rgba(70,55,30,.24);
  --shadow-float: 0 6px 18px rgba(70,55,30,.26);
  --font-display: var(--font-serif);
  --display-weight: 600;
  --display-track: 0;
  --tex: repeating-linear-gradient(90deg, rgba(62,50,28,.05) 0 1px, transparent 1px 5px);
  --tex-size: auto;
}
[data-theme="kissa"][data-mode="dark"] {
  --bg: #1B1712;
  --bg-grouped: #13100C;
  --surface: #262119;
  --surface-2: #2E2820;
  --hair: rgba(240,226,196,.15);
  --ink: #F0E2C4;
  --ink-2: #AFA189;
  --ink-3: #7B7160;
  --accent: #6FBF9B;
  --accent-ink: #13100C;
  --accent-soft: rgba(111,191,155,.15);
  --badge-bg: #6FBF9B;
  --badge-ink: #13100C;
  --progress: #6FBF9B;
  --progress-track: rgba(240,226,196,.16);
  --shadow-card: 0 2px 8px rgba(0,0,0,.45);
  --shadow-float: 0 8px 22px rgba(0,0,0,.55);
  --tex: repeating-linear-gradient(90deg, rgba(240,226,196,.04) 0 1px, transparent 1px 5px);
}

/* ===========================================================================
   CLEAR — the legibility floor. No blur, no translucency, no shadow.
   Everything is a solid fill inside a 2px border.
   =========================================================================== */
[data-theme="clear"] {
  --bg: #FFFFFF;
  --bg-grouped: #E9E9EB;
  --surface: #FFFFFF;
  --surface-2: #FFFFFF;
  --hair: rgba(0,0,0,.58);
  --ink: #000000;
  --ink-2: #2B2B2B;
  --ink-3: #4A4A4A;
  --accent: #0B4FD6;
  --accent-ink: #FFFFFF;
  --accent-soft: #DCE6FB;
  --badge-bg: #B00020;
  --badge-ink: #FFFFFF;
  --progress: #0B4FD6;
  --progress-track: #C9C9CC;
  --r-card: 10px;
  --r-panel: 12px;
  --r-dock: 16px;
  --shadow-card: none;
  --shadow-float: none;
  --display-weight: 700;
  --display-track: -0.01em;
  --fs-base: 17px;
  --tap: 52px;
  --border-w: 2px;
  --rail-gap: 30px;
}
[data-theme="clear"][data-mode="dark"] {
  --bg: #000000;
  --bg-grouped: #0A0A0A;
  --surface: #000000;
  --surface-2: #0F0F0F;
  --hair: rgba(255,255,255,.68);
  --ink: #FFFFFF;
  --ink-2: #E2E2E2;
  --ink-3: #BDBDBD;
  --accent: #7EA8FF;
  --accent-ink: #000000;
  --accent-soft: #11253F;
  --badge-bg: #FF6B7E;
  --badge-ink: #000000;
  --progress: #7EA8FF;
  --progress-track: #3A3A3C;
}

/* ---------------------------------------------------------------------------
   Spectrum is the only theme whose accent is not a constant, so it is the only
   one that needs these two rules. The attributes it keys off already exist as
   app state: the selected AppDestination, and Series.libraryContentType.
   --------------------------------------------------------------------------- */
[data-theme="spectrum"] [data-dest="home"]      { --accent: var(--dest-home); }
[data-theme="spectrum"] [data-dest="library"]   { --accent: var(--dest-library); }
[data-theme="spectrum"] [data-dest="search"]    { --accent: var(--dest-search); }
[data-theme="spectrum"] [data-dest="downloads"] { --accent: var(--dest-downloads); }
[data-theme="spectrum"] [data-dest="settings"]  { --accent: var(--dest-settings); }
[data-theme="spectrum"] [data-dest="series"]    { --accent: var(--kind); }
[data-theme="spectrum"] [data-dest="reader"]    { --accent: var(--dest-home); }

/* --badge-bg would resolve var(--kind) at the root, before a cover's own kind is
   known, so the badge reads --kind directly at its own level instead. */
[data-theme="spectrum"] .badge { background: var(--kind); }

[data-theme="spectrum"] [data-kind="manga"]  { --kind: var(--kind-manga); }
[data-theme="spectrum"] [data-kind="comics"] { --kind: var(--kind-comics); }
[data-theme="spectrum"] [data-kind="books"]  { --kind: var(--kind-books); }
"""

os.makedirs(os.path.join(ROOT, "assets"), exist_ok=True)
with open(os.path.join(ROOT, "assets", "tokens.css"), "w") as f:
    f.write(BASE)
print("wrote tokens.css", len(BASE))
