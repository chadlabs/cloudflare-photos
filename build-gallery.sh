#!/bin/bash
#
# build-gallery.sh — Turn photo export .zip files into a ready-to-upload
# static photo gallery (resized web images + thumbnails + browsable HTML with
# a lightbox). Uses only macOS built-in tools (unzip + sips). No Node, no npm,
# nothing to compile.
#
# Run it from anywhere — all paths below resolve relative to this script's
# own location, not your current working directory:
#     chmod +x build-gallery.sh
#     ./build-gallery.sh [--skin NAME] [--originals] [--zip-dir DIR] [--title "Name"]
#
# Reads zip exports from --zip-dir (default: ~/Downloads) per albums.conf,
# organizes them into ./albums/, and generates a website in ./site/ (both
# relative to this script). Safe to re-run: images already resized are
# skipped, and a missing albums.conf gets a fresh starter template — see
# README-setup-guide.md for the full walkthrough.
#
# Zip directory:
#   Defaults to ~/Downloads. Override with --zip-dir DIR or ZIP_DIR=DIR if
#   your exports live somewhere else (e.g. an external drive or a shared
#   folder). This is where albums.conf's zip-basename field is resolved
#   against, and where --backup-zips in upload.sh looks too.
#
# Gallery title:
#   Defaults to "Photo Gallery". Override with --title "Some Name" or
#   GALLERY_TITLE="Some Name" — shown in the page <title> and the index
#   page's header.
#
# Custom skins:
#   ./build-gallery.sh --skin light      (or: SKIN=light ./build-gallery.sh)
#   See skins/README.md to add your own theme.
#
# Original downloads:
#   Off by default — the lightbox only ever ships the resized "large" image.
#   Pass --originals (or INCLUDE_ORIGINALS=1) to also publish each photo's
#   untouched original and show a "Download original" link in the lightbox.
#   It's only fetched if a visitor clicks it, but publishing it at all
#   roughly doubles what gets uploaded, since originals are much bigger than
#   the resized "large" tier — see README-setup-guide.md sec 6.3.
#
# Unlisted albums:
#   Any folder under albums/ is picked up automatically (drop one in by hand,
#   or add a line to albums.conf to have it unzipped for you). To keep an
#   album off the public index page while still publishing it at its normal
#   URL, add "unlisted" as a third-field attribute in albums.conf:
#       Some Zip|Some Album|unlisted
#   A folder with no zip to unzip can be marked the same way — just leave
#   the zip field blank:
#       |Some Manual Folder|unlisted
#
# Album ordering:
#   Albums are NOT listed alphabetically or by build date — the third field
#   in albums.conf also accepts a sort key (YYYY, YYYY-MM, or YYYY-MM-DD),
#   comma-combinable with "unlisted" in either order:
#       Some Zip|Some Album|2013-08
#       Some Zip|Some Album|unlisted,2013-08
#   An album with no sort key falls back to sorting by its own name (after
#   any dated albums, since digits sort before letters).
#
set -euo pipefail

PROJ="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
ALBUMS="$PROJ/albums"
SITE="$PROJ/site"
SKINS_DIR="$PROJ/skins"
CONF="$PROJ/albums.conf"
ZIP_DIR="${ZIP_DIR:-$HOME/Downloads}"
GALLERY_TITLE="${GALLERY_TITLE:-Photo Gallery}"
THUMB_PX=500      # thumbnail longest edge
LARGE_PX=1800     # lightbox / web image longest edge
SKIN="${SKIN:-default}"
INCLUDE_ORIGINALS="${INCLUDE_ORIGINALS:-0}"

while [ $# -gt 0 ]; do
  case "$1" in
    --skin) SKIN="$2"; shift 2 ;;
    --skin=*) SKIN="${1#--skin=}"; shift ;;
    --originals) INCLUDE_ORIGINALS=1; shift ;;
    --zip-dir) ZIP_DIR="$2"; shift 2 ;;
    --zip-dir=*) ZIP_DIR="${1#--zip-dir=}"; shift ;;
    --title) GALLERY_TITLE="$2"; shift 2 ;;
    --title=*) GALLERY_TITLE="${1#--title=}"; shift ;;
    -h|--help)
      echo "Usage: $0 [--skin NAME] [--originals] [--zip-dir DIR] [--title \"Name\"]"
      exit 0 ;;
    *) echo "Unknown option: $1 (see --help)"; exit 1 ;;
  esac
