# design_ideas

Theme proposals for Tsundoku. Design exploration only — nothing outside this
folder was touched, and no app code has been changed.

**Open `index.html` in a browser.**

On macOS the mockups resolve to the real iOS typefaces (SF Pro, SF Rounded and
New York), so the type is accurate rather than approximated. Cover artwork is
generated placeholder art; the series names come from the real library so the
screens read at true density.

## What's here

```
index.html            Overview, the five themes side by side
themes/*.html         One page per theme: idea, screens, palette, type, components
assets/tokens.css     The token contract — one block per theme, nothing else
assets/app.css        Screen and component styles; consumes tokens only
SPEC.md               What implementing this would actually involve
```

## The five

| Theme | Position |
|---|---|
| **Screentone** | Light. Manga print: white stock, true black ink, halftone. |
| **Spectrum** | Colorful. Hue names the destination and the content kind. |
| **Sumi** | True black, dark only. Colourless chrome so the artwork carries all colour. |
| **Kissa** | Warm. Shōwa coffee house — tan stock, brown ink, deep matcha. |
| **Clear** | High contrast. No blur, no translucency, 2px borders, 52pt targets. |

Screentone and Spectrum are the requested light and colorful themes. The other
three each answer a need the first two don't: an OLED theme, a long-session
reading theme, and a legibility floor.

## How the mockups are built

Every screen on every theme page is rendered from the same markup. Only the token
block changes — `app.css` contains no theme name below its header comment. That
is both the argument for the approach and a working model of it: if a screen
needs a theme-specific rule to look right, the token set is wrong.

The two exceptions are deliberate and documented in `tokens.css`: Spectrum is the
only theme whose accent is not a constant, so it is the only one that keys off
`data-dest` (the selected destination) and `data-kind` (the content kind). Both
correspond to state the app already has — the `AppDestination` selection in
`RootView.swift`, and `Series.libraryContentType`.

## Regenerating

The HTML is generated, not hand-written. The output is self-contained and needs
no build step to view — but to change a token and see it everywhere:

```sh
design_ideas/_generator/build.sh
```

That rewrites `assets/`, `index.html` and `themes/` and touches nothing else.
Palettes live in `_generator/gen_tokens.py`, screen markup in `gen_pages.py`,
theme copy in `gen_site.py`. Requires only Python 3.
