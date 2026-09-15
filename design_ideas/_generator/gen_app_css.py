#!/usr/bin/env python3
"""Emits design_ideas/assets/app.css — screen + component styles. Reads only tokens."""
import os
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

CSS = r"""/* ---------------------------------------------------------------------------
   app.css — Tsundoku screen and component mockups.
   Consumes tokens.css only. No theme name appears below this line.
   --------------------------------------------------------------------------- */

/* --- gallery shell (not part of the app design) --------------------------- */
* { box-sizing: border-box; }
body {
  margin: 0;
  background: #0E0F12;
  color: #E7E7EA;
  font-family: -apple-system, BlinkMacSystemFont, system-ui, sans-serif;
  font-size: 16px;
  line-height: 1.55;
  -webkit-font-smoothing: antialiased;
}
a { color: #9DB4FF; }
.wrap { max-width: 1240px; margin: 0 auto; padding: 0 28px 100px; }
.gal-head { padding: 64px 0 34px; border-bottom: 1px solid #23252B; margin-bottom: 44px; }
.gal-head h1 { font-size: 46px; line-height: 1.06; margin: 0 0 14px; letter-spacing: -.028em; font-weight: 760; }
.gal-head .lede { font-size: 19px; color: #A8AAB2; max-width: 62ch; margin: 0; }
.back { display: inline-block; font-size: 14px; color: #8B8D96; text-decoration: none; margin-bottom: 26px; }
.back:hover { color: #E7E7EA; }
h2.sec { font-size: 13px; font-weight: 600; color: #7C7F88; margin: 66px 0 18px;
         padding-bottom: 9px; border-bottom: 1px solid #23252B; letter-spacing: .01em; }
.note { color: #9A9CA4; max-width: 68ch; font-size: 15.5px; }
.note strong { color: #E7E7EA; font-weight: 600; }
code, .mono { font-family: var(--font-mono); font-size: 13px; }

/* theme cards on the index */
.themecards { display: grid; gap: 16px; grid-template-columns: repeat(auto-fit, minmax(232px, 1fr)); }
.tcard { display: block; text-decoration: none; color: inherit; border: 1px solid #23252B;
         border-radius: 14px; padding: 18px; background: #15171C; transition: border-color .15s; }
.tcard:hover { border-color: #3B3F49; }
.tcard h3 { margin: 0 0 4px; font-size: 19px; letter-spacing: -.01em; }
.tcard p { margin: 0 0 14px; font-size: 14px; color: #9A9CA4; line-height: 1.45; }
.tcard .chips { display: flex; gap: 5px; }
.tcard .chips i { width: 26px; height: 26px; border-radius: 6px; display: block; }
.tag { font-family: var(--font-mono); font-size: 11px; color: #7C7F88; border: 1px solid #2C2F36;
       border-radius: 5px; padding: 1px 6px; }

/* mode toggle */
.modebar { display: flex; gap: 8px; align-items: center; margin: 26px 0 8px; flex-wrap: wrap; }
.modebar button { font: inherit; font-size: 14px; background: #1A1D23; color: #C9CBD2;
  border: 1px solid #2C2F36; border-radius: 9px; padding: 7px 14px; cursor: pointer; }
.modebar button[aria-pressed="true"] { background: #E7E7EA; color: #0E0F12; border-color: #E7E7EA; }
.modebar .hint { font-size: 13.5px; color: #7C7F88; margin-left: 4px; }

/* palette */
.palette { display: grid; gap: 10px; grid-template-columns: repeat(auto-fit, minmax(128px, 1fr)); }
.sw { border: 1px solid #23252B; border-radius: 10px; overflow: hidden; background: #15171C; }
.sw .chip { height: 58px; display: block; }
.sw .meta { padding: 8px 10px; }
.sw .nm { font-size: 12.5px; color: #C9CBD2; display: block; }
.sw .hx { font-family: var(--font-mono); font-size: 11px; color: #7C7F88; }

/* frame rows */
.screens { display: flex; flex-wrap: wrap; gap: 30px 26px; align-items: flex-start; }
.shot { display: flex; flex-direction: column; gap: 11px; }
.shot .cap { font-size: 13.5px; color: #9A9CA4; max-width: 393px; }
.shot .cap b { color: #E7E7EA; font-weight: 600; display: block; font-size: 14.5px; margin-bottom: 1px; }

.scaled { transform-origin: top left; }

/* ===========================================================================
   DEVICE FRAME
   =========================================================================== */
.frame {
  width: 393px; height: 852px; flex: none;
  border-radius: 48px;
  background: var(--bg);
  color: var(--ink);
  font-family: var(--font-body);
  font-size: var(--fs-base);
  line-height: 1.35;
  position: relative;
  overflow: hidden;
  display: flex; flex-direction: column;
  box-shadow: 0 0 0 11px #1B1C20, 0 0 0 12.5px #43454D, 0 26px 60px rgba(0,0,0,.45);
  letter-spacing: -.005em;
}
.frame.grouped { background: var(--bg-grouped); }

.statusbar { height: 54px; flex: none; display: flex; align-items: flex-end; justify-content: space-between;
  padding: 0 32px 5px; font-size: 15px; font-weight: 600; color: var(--ink); }
.statusbar .right { display: flex; gap: 6px; align-items: center; }
.statusbar .batt { width: 25px; height: 12px; border: 1.3px solid var(--ink); border-radius: 3.5px;
  position: relative; opacity: .95; }
.statusbar .batt::before { content:""; position: absolute; inset: 1.6px; right: 8px; background: var(--ink); border-radius: 1.5px; }
.statusbar .bars { display: flex; gap: 1.8px; align-items: flex-end; height: 11px; }
.statusbar .bars i { width: 3px; background: var(--ink); border-radius: 1px; display: block; }
.statusbar .bars i:nth-child(1){height:4px} .statusbar .bars i:nth-child(2){height:6px}
.statusbar .bars i:nth-child(3){height:8.5px} .statusbar .bars i:nth-child(4){height:11px}

.screen { flex: 1; overflow: hidden; display: flex; flex-direction: column; position: relative; }
.scroll { flex: 1; overflow: hidden; }
.homebar { flex: none; height: 26px; display: flex; align-items: center; justify-content: center; }
.homebar::after { content:""; width: 140px; height: 5px; border-radius: 3px; background: var(--ink); opacity: .32; }

/* nav bars */
.navlarge { padding: 4px 20px 6px; }
.navlarge h1 { font-family: var(--font-display); font-weight: var(--display-weight);
  letter-spacing: var(--display-track); font-size: 34px; margin: 0; line-height: 1.1; }
.navinline { display: flex; align-items: center; gap: 10px; padding: 6px 14px 10px; }
.navinline .ttl { flex: 1; text-align: center; font-size: 16px; font-weight: 600;
  overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.navinline .sym { font-size: 19px; color: var(--accent); width: 32px; height: 32px;
  display: grid; place-items: center; }

/* section header — Label(...).displayHeader() */
.secheader { display: flex; align-items: center; gap: 8px; padding: 0 20px; margin: 0 0 11px;
  font-family: var(--font-display); font-weight: var(--display-weight);
  letter-spacing: var(--display-track); font-size: 22px; }
.secheader .sym { font-size: 19px; color: var(--accent); }
.secheader .trail { margin-left: auto; font-family: var(--font-body); font-weight: 500;
  font-size: 14px; color: var(--accent); letter-spacing: 0; }

/* ---- rails --------------------------------------------------------------- */
.rail { margin-bottom: var(--rail-gap); }
.railrow { display: flex; gap: 14px; padding: 0 20px; }

/* ---- covers -------------------------------------------------------------- */
.cover { position: relative; border-radius: var(--r-card); overflow: hidden; flex: none;
  box-shadow: var(--shadow-card); background: #222; isolation: isolate; }
.cover .art { position: absolute; inset: 0; }
/* A resume control sits bottom-right; keep the placeholder title clear of it. */
.cover:has(.play) .cap { padding-right: 56px; }
.cover .cap { position: absolute; left: 0; right: 0; bottom: 0; padding: 20px 9px 8px;
  background: linear-gradient(to top, rgba(0,0,0,.82), rgba(0,0,0,.34) 52%, transparent);
  color: #fff; font-size: 11.5px; font-weight: 700; line-height: 1.22; letter-spacing: -.01em; }
.cover .vol { display: block; font-weight: 500; opacity: .82; font-size: 10px; margin-top: 2px; }
.cover .rule { position: absolute; inset: 0; border-radius: inherit; pointer-events: none;
  box-shadow: inset 0 0 0 var(--border-w) var(--hair); }

.railrow > .cover { width: 142px; height: 213px; }
.cardcol { width: 142px; flex: none; }
.cardcol .cover { width: 142px; height: 213px; }
.cardcol .t { font-size: 14.5px; font-weight: 600; line-height: 1.25; margin-top: 8px;
  display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; min-height: 36px; }

/* unread badge */
.badge { position: absolute; top: 7px; right: 7px; z-index: 3;
  font-size: 11.5px; font-weight: 700; padding: 3px 7px; border-radius: 999px;
  background: var(--badge-bg); color: var(--badge-ink); letter-spacing: -.01em; }
[data-theme="sumi"] .badge { box-shadow: inset 0 0 0 1.3px var(--accent); background: rgba(0,0,0,.55); }
[data-theme="clear"] .badge { border: 2px solid var(--bg); padding: 3px 8px; font-size: 13px; }

/* resume play control */
.play { position: absolute; right: 6px; bottom: 6px; z-index: 3; width: 44px; height: 44px;
  border-radius: 999px; background: var(--accent); color: var(--accent-ink);
  display: grid; place-items: center; font-size: 17px; box-shadow: 0 3px 9px rgba(0,0,0,.34);
  border: 1px solid rgba(255,255,255,.26); }
[data-theme="clear"] .play { width: 52px; height: 52px; border: 2px solid var(--bg); box-shadow: none; }
[data-theme="screentone"] .play { border-radius: 999px; box-shadow: 2px 2px 0 var(--ink); border: 1.5px solid var(--ink); }

/* ---- surfaces ------------------------------------------------------------ */
.card { background: var(--surface); border-radius: var(--r-panel);
  box-shadow: inset 0 0 0 var(--border-w) var(--hair); }
.float { background: var(--surface-2); border-radius: var(--r-panel);
  box-shadow: inset 0 0 0 var(--border-w) var(--hair), var(--shadow-float); }

/* history rows */
.hrow { display: flex; align-items: center; gap: 12px; padding: 11px 13px; margin: 0 20px 10px; }
.hrow .sym { color: var(--accent); font-size: 17px; width: 24px; text-align: center; flex: none; }
.hrow .body { min-width: 0; flex: 1; }
.hrow .a { font-size: 15.5px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.hrow .b { font-size: 13.5px; color: var(--ink-2); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.hrow .t { font-size: 12px; color: var(--ink-3); flex: none; }

/* ---- chips / segmented --------------------------------------------------- */
.chiprow { display: flex; gap: 8px; padding: 0 20px 12px; }
.chip { font-size: 14px; font-weight: 500; padding: 7px 13px; border-radius: 999px;
  color: var(--ink); box-shadow: inset 0 0 0 var(--border-w) var(--hair); white-space: nowrap; }
.chip.on { background: var(--accent); color: var(--accent-ink); font-weight: 600; box-shadow: none; }
[data-theme="screentone"] .chip { border-radius: 4px; }
[data-theme="kissa"] .chip { border-radius: 4px; }

.seg { display: flex; margin: 0 20px 14px; padding: 2px; border-radius: 9px;
  background: var(--progress-track); }
.seg span { flex: 1; text-align: center; font-size: 13.5px; font-weight: 500; padding: 6px 0;
  border-radius: 7px; color: var(--ink-2); }
.seg span.on { background: var(--surface); color: var(--ink); font-weight: 600; box-shadow: var(--shadow-card); }
[data-theme="screentone"] .seg, [data-theme="screentone"] .seg span { border-radius: 3px; }
[data-theme="screentone"] .seg span.on { box-shadow: inset 0 0 0 1.5px var(--ink); }

/* library scope bar */
.libbar { padding: 8px 0 2px; background: var(--bg-grouped);
  box-shadow: inset 0 -1px 0 var(--hair); }
.libbar .top { display: flex; align-items: center; gap: 8px; padding: 0 20px 10px; }
.libbar .top .lbl { font-size: 15.5px; font-weight: 600; display: flex; align-items: center; gap: 7px; }
.libbar .top .lbl .sym { color: var(--accent); font-size: 15px; }
.libbar .top .sel { margin-left: auto; font-size: 12.5px; color: var(--ink-2); }
.libbar .top .ref { color: var(--accent); font-size: 15px; }

/* ---- grid ---------------------------------------------------------------- */
.grid { display: grid; grid-template-columns: 1fr 1fr; gap: 22px 14px; padding: 14px 20px 0; }
.grid .cardcol, .grid .cardcol .cover { width: 100%; }
.grid .cardcol .cover { height: 0; padding-bottom: 150%; }

/* ---- progress ------------------------------------------------------------ */
.bar { height: 5px; border-radius: 3px; background: var(--progress-track); overflow: hidden; }
.bar i { display: block; height: 100%; background: var(--progress); border-radius: 3px; }
/* Screentone: the track is unprinted paper under halftone, the fill is solid ink. */
[data-theme="screentone"] .bar { height: 8px; border-radius: 0; box-shadow: inset 0 0 0 1.4px var(--ink);
  background-color: transparent; background-image: var(--tex); background-size: var(--tex-size); }
[data-theme="screentone"] .bar i { border-radius: 0; background: var(--ink); }
[data-theme="clear"] .bar { height: 10px; border-radius: 0; box-shadow: inset 0 0 0 2px var(--hair); }
[data-theme="clear"] .bar i { border-radius: 0; }

/* ---- list rows (Form / List) --------------------------------------------- */
.list { margin: 0 20px 20px; border-radius: var(--r-panel); overflow: hidden;
  background: var(--surface); box-shadow: inset 0 0 0 var(--border-w) var(--hair); }
.list .r { display: flex; align-items: center; gap: 12px; padding: 12px 14px;
  box-shadow: inset 0 -1px 0 var(--hair); min-height: var(--tap); }
.list .r:last-child { box-shadow: none; }
.list .r .sym { width: 24px; text-align: center; font-size: 17px; color: var(--accent); flex: none; }
.list .r .body { flex: 1; min-width: 0; }
.list .r .a { font-size: 15.5px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.list .r .b { font-size: 13px; color: var(--ink-2); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.list .r .val { font-size: 14.5px; color: var(--ink-2); flex: none; }
.list .r .chev { color: var(--ink-3); font-size: 13px; flex: none; }
.grouphead { font-size: 12.5px; color: var(--ink-2); padding: 2px 22px 7px; }

/* ---- series detail ------------------------------------------------------- */
.hero { display: flex; gap: 18px; padding: 4px 20px 16px; }
.hero .poster { width: 130px; height: 195px; flex: none; }
.hero .meta { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 8px; }
.hero .meta h2 { margin: 0; font-family: var(--font-display); font-weight: var(--display-weight);
  letter-spacing: var(--display-track); font-size: 21px; line-height: 1.16; }
.hero .meta .kv { font-size: 14px; color: var(--ink-2); display: flex; align-items: center; gap: 6px; }
.hero .meta .kv .sym { color: var(--accent); font-size: 13px; }
.hero .meta .gen { font-size: 12px; color: var(--ink-3); }
.summary { padding: 0 20px 18px; font-size: 14.5px; color: var(--ink-2); line-height: 1.48; }

.brow { display: flex; align-items: center; gap: 11px; padding: 11px 14px;
  box-shadow: inset 0 -1px 0 var(--hair); min-height: var(--tap); }
.brow:last-child { box-shadow: none; }
.brow .num { width: 32px; height: 44px; flex: none; border-radius: 4px; display: grid; place-items: center;
  font-size: 13px; font-weight: 700; color: var(--ink-2); box-shadow: inset 0 0 0 var(--border-w) var(--hair); }
.brow .body { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 4px; }
.brow .a { font-size: 15px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.brow .b { font-size: 12.5px; color: var(--ink-2); display: flex; gap: 7px; align-items: center; }
.brow .dot { color: var(--ink-3); }
.brow .act { color: var(--ink-3); font-size: 17px; width: 30px; text-align: center; flex: none; }
.brow .act.hot { color: var(--accent); font-size: 26px; }
.pill { font-size: 11px; font-weight: 600; padding: 2px 7px; border-radius: 999px;
  background: var(--accent-soft); color: var(--accent); }
[data-theme="screentone"] .pill, [data-theme="kissa"] .pill { border-radius: 3px; }
[data-theme="clear"] .pill { box-shadow: inset 0 0 0 2px var(--accent); }

/* ---- tab bar ------------------------------------------------------------- */
.tabbar { flex: none; display: flex; padding: 7px 4px 0;
  box-shadow: inset 0 1px 0 var(--hair); background: var(--surface); }
.tabbar .tab { flex: 1; display: flex; flex-direction: column; align-items: center; gap: 3px;
  color: var(--ink-3); font-size: 10.5px; font-weight: 500; padding-bottom: 2px; position: relative; }
.tabbar .tab .sym { font-size: 22px; line-height: 1; }
.tabbar .tab.on { color: var(--accent); font-weight: 600; }
.tabbar .tab .dot { position: absolute; top: -2px; left: 50%; margin-left: 5px;
  background: var(--badge-bg); color: var(--badge-ink); font-size: 10px; font-weight: 700;
  min-width: 17px; height: 17px; border-radius: 999px; display: grid; place-items: center; padding: 0 4px; }
[data-theme="sumi"] .tabbar .tab .dot { background: var(--accent); color: var(--accent-ink); box-shadow: none; }

/* ---- reader chrome (stays dark in every theme) --------------------------- */
.readerpage { position: absolute; inset: 0; background: #d8d6d1; overflow: hidden; }
.panelgrid { position: absolute; inset: 40px 22px 60px; display: grid; gap: 9px;
  grid-template-columns: 1fr 1fr; grid-template-rows: 1.2fr 1fr 1fr; }
.pnl { background: #fbfaf8; box-shadow: inset 0 0 0 2.5px #12100e; position: relative; overflow: hidden; }
.pnl.wide { grid-column: 1 / -1; }
.pnl .tone { position: absolute; inset: 0;
  background-image: radial-gradient(circle at center, rgba(18,16,14,.55) 1.3px, transparent 1.5px);
  background-size: 6px 6px; opacity: .55; }
.pnl .fig { position: absolute; background: #12100e; opacity: .88; }
.pnl .bub { position: absolute; background: #fff; border: 2.5px solid #12100e; border-radius: 50%; }
.pnl .bub::after { content:""; position: absolute; width: 0; height: 0; border: 7px solid transparent;
  border-top-color: #12100e; bottom: -15px; left: 22%; }

.readerchrome { position: absolute; inset: 0; display: flex; flex-direction: column;
  padding: 8px 16px 14px; pointer-events: none; }
.rpanel { background: rgba(0,0,0,.82); color: #f4f4f4; border-radius: 18px;
  box-shadow: inset 0 0 0 1px rgba(255,255,255,.16), 0 6px 18px rgba(0,0,0,.28); }
.rtop { display: flex; align-items: center; gap: 8px; padding: 6px 10px; }
.rtop .sym { width: 36px; height: 36px; display: grid; place-items: center; font-size: 17px; flex: none; }
.rtop .body { flex: 1; min-width: 0; }
.rtop .a { font-size: 15px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.rtop .b { font-size: 11.5px; color: rgba(255,255,255,.66); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.rbot { margin-top: auto; padding: 11px 13px 9px; }
.rslider { position: relative; height: 26px; display: flex; align-items: center; }
.rslider .trk { height: 4px; border-radius: 2px; background: rgba(255,255,255,.26); width: 100%; }
.rslider .fil { position: absolute; left: 0; height: 4px; border-radius: 2px; background: var(--accent); }
.rslider .knb { position: absolute; width: 22px; height: 22px; border-radius: 999px; background: #fff;
  box-shadow: 0 1px 4px rgba(0,0,0,.5); }
.rnav { display: flex; align-items: center; margin-top: 2px; }
.rnav .sym { width: 44px; height: 38px; display: grid; place-items: center; font-size: 15px; color: #f4f4f4; }
.rnav .mid { flex: 1; text-align: center; font-size: 12px; line-height: 1.3; }
.rnav .mid .sub { color: rgba(255,255,255,.62); font-size: 11px; }

/* ---- toast --------------------------------------------------------------- */
.toast { display: flex; align-items: center; gap: 10px; padding: 10px 15px; width: max-content;
  max-width: 330px; }
.toast .sym { color: var(--accent); font-size: 17px; }
.toast .a { font-size: 14.5px; font-weight: 600; }
.toast .b { font-size: 12.5px; color: var(--ink-2); }

/* ---- iPad dock ----------------------------------------------------------- */
.dockwrap { background: var(--bg-grouped); padding: 22px; border-radius: 18px; overflow-x: auto; }
.dock { display: inline-flex; align-items: center; gap: 7px; padding: 7px 12px;
  border-radius: var(--r-dock); background: var(--surface-2);
  box-shadow: inset 0 0 0 var(--border-w) var(--hair), var(--shadow-float);
  color: var(--ink); font-family: var(--font-body); }
.dock .d { display: flex; align-items: center; gap: 6px; padding: 0 10px; min-height: 40px;
  border-radius: 14px; font-size: 13px; font-weight: 500; white-space: nowrap; }
.dock .d .sym { font-size: 14px; }
.dock .d.on { background: var(--accent); color: var(--accent-ink); font-weight: 600; }
.dock .sep { width: 1px; height: 30px; background: var(--hair); }
.dock .sc { font-size: 13px; font-weight: 500; color: var(--ink-2); padding: 0 9px;
  min-height: 36px; display: grid; place-items: center; border-radius: 11px; white-space: nowrap; }
.dock .sc.on { color: var(--accent); background: var(--accent-soft); font-weight: 600; }
.dock .srch { width: 44px; height: 40px; border-radius: 999px; display: grid; place-items: center;
  color: var(--accent); background: var(--accent-soft); font-size: 15px; }

/* ---- specimen / component demo boxes ------------------------------------- */
.demo { background: var(--bg); color: var(--ink); border-radius: 16px; padding: 24px;
  font-family: var(--font-body); box-shadow: inset 0 0 0 1px rgba(128,128,128,.22); }
.demo + .demo { margin-top: 14px; }
.specimen .d1 { font-family: var(--font-display); font-weight: var(--display-weight);
  letter-spacing: var(--display-track); font-size: 34px; line-height: 1.1; margin: 0 0 4px; }
.specimen .d2 { font-family: var(--font-display); font-weight: var(--display-weight);
  letter-spacing: var(--display-track); font-size: 22px; margin: 0 0 12px; }
.specimen .bd { font-size: var(--fs-base); color: var(--ink); max-width: 56ch; margin: 0 0 6px; line-height: 1.5; }
.specimen .sc { font-size: 13px; color: var(--ink-2); margin: 0; }
.specimen .rule { height: 1px; background: var(--hair); margin: 18px 0; }
.specimen .tf { font-family: var(--font-mono); font-size: 11.5px; color: var(--ink-3); }
.comps { display: flex; flex-wrap: wrap; gap: 14px; align-items: center; }
.skel { width: 142px; }
.skel .b1 { width: 142px; height: 213px; border-radius: var(--r-card); background: var(--progress-track);
  background-image: var(--tex); background-size: var(--tex-size); }
.skel .b2 { height: 12px; border-radius: 3px; margin-top: 8px; background: var(--progress-track); }
.skel .b3 { height: 12px; width: 62%; border-radius: 3px; margin-top: 6px; background: var(--progress-track); }

/* ---- implementation table ------------------------------------------------ */
table.impl { width: 100%; border-collapse: collapse; font-size: 14.5px; margin-top: 8px; }
table.impl th { text-align: left; font-weight: 600; color: #7C7F88; font-size: 13px;
  padding: 0 14px 8px 0; border-bottom: 1px solid #23252B; }
table.impl td { padding: 11px 14px 11px 0; border-bottom: 1px solid #1B1D22;
  vertical-align: top; color: #C3C5CC; }
table.impl td:first-child { color: #E7E7EA; white-space: nowrap; font-family: var(--font-mono); font-size: 12.5px; }

@media (prefers-reduced-motion: reduce) { * { transition: none !important; animation: none !important; } }
"""

os.makedirs(os.path.join(ROOT, "assets"), exist_ok=True)
with open(os.path.join(ROOT, "assets", "app.css"), "w") as f:
    f.write(CSS)
print("wrote app.css", len(CSS))