done

command -v sips  >/dev/null 2>&1 || { echo "This script needs macOS 'sips' (built in). Are you on a Mac?"; exit 1; }
command -v unzip >/dev/null 2>&1 || { echo "'unzip' not found."; exit 1; }

echo "==> SmugMug gallery builder (sips edition)"
echo

# ---------------------------------------------------------------------------
# 1. Unzip each export into one album folder (England 2016 = both parts merged)
# ---------------------------------------------------------------------------
mkdir -p "$ALBUMS"

unzip_one() {
  local zipbase="$1" album="$2"
  local zip="$ZIP_DIR/$zipbase.zip"
  if [ ! -f "$zip" ]; then echo "  !! missing: $zip (skipping)"; return; fi
  echo "  unzip '$zipbase' -> '$album'"
  mkdir -p "$ALBUMS/$album"
  unzip -o -q "$zip" -d "$ALBUMS/$album"
}

# albums.conf drives which zips get unzipped into which album folders, so new
# galleries can be added by editing that file — no script changes needed.
# Format: <zip-basename-without-.zip>|<Album Folder Name>|<attributes>
# Multiple lines can share the same Album Folder Name to merge multi-part
# exports (e.g. "Vacation-part-1" and "-part-2" both land in "Vacation").
# The third field is optional and holds a comma-separated attribute list:
# "unlisted" keeps the album off the index page, and a YYYY/YYYY-MM/YYYY-MM-DD
# token sets its sort position — either or both, in any order.
# albums.conf is personal/local (gitignored) — this template is only ever
# written once, the first time you run the script with none present.
if [ ! -f "$CONF" ]; then
  cat > "$CONF" <<CONFEOF
# albums.conf — one entry per line: <zip-basename>|<Album Name>|<attributes>
#
# <zip-basename> is a .zip file's name without the ".zip" extension, resolved
# against --zip-dir / \$ZIP_DIR (currently: $ZIP_DIR).
#
# The third field is optional and holds a comma-separated attribute list:
#
# "unlisted" keeps the album off the index page while still publishing it at
# its normal URL (shareable only via direct link, like a YouTube "unlisted"
# video). A folder that isn't unzipped from a zip (e.g. dropped straight
# into albums/) can be marked unlisted the same way — just leave the zip
# field blank:
#   Some Zip|Some Album|unlisted
#   |Some Manual Folder|unlisted
#
# A YYYY, YYYY-MM, or YYYY-MM-DD token sets where the album sorts (albums
# are NOT alphabetical or build-order by default). Combine with "unlisted"
# in either order. An album with no sort key falls back to sorting by its
# own name, after any dated albums:
#   Some Zip|Some Album|2013-08
#   Some Zip|Some Album|unlisted,2013-08
#
# Lines starting with # are ignored. Below is a commented-out example —
# uncomment and edit it, or add your own lines in the same format, for each
# zip export you drop in $ZIP_DIR.
#
# My Vacation 2024|My Vacation 2024|2024-07
CONFEOF
  echo "==> Created $CONF — edit it to add your own galleries, then re-run"
fi

echo "==> Unzipping exports listed in albums.conf..."
UNLISTED_ALBUMS=""
SORT_KEYS=""
while IFS='|' read -r zipbase album attrs; do
  case "$zipbase" in '#'*) continue ;; esac
  [ -z "$zipbase" ] && [ -z "$album" ] && continue
  zipbase="$(echo "$zipbase" | sed -E 's/^ +| +$//g')"
  album="$(echo "$album" | sed -E 's/^ +| +$//g')"
  [ -n "$zipbase" ] && unzip_one "$zipbase" "$album"
  # Field 3 is a comma-separated attribute list, classified by shape rather
  # than position, so "unlisted" and a sort key can appear alone or together
  # in either order without an empty placeholder field:
  #   Zip|Album|unlisted            Zip|Album|2013-08
  #   Zip|Album|unlisted,2013-08    Zip|Album|2013-08,unlisted
  while IFS= read -r tok; do
    tok="$(echo "$tok" | sed -E 's/^ +| +$//g')"
    [ -z "$tok" ] && continue
    toklc="$(echo "$tok" | tr '[:upper:]' '[:lower:]')"
    if [ "$toklc" = "unlisted" ]; then
      UNLISTED_ALBUMS="$UNLISTED_ALBUMS
