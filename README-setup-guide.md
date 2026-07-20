# Photo Export → Cloudflare R2 Gallery — Setup Guide

Turn a folder of photo-service `.zip` exports (SmugMug, Google Photos Takeout, or
any zip of JPEGs) into a self-hosted static gallery on Cloudflare R2. No server to
run, no framework, no build tooling — two bash scripts, macOS's built-in `sips`
and `unzip`, and `rclone` for the upload. Typical cost: **$0/month** (see
[§7](#7-what-this-costs)).

> **Quick start:** `./build-gallery.sh` does everything through "generate the
> site" — unzip, organize, resize, and build `site/`. Then `./upload.sh`
> publishes it. Both are safe to re-run.

---

## 1. What's actually here

| File | Purpose |
|---|---|
| `build-gallery.sh` | Unzips exports, resizes images, generates the static site in `site/` |
| `upload.sh` | Uploads `site/` to an R2 bucket via `rclone`, with sane cache headers |
| `albums.conf` | Your personal config: which zips map to which albums, ordering, visibility. **Gitignored** — auto-created on first run |
| `skins/*.css` | Selectable visual themes (`default`, `light`, `smugmug`, `masonry`) |
| `albums/` | Unzipped, flattened album folders. **Gitignored**, rebuilt from your zips |
| `site/` | Generated output — the actual website. **Gitignored**, rebuilt on every run |

Everything under `albums/` and `site/` is derived data: delete either at any time
and re-run `build-gallery.sh` to regenerate it from your `.zip` exports and
`albums.conf`. The only irreplaceable inputs are your original zip files and
`albums.conf` itself (back that up if you've hand-tuned ordering/unlisted flags).

---

## 2. How it works

```
Your zip exports              build-gallery.sh              Cloudflare R2
-----------------              -----------------              -------------
export1.zip  ─┐                unzip + flatten
export2.zip  ─┼──►  albums/  ──────────────────►  resize (sips)
export3.zip  ─┘                                    │
                                                     ├──► site/media/  (thumb + large [+ original])
                    albums.conf                     └──► site/*.html (index + per-album pages)
                    (order, unlisted)                            │
                                                                  ▼   upload.sh
                                                          R2 bucket (public)
                                                                  │
                                                                  ▼
                                                   yourname.com (Custom Domain)
                                                    ──► friends & family view it
```

- **Storage + hosting = Cloudflare R2.** S3-compatible object storage. Serves the
  images *and* the HTML directly — no separate host needed. Egress (people
  viewing photos) is free, always.
- **The gallery itself is plain static HTML/CSS/JS**, generated once. Nothing
  runs server-side, nothing to patch, nothing to get hacked.
- **Your full-resolution originals stay on your machine** as the source zip
  files unless you explicitly opt in to publishing them (`--originals`, see
  [§6.3](#63-original-downloads)) or back them up to a second bucket
  (`--backup-zips`, see [§6.5](#65-backing-up-your-zips)).

---

## 3. Prerequisites

- **macOS** (the image resizing uses `sips`, which is macOS-only and built in —
  no ImageMagick, no Node, nothing to install for the build step itself).
- **`rclone`** for uploading (`brew install rclone` — `upload.sh` will offer to
  install it for you if missing).
- **A Cloudflare account** with R2 enabled (needs a payment method on file even
  though you'll almost certainly stay in the free tier — that's normal).

---

## 4. First-time setup

### 4.1 Get your zip exports somewhere `build-gallery.sh` can see them

By default it looks in `~/Downloads`. If yours live elsewhere:

```bash
./build-gallery.sh --zip-dir /path/to/your/zips
```

(or `export ZIP_DIR=/path/to/your/zips` to avoid repeating the flag — both
`build-gallery.sh` and `upload.sh --backup-zips` honor it.)

### 4.2 Run the build once to generate `albums.conf`

```bash
./build-gallery.sh
```

On first run, with no zips configured yet, this creates `albums.conf` with a
commented-out example and exits with 0 photos — that's expected. Open
`albums.conf` and add one line per zip export:

```
# <zip-basename-without-.zip>|<Album Name>|<attributes>
My Trip 2024|My Trip 2024|2024-07
```

- **Zip basename** — the filename without `.zip`, resolved against `--zip-dir`.
- **Album name** — becomes the folder name, page title, and URL slug.
- **Attributes** (optional, comma-separated) — see [§6](#6-feature-reference)
  for `unlisted` and sort keys.

Multi-part exports (e.g. a library split across two zips) can share the same
album name — both get merged into one album.

Re-run `./build-gallery.sh` after editing. It's safe to run repeatedly:
already-resized images are skipped, so re-runs after adding one gallery are
fast, and re-running never leaves duplicate copies of a photo on disk (the
unzip/flatten step is idempotent by design, not just by accident — an earlier
version of this script had a bug here that silently doubled disk usage on
every re-run; if you're touching that code, keep it that way).

By default the site is titled "Photo Gallery" — set your own with `--title
"Your Name's Photos"` or `export GALLERY_TITLE="Your Name's Photos"` (add the
`export` line to your shell profile so you don't have to repeat it on every
build).

### 4.3 Preview locally

```bash
open site/index.html
```

### 4.4 Create the R2 bucket

1. <https://dash.cloudflare.com> → **R2 Object Storage** → **Create bucket**.
   Name it whatever you like (e.g. `my-photos`) — you'll reference this name
   when uploading, not hardcode it into any script.
2. R2 → **Manage R2 API Tokens** → **Create API Token** → permission
   **Object Read & Write**. Copy the **Access Key ID**, **Secret Access Key**,
   and your **Account ID**. Store them in a password manager — they're
   credentials for your bucket.

### 4.5 Configure `rclone` and upload

```bash
brew install rclone
rclone config
#   n) New remote
#   name>              r2
#   Storage>           s3
#   provider>          Cloudflare
#   access_key_id>     <paste>
#   secret_access_key> <paste>
#   region>            auto
#   endpoint>          https://<ACCOUNT_ID>.r2.cloudflarestorage.com
#   (leave the rest default, then q to quit)

R2_BUCKET=my-photos ./upload.sh
```

`upload.sh` defaults to a bucket named `photo-gallery` and an rclone remote
named `r2`; override either via `R2_BUCKET` / `R2_REMOTE` env vars (or just
edit the defaults at the top of the script — both are supported). Re-running
`upload.sh` only transfers new/changed files, so future updates are fast.

### 4.6 Connect a domain — and use a Custom Domain, not the free `.r2.dev` URL

1. R2 → your bucket → **Settings** → **Custom Domains** → **Connect Domain** →
   enter e.g. `photos.yourname.com` (the domain's zone must already be on
   Cloudflare).

This isn't just cosmetic. **We measured this directly**: R2's free `pub-*.r2.dev`
development URL only negotiates **HTTP/1.1**, while a Custom Domain — routed
through Cloudflare's normal edge proxy — negotiates **HTTP/2**. Browsers cap
HTTP/1.1 to ~6 concurrent connections per host; an album with 100+ photos then
loads in visible waves of 6, each paying a full round trip, instead of
multiplexing over one HTTP/2 connection. On a 156-photo test album this was the
difference between a ~4-second visible "waterfall" buildout and a smooth load.
**Skipping this step is the single most common cause of a gallery feeling
janky.**

2. R2 object storage has no automatic "serve index.html at the root" behavior
   (unlike S3 static website hosting) — requesting `https://photos.yourname.com/`
   with no path 404s even though `/index.html` works fine. Fix it with a
   Redirect Rule: Cloudflare dashboard → your zone → **Rules** → **Redirect
   Rules** → **Create rule**:
   - Match: `Hostname equals photos.yourname.com` AND `URI Path equals /`
   - Then: Static redirect → `https://photos.yourname.com/index.html`, status
     **301**

   Note this is a real redirect — the address bar will show `/index.html`
   after landing, not stay on the bare domain. If that bothers you, the
   alternative is a Cloudflare Worker that *rewrites* the root request instead
   of redirecting it, at the cost of more setup.

3. Turn on **SSL/TLS → Edge Certificates → Always Use HTTPS** for the zone.
   Without it, plain `http://` requests are served as-is rather than bounced
   to HTTPS — modern Chrome silently upgrades to HTTPS on its own, which can
   mask this, but other clients won't get that same protection.

---

## 5. Adding galleries later

1. Drop the new `.zip` in your zip directory and add a line to `albums.conf` —
   or just drop a folder straight into `albums/` if there's no zip to unzip.
   Both are picked up automatically; no script changes needed.
2. `./build-gallery.sh`
3. `./upload.sh`

---

## 6. Feature reference

### 6.1 Custom skins

The visual theme is a swappable CSS file in `skins/`:

```bash
./build-gallery.sh --skin light      # or: SKIN=light ./build-gallery.sh
```

| Skin | Look |
|---|---|
| `default` | Dark, card-based grid with a lightbox |
| `light` | Same layout, light theme |
| `smugmug` | Edge-to-edge grid, translucent charcoal header, serif title — modeled on SmugMug's own default theme |
| `masonry` | Pinterest-style waterfall on album pages (natural aspect ratios, no cropping); auto-fill grid on the home page (cropped, uniform tiles — masonry's `column-count` algorithm picks fewer/narrower columns than the viewport allows when there are only a handful of items, so the home page intentionally isn't true masonry). Has a light/dark toggle (top-right of the header) that defaults to the OS setting, else dark, and remembers your choice across pages via `localStorage` |

To build your own: copy `skins/default.css` to `skins/yourname.css`, edit it,
build with `--skin yourname`. See `skins/README.md` for the CSS contract
(selectors every skin must style) and how to add dark-mode support to a
custom skin.

### 6.2 Unlisted albums

Publish an album without putting it on the public index page — reachable only
via its direct URL, like a YouTube "unlisted" video:

```
Some Zip|Some Album|unlisted
```

A folder with no zip to unzip (dropped straight into `albums/`) can be marked
the same way by leaving the zip field blank:

```
|Some Manual Folder|unlisted
```

The album still gets a full page under `site/albums/` and uploads normally —
it's just left out of `index.html`'s grid. Every unlisted page also gets
`<meta name="robots" content="noindex">`, so it won't get indexed even if the
URL leaks.

**How private is that, really?** Neither R2 (Custom Domain) nor Cloudflare
Pages auto-generates a directory listing, so there's no way to *browse* to an
unlisted album — only its exact URL works, and `noindex` keeps search engines
from surfacing it even if the URL becomes public. Neither of these is real
access control, though: anyone who has the link can view it and share it
further, and there's no login to revoke. If that's not enough, don't publish
the album at all, or look at R2's signed-URL access policies instead.

### 6.3 Original downloads

By default the lightbox only ever serves the resized "large" image (1800px
longest edge) — full-resolution originals never leave your machine. To publish
them too, with a "Download original" button in the lightbox:

```bash
./build-gallery.sh --originals
```

The original is only *fetched* if a visitor clicks the button, but publishing
it at all means it has to be uploaded, and originals are far bigger than the
resized copies — this roughly doubles what's in `site/`. Rebuilding *without*
`--originals` later does not delete already-generated
`site/media/*/original/` folders; remove them by hand (or just re-upload) to
fully revert.

### 6.4 Album ordering

Albums are **not** listed alphabetically or in build order — the same
attributes field in `albums.conf` accepts a sort key (`YYYY`, `YYYY-MM`, or
`YYYY-MM-DD`), combinable with `unlisted` in either order:

```
Some Zip|Some Album|2013-08
Some Zip|Some Album|unlisted,2013-08
```

An album with no sort key falls back to sorting by its own name, after any
dated albums (digits sort before letters in a plain string sort). A quick way
to find a sensible key from a photo's embedded capture date:

```bash
sips -g creation "albums/Some Album/"*.jpg | grep creation: | sort | head -1
```

### 6.5 Backing up your zips

Optional, and unrelated to §6.3 above — `upload.sh --backup-zips` copies your
raw `.zip` exports (not the generated site) to a second bucket you'd keep
private, purely as an off-machine disaster-recovery copy:

```bash
R2_ORIG_BUCKET=my-photos-originals ./upload.sh --backup-zips
```

Zip basenames are read live from `albums.conf`, so this list never drifts out
of sync with whatever galleries `build-gallery.sh` actually knows about.

### 6.6 Upload caching strategy

`upload.sh` uploads in two passes with different `Cache-Control` lifetimes,
not one blanket header:

- **Images** (`site/media/`) — 30-day cache. Safe: `build-gallery.sh` never
  re-resizes a photo that's already there, so the same path always holds the
  same bytes.
- **Pages** (`index.html`, `albums/*.html`) — 5-minute cache with
  `must-revalidate`. These *do* change (new albums, reordering, unlisted
  flags), so they're kept short-lived instead of also being locked in for a
  month.

---

## 7. What this costs

Cloudflare R2 pricing (verify current numbers at
<https://developers.cloudflare.com/r2/pricing/>):

| Item | Rate |
|---|---|
| Storage | $0.015/GB/month, first 10 GB free |
| Egress (people viewing your photos) | **$0, always** — this is R2's whole reason for existing over S3 |
| Class A operations (writes, ~1 per upload) | 1M/month free |
| Class B operations (reads, ~1 per page/image view) | 10M/month free |
| Custom domain | Free if you already own the domain; ~$10/yr at-cost via Cloudflare Registrar if not |

**In practice:** a typical personal photo library (thousands of photos, low
double-digit GB) stays entirely within the free tier — $0/month. Publishing
`--originals` roughly doubles your stored bytes, which matters once you're
past 10 GB total; past that point cost is $0.015 × (GB over 10), e.g. 15 GB
total ≈ $0.075/month. Egress is never metered regardless of how many people
view the gallery or how large the images are — this is the specific reason R2
beats plain AWS S3 for this use case, since S3 bills for every byte served.

---

## 8. Troubleshooting

**Gallery loads with visible "popping in" of thumbnails, worse than on my
Mac.** See [§4.6](#46-connect-a-domain--and-use-a-custom-domain-not-the-free-rdev-url) —
you're very likely still on the `.r2.dev` URL. Connect a Custom Domain.

**Root URL (`https://yourdomain/`) 404s but `/index.html` works.** Expected —
R2 has no automatic index-document resolution. Add the Redirect Rule in
[§4.6](#46-connect-a-domain--and-use-a-custom-domain-not-the-free-rdev-url).

**`site/` or `albums/` ballooned in size after several rebuilds.** Should not
happen — `build-gallery.sh`'s unzip/flatten step is idempotent (re-running
syncs and cleans up rather than accumulating). If you see otherwise, it's a
regression; `du -sh albums/*` to find the offending album and file a note in
your own tracking (there's no upstream project here to file this against —
this is a personal script).

**A DNS name I just connected in R2 still 404s / doesn't resolve.** Custom
Domain DNS changes on Cloudflare are normally near-instant. If `dig
yourdomain.com` shows nothing, check with a public resolver directly
(`dig @1.1.1.1 yourdomain.com`) before assuming it's broken — your local
resolver may have cached an earlier negative (NXDOMAIN) result and just needs
its TTL to expire.

---

## 9. Alternatives, if the static-site route isn't your style

- **Immich (self-hosted, full-featured).** A near-perfect Google Photos clone:
  albums, face recognition, search, phone auto-backup, private share links.
  Run it on a low-cost VPS or a home NAS with R2/S3 as storage. Best
  experience, but now you're running and maintaining a server.
- **Backup only, no gallery.** Skip the whole site-generation step and just
  `rclone copy` your zips straight to R2 (or Backblaze B2 at $0.006/GB).
  Cheapest and simplest, but no browsing UI at all.
- **Zero-maintenance managed option.** Google Photos' free tier may already
  cover your library at $0 with zero setup — the tradeoff is Google's
  ecosystem and image re-compression instead of your own domain and true
  originals.

---

## 10. Before you delete your source photo service account

- Confirm every gallery uploaded and opens at full resolution.
- Keep your original zip exports (and/or the `--backup-zips` bucket) — the
  generated `site/` holds web-sized images by default, not originals, unless
  you built with `--originals`.
- Only then cancel/delete the source account.

*Note: most export formats flatten folder hierarchies into flat albums, and
captions/tags typically don't survive the export — any titling you want lives
in your folder and file names going in.*
