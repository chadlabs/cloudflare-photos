#!/bin/bash
#
# upload.sh — Push your generated gallery (and optionally your original zips)
# to a Cloudflare R2 bucket using rclone.
#
# Run it from anywhere — all paths below resolve relative to this script's
# own location, not your current working directory — AFTER build-gallery.sh
# has produced ./site :
#     chmod +x upload.sh
#     ./upload.sh                            # uploads the gallery site
#     ./upload.sh --backup-zips              # also backs up your raw .zip
#                                             # exports to a separate PRIVATE
#                                             # bucket (see NOTE below)
#     ./upload.sh --zip-dir DIR              # zips live somewhere other than
#                                             # ~/Downloads (only matters
#                                             # together with --backup-zips)
#
# NOTE: --backup-zips here is unrelated to build-gallery.sh's --originals
# flag. build-gallery.sh --originals bakes full-resolution per-photo files
# into site/ for the lightbox's "Download original" button — those are part
# of the public gallery bucket and always upload with the main step below,
# no flag needed here. --backup-zips is a totally separate, optional copy of
# your original *.zip exports (not the generated site) into a second bucket
# you'd keep private, purely as an off-machine disaster-recovery backup.
#
# This script contains NO secrets. Your R2 keys live in rclone's own config,
# which you create once with `rclone config` (see SETUP below).
#
# Bucket names / rclone remote name default to the values below but can be
# overridden without editing this file, e.g.:
#     R2_BUCKET=my-photos R2_ORIG_BUCKET=my-photos-originals ./upload.sh
#
set -euo pipefail

# ---- Edit these defaults, or override via the env vars named alongside ----
REMOTE="${R2_REMOTE:-r2}"                          # rclone remote name you created
BUCKET="${R2_BUCKET:-photo-gallery}"               # R2 bucket for the public gallery
ORIG_BUCKET="${R2_ORIG_BUCKET:-${BUCKET}-originals}"  # R2 bucket for zip backups (optional)
# -----------------------------------------------------------------------------

PROJ="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
SITE="$PROJ/site"
CONF="$PROJ/albums.conf"
ZIP_DIR="${ZIP_DIR:-$HOME/Downloads}"

while [ $# -gt 0 ]; do
  case "$1" in
    --backup-zips) BACKUP_ZIPS=1; shift ;;
    --zip-dir) ZIP_DIR="$2"; shift 2 ;;
    --zip-dir=*) ZIP_DIR="${1#--zip-dir=}"; shift ;;
    -h|--help) echo "Usage: $0 [--backup-zips] [--zip-dir DIR]"; exit 0 ;;
    *) echo "Unknown option: $1 (see --help)"; exit 1 ;;
  esac
done
BACKUP_ZIPS="${BACKUP_ZIPS:-0}"

# ---------------------------------------------------------------------------
# Prerequisite: rclone
# ---------------------------------------------------------------------------
if ! command -v rclone >/dev/null 2>&1; then
  echo "rclone is not installed."
  if command -v brew >/dev/null 2>&1; then
    echo "Installing with Homebrew..."
    brew install rclone
  else
    echo "Install Homebrew (https://brew.sh) then run: brew install rclone"
    exit 1
  fi
fi

# ---------------------------------------------------------------------------
# Check the rclone remote exists; if not, print SETUP instructions and stop
# ---------------------------------------------------------------------------
if ! rclone listremotes 2>/dev/null | grep -q "^${REMOTE}:"; then
  cat <<SETUP

  No rclone remote named "${REMOTE}" found yet. Set it up once:

    1. In the Cloudflare dashboard: R2 -> Manage R2 API Tokens -> Create API Token
       Permissions: "Object Read & Write". Copy the Access Key ID, Secret Access
       Key, and your Account ID.

    2. Run:  rclone config
       - n) New remote
       - name>            ${REMOTE}
       - Storage>         s3
       - provider>        Cloudflare
       - access_key_id>   <paste Access Key ID>
       - secret_access_key> <paste Secret Access Key>
       - region>          auto
       - endpoint>        https://<ACCOUNT_ID>.r2.cloudflarestorage.com
       - leave the rest default, then q) Quit

    3. Re-run ./upload.sh

  (Your keys are stored by rclone, not in this script. Keep them in your
   password manager too.)