$album"
    elif echo "$tok" | grep -Eq '^[0-9]{4}(-[0-9]{2}(-[0-9]{2})?)?$'; then
      SORT_KEYS="$SORT_KEYS$album	$tok
"
    fi
  done < <(echo "${attrs:-}" | tr ',' '\n')
done < "$CONF"

# Folders dropped directly into albums/ (no zip needed) are already picked up
# dynamically by the processing loop below — nothing to do here for those.
# To mark one unlisted, add a zip-less line for it to albums.conf (see above).

# ---------------------------------------------------------------------------
# 2. Flatten the extra nested subfolder SmugMug adds
# ---------------------------------------------------------------------------
echo "==> Flattening nested folders..."
for album in "$ALBUMS"/*/; do
  [ -d "$album" ] || continue
  # -f (not -n) so a re-run always syncs a freshly-unzipped nested copy back
  # onto the flattened top-level file, instead of silently skipping the move
  # and leaving two copies of every photo on disk.
  find "$album" -mindepth 2 -type f \
    \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' \) \
    -exec mv -f {} "$album" \; 2>/dev/null || true
  # Remove whatever nested directories are left (SmugMug's extra subfolder,
  # now empty of images) so re-running never accumulates duplicate copies.
  for sub in "$album"*/; do
    [ -d "$sub" ] || continue
    rm -rf "$sub"
  done
done

