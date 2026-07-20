# Skins

Each `.css` file here is a selectable theme for the generated gallery.

- `default.css` — the original dark theme.
- `light.css` — a light theme, included as a second example.
- `smugmug.css` — modeled on smugmug.com's default look: translucent charcoal
  header, centered serif title, edge-to-edge grid tiles (no gaps/rounded
  corners) with dark gradient captions. Pulls Playfair Display + Inter from
  Google Fonts.
- `masonry.css` — Pinterest-style waterfall grid on album pages: photos keep
  their natural aspect ratio (no cropping) in rounded cards with soft
  shadows, laid out with CSS columns (`column-count` breakpoints) so it
  fills the available width at any viewport size. The home page (album
  covers) uses a plain auto-fill grid with cropped uniform tiles instead —
  CSS columns pick fewer/narrower columns than the width allows when there
  are only a few items (e.g. a handful of albums), leaving wide windows with
  dead space; a real grid doesn't have that shortfall. Has a dark mode
  toggle (moon/sun button, top-right of the header) — defaults to whatever
  was last chosen (saved in the browser's localStorage), else the OS's
  light/dark setting, else dark.

### How the dark-mode toggle works

The toggle button and its script are emitted by `build-gallery.sh` into
every page's shared template, but ship inert (`display:none` inline) so the
other skins render nothing extra. `masonry.css` is the only skin that
overrides that with `!important` to show and style it. To add dark-mode
support to your own skin, do the same: style `#theme-toggle` and key your
colors off `:root[data-theme="light"]` (see `masonry.css` for the pattern).

## Using a skin

```bash
./build-gallery.sh --skin light
# or
SKIN=light ./build-gallery.sh
```

If the requested skin file doesn't exist, the build falls back to `default.css`
and prints a warning.

## Adding your own

Copy `default.css` to `skins/<yourname>.css` and edit colors, fonts, spacing,
etc. Keep the same selectors — those are what the generated HTML pages
reference, regardless of skin:

- `.grid`, `.card`, `.cap` — home page (album covers)
- `.pgrid` — album page (photo grid)
- `#lb`, `#lb .x`, `#lb .n`, `#lb .p`, `#lb .dl` — lightbox chrome (close,
  next, prev, "Download original"; `.dl` only renders when a build used
  `--originals`, but style it regardless so it looks right when it does)
- `#theme-toggle` — optional; only style this if your skin supports a
  light/dark toggle (see above)

Then build with `--skin <yourname>`.