SETUP
  exit 1
fi

# ---------------------------------------------------------------------------
# Upload the gallery site
# ---------------------------------------------------------------------------
if [ ! -d "$SITE" ]; then
  echo "No site/ folder found at $SITE — run ./build-gallery.sh first."
  exit 1
fi

# A per-photo "original" folder means build-gallery.sh was run with
# --originals — those full-resolution files are part of the site and always
# upload with it below (no flag here controls that), but they make this a
# much bigger transfer than usual, so flag it up front rather than let a
# multi-GB upload start as a surprise.
orig_dirs=$(find "$SITE/media" -maxdepth 2 -type d -name original 2>/dev/null || true)
if [ -n "$orig_dirs" ]; then
  orig_size=$(echo "$orig_dirs" | xargs du -ch 2>/dev/null | tail -1 | cut -f1)
  echo "==> Heads up: full-resolution originals are included (~${orig_size}) —"
  echo "    site/ was built with --originals, so this upload is much bigger"
  echo "    than usual. Ctrl-C now if that wasn't intended."
  echo
fi

echo "==> Uploading gallery -> ${REMOTE}:${BUCKET}"
echo "    (rclone only transfers new/changed files, so re-runs are fast)"

# Two passes with different Cache-Control lifetimes, not one blanket header:
# images at a given path never change once build-gallery.sh creates them (it
# skips resizing a photo that's already there), so they're safe to cache
# hard — this is what actually fixes the R2 dev-URL waterfall from stacking
# up again on repeat visits. Pages DO change (new/reordered/renamed albums),
# so they get a short cache instead of also being locked in for a month.
echo "    - images (long cache — safe, these don't change once built)"
rclone copy "$SITE/media" "${REMOTE}:${BUCKET}/media" --progress --transfers 16 --checkers 32 \
  --exclude ".DS_Store" \
  --header-upload "Cache-Control: public, max-age=2592000"

echo "    - pages (short cache — so album/ordering edits show up quickly)"
rclone copy "$SITE" "${REMOTE}:${BUCKET}" --progress --transfers 16 --checkers 32 \
  --exclude "media/**" --exclude ".DS_Store" \
  --header-upload "Cache-Control: public, max-age=300, must-revalidate"

# ---------------------------------------------------------------------------
# Optional: back up your raw SmugMug .zip exports (not the generated site)
# to a second, private bucket — purely an off-machine disaster-recovery
# copy, unrelated to what's published in the gallery bucket above.
# ---------------------------------------------------------------------------
if [ "$BACKUP_ZIPS" = "1" ]; then
  echo
  echo "==> Backing up zip exports from $ZIP_DIR -> ${REMOTE}:${ORIG_BUCKET}"
  echo "    Make sure the '${ORIG_BUCKET}' bucket exists (keep it PRIVATE)."
  if [ ! -f "$CONF" ]; then
    echo "    No albums.conf found at $CONF — nothing to back up. Run"
    echo "    build-gallery.sh at least once first."
  else
    # Zip basenames come from albums.conf (field 1) so this list never drifts
    # out of sync with whatever galleries build-gallery.sh actually knows about.
    while IFS='|' read -r zipbase _rest; do
      case "$zipbase" in '#'*) continue ;; esac
      zipbase="$(echo "$zipbase" | sed -E 's/^ +| +$//g')"
      [ -z "$zipbase" ] && continue
      if [ -f "$ZIP_DIR/$zipbase.zip" ]; then
        rclone copyto "$ZIP_DIR/$zipbase.zip" "${REMOTE}:${ORIG_BUCKET}/$zipbase.zip" --progress
      fi
    done < "$CONF"
  fi
fi

echo
echo "======================================================================"
echo "Upload complete."
echo
echo "Next, make the gallery public with your own URL:"
echo "  Cloudflare dashboard -> R2 -> ${BUCKET} -> Settings -> Custom Domains"
echo "  -> Connect Domain (e.g. photos.yourname.com)."
echo
echo "Or use the bucket's free r2.dev public URL for a quick test."
echo "See README-setup-guide.md sec 4 for details."
echo "======================================================================"