# ---------------------------------------------------------------------------
# 3. Helpers
# ---------------------------------------------------------------------------
slugify() { echo "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//'; }
htmlesc() { echo "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
urlenc()  { echo "$1" | sed 's/ /%20/g'; }

mkdir -p "$SITE/albums" "$SITE/media"

# CSS shared by every page — loaded from skins/<SKIN>.css, falling back to
# skins/default.css if the requested skin doesn't exist. See skins/README.md.
SKIN_FILE="$SKINS_DIR/$SKIN.css"
if [ ! -f "$SKIN_FILE" ]; then
  echo "  !! skin '$SKIN' not found at $SKIN_FILE — falling back to 'default'"
  SKIN="default"
  SKIN_FILE="$SKINS_DIR/default.css"
fi
[ -f "$SKIN_FILE" ] || { echo "No skin files found in $SKINS_DIR — reinstall skins/default.css."; exit 1; }
CSS="$(cat "$SKIN_FILE")"
echo "==> Using skin: $SKIN"

# Lightbox markup + script (used on album pages). The "Download original"
# link is populated per-photo from each thumbnail's data-original attribute,
# so the full-resolution file (see the "original" tier below) is only ever
# fetched if a visitor explicitly clicks it — not loaded up front like the
# thumb/large images are.
read -r -d '' LIGHTBOX <<'LBEOF' || true
<div id="lb"><span class="x">&times;</span><span class="p">&#10094;</span><img><a class="dl" download>Download original</a><span class="n">&#10095;</span></div>
<script>
(function(){var imgs=[].slice.call(document.querySelectorAll('.pgrid a')),i=0,
lb=document.getElementById('lb'),pic=lb.querySelector('img'),dl=lb.querySelector('.dl');
function show(n){i=(n+imgs.length)%imgs.length;pic.src=imgs[i].getAttribute('href');
var o=imgs[i].getAttribute('data-original');
if(o){dl.href=o;dl.style.display='';}else{dl.style.display='none';}
lb.style.display='flex';}
imgs.forEach(function(a,n){a.addEventListener('click',function(e){e.preventDefault();show(n);});});
lb.querySelector('.x').onclick=function(){lb.style.display='none';};
lb.querySelector('.n').onclick=function(e){e.stopPropagation();show(i+1);};
lb.querySelector('.p').onclick=function(e){e.stopPropagation();show(i-1);};
dl.onclick=function(e){e.stopPropagation();};
lb.onclick=function(e){if(e.target===lb)lb.style.display='none';};
document.addEventListener('keydown',function(e){if(lb.style.display!=='flex')return;
if(e.key==='Escape')lb.style.display='none';if(e.key==='ArrowRight')show(i+1);if(e.key==='ArrowLeft')show(i-1);});
})();
</script>
LBEOF

# Dark-mode toggle (button + scripts), shared markup used on every page.
# Inert by default (the button ships with inline display:none) — only skins
# that opt in, like skins/masonry.css, override that with !important to show
# and style it. THEME_INIT runs in <head> before paint so there's no flash of
# the wrong theme; it picks, in order: a saved localStorage choice, else the
# OS's prefers-color-scheme, else dark.
read -r -d '' THEME_INIT <<'THEMEINITEOF' || true
<script>(function(){var d=document.documentElement,k='gallery-theme',s=null;
try{s=localStorage.getItem(k);}catch(e){}
d.setAttribute('data-theme',s||((window.matchMedia&&matchMedia('(prefers-color-scheme: light)').matches)?'light':'dark'));
})();</script>
THEMEINITEOF

read -r -d '' THEME_TOGGLE <<'THEMEBTNEOF' || true
<button id="theme-toggle" type="button" aria-label="Toggle dark mode" style="display:none"></button>
<script>(function(){var k='gallery-theme',d=document.documentElement,b=document.getElementById('theme-toggle');
if(!b)return;
b.addEventListener('click',function(){var n=d.getAttribute('data-theme')==='dark'?'light':'dark';
d.setAttribute('data-theme',n);try{localStorage.setItem(k,n);}catch(e){}});
})();</script>
THEMEBTNEOF

# ---------------------------------------------------------------------------
# 4. Process albums: resize with sips, build per-album HTML
# ---------------------------------------------------------------------------
INDEX_CARDS=""
total_photos=0
unlisted_count=0

# Order albums by the sort key from albums.conf (see header comment above),
# falling back to the album's own name when no key is set — not just
# alphabetical glob order. This decides both the index page's order and the
# order album folders are worked on below.
ALBUM_ORDER=""
for album in "$ALBUMS"/*/; do
  [ -d "$album" ] || continue
  aname="$(basename "$album")"
  key="$(printf '%s' "$SORT_KEYS" | awk -F'\t' -v n="$aname" '$1==n{print $2; exit}')"
  [ -z "$key" ] && key="$aname"
  ALBUM_ORDER="$ALBUM_ORDER$key	$aname
"
done
ALBUM_ORDER="$(printf '%s' "$ALBUM_ORDER" | sort -f)"

echo "==> Resizing images and building album pages..."
while IFS=$'\t' read -r sortkey aname; do
  [ -z "$aname" ] && continue
  album="$ALBUMS/$aname/"
  [ -d "$album" ] || continue
  name="$aname"
  slug="$(slugify "$name")"
  mkdir -p "$SITE/media/$slug/thumb" "$SITE/media/$slug/large"
  [ "$INCLUDE_ORIGINALS" = "1" ] && mkdir -p "$SITE/media/$slug/original"

  # An album flagged "unlisted" in albums.conf still gets a full page
  # (reachable by direct link) but is left out of the public index grid below.
  unlisted=false
  if printf '%s\n' "$UNLISTED_ALBUMS" | grep -Fxq "$name"; then
    unlisted=true
  fi

  # collect images (sorted) — while-read keeps this compatible with macOS bash 3.2
  imgs=()
  while IFS= read -r f; do imgs+=("$f"); done < <(find "$album" -maxdepth 1 -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' \) | sort)
  [ "${#imgs[@]}" -gt 0 ] || { echo "  (skip empty) $name"; continue; }

  page="$SITE/albums/$slug.html"
  {
    echo "<!doctype html><html lang=en><head><meta charset=utf-8>"
    echo "<meta name=viewport content=\"width=device-width,initial-scale=1\">"
    # Cloudflare doesn't expose a directory listing, so an unlisted album is
    # already unreachable without its exact URL — this just stops it from
    # getting indexed (and so surfaced in search results) if that URL ever
    # leaks. It does not restrict who can load the page directly.
    $unlisted && echo "<meta name=robots content=\"noindex\">"
    echo "<title>$(htmlesc "$name") — $(htmlesc "$GALLERY_TITLE")</title><style>$CSS</style>$THEME_INIT</head><body>"
    echo "<header><a href=\"../index.html\">&larr; All albums</a><h1>$(htmlesc "$name")</h1>$THEME_TOGGLE</header>"
    echo "<div class=wrap><div class=pgrid>"
  } > "$page"

  cover=""
  n=0
  for img in "${imgs[@]}"; do
    base="$(basename "$img")"
    thumb="$SITE/media/$slug/thumb/$base"
    large="$SITE/media/$slug/large/$base"
    [ -f "$thumb" ] || sips -Z "$THUMB_PX" "$img" --out "$thumb" >/dev/null 2>&1 || continue
    [ -f "$large" ] || sips -Z "$LARGE_PX" "$img" --out "$large" >/dev/null 2>&1 || true
    ebase="$(urlenc "$base")"
    origattr=""
    if [ "$INCLUDE_ORIGINALS" = "1" ]; then
      orig="$SITE/media/$slug/original/$base"
      # -c clones on APFS (instant, no extra disk used locally) and falls
      # back to a normal copy elsewhere; either way R2 still stores the
      # full bytes once uploaded.
      [ -f "$orig" ] || cp -c "$img" "$orig" 2>/dev/null || cp "$img" "$orig"
      origattr=" data-original=\"../media/$slug/original/$ebase\""
    fi
    echo "<a href=\"../media/$slug/large/$ebase\"$origattr><img loading=lazy src=\"../media/$slug/thumb/$ebase\"></a>" >> "$page"
    [ -z "$cover" ] && cover="media/$slug/thumb/$ebase"
    n=$((n+1))
  done

  echo "</div></div>$LIGHTBOX</body></html>" >> "$page"
  total_photos=$((total_photos+n))

  if $unlisted; then
    unlisted_count=$((unlisted_count+1))
    printf "   %-32s %5s photos  [unlisted]\n" "$name" "$n"
  else
    printf "   %-32s %5s photos\n" "$name" "$n"
    INDEX_CARDS="$INDEX_CARDS<a class=card href=\"albums/$slug.html\"><img loading=lazy src=\"$cover\"><span class=cap>$(htmlesc "$name")<small>$n photos</small></span></a>"
  fi
done <<< "$ALBUM_ORDER"

# ---------------------------------------------------------------------------
# 5. Build the index page
# ---------------------------------------------------------------------------
{
  echo "<!doctype html><html lang=en><head><meta charset=utf-8>"
  echo "<meta name=viewport content=\"width=device-width,initial-scale=1\">"
  echo "<title>$(htmlesc "$GALLERY_TITLE")</title><style>$CSS</style>$THEME_INIT</head><body>"
  echo "<header><h1>$(htmlesc "$GALLERY_TITLE")</h1>$THEME_TOGGLE</header>"
  echo "<div class=wrap><div class=grid>$INDEX_CARDS</div></div></body></html>"
} > "$SITE/index.html"

echo
echo "======================================================================"
echo "Done. $total_photos photos across the albums above."
if [ "$unlisted_count" -gt 0 ]; then
  echo "($unlisted_count unlisted — built but left off the index page.)"
fi
echo "Skin: $SKIN (change with --skin NAME, see skins/README.md)"
echo "Gallery site: $SITE"
echo
echo "Preview it:   open \"$SITE/index.html\""
echo
echo "Upload:       ./upload.sh   (see README-setup-guide.md sec 4 for one-time setup)"
echo "======================================================================"
