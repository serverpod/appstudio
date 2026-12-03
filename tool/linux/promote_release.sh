#!/usr/bin/env bash
#
# Promotes the uploaded AppImage pubspec.yaml names into the Linux appcast —
# the moment installed copies start offering it. The Linux counterpart of
# tool/publish_appcast.sh; .github/workflows/promote.yml runs it after a
# `production` reviewer approves.
#
#   1. Downloads the AppImage from the bucket ORIGIN, checks it against its
#      .sha256 sidecar and makes it executable: what is signed is exactly the
#      object users download, never a file from dist/.
#   2. Reads the live appcast uncached from the origin, or starts a new one.
#   3. Signs and inserts the item with tool/linux/appcast.sh, which verifies
#      the signature against eddsaPublicKey in linux/release.json — the key
#      installed copies carry — and refuses a build the feed has passed.
#   4. Uploads the appcast (max-age=300) and invalidates it at the edge.
#   5. Catches the latest entry of downloads/linux.json up.
#
# The key is the Linux one, PEM, as `openssl genpkey -algorithm ed25519`
# writes it — never the Sparkle or WinSparkle key. It must be outside the
# checkout; CI writes it to the runner's temp directory and deletes it after.
#
# Runs on Linux only (appcast.sh runs the AppImage to read its version), with
# OpenSSL 3, python3 and GNU coreutils.
#
# Usage:
#   tool/linux/promote_release.sh --key=<private.pem> [--dry-run]
#                                 [--bucket=NAME]
#                                 [--impersonate-service-account=SA]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tool/lib/pubspec_version.sh
source "$ROOT_DIR/tool/lib/pubspec_version.sh"
BUCKET="${BUCKET:-serverpod-appstudio-toolchain}"
APPCAST_PATH="appcast/linux/appcast.xml"
KEY_FILE=""
DRY_RUN=0
IMPERSONATE=""

for arg in "$@"; do
  case "$arg" in
    --key=*) KEY_FILE="${arg#*=}" ;;
    --dry-run) DRY_RUN=1 ;;
    --bucket=*) BUCKET="${arg#*=}" ;;
    --impersonate-service-account=*) IMPERSONATE="${arg#*=}" ;;
    *) echo "Unknown argument: $arg" >&2; exit 1 ;;
  esac
done

if [[ "$(uname -s)" != Linux ]]; then
  echo "promote_release.sh runs on Linux only: appcast.sh runs the AppImage" \
    "to read its version." >&2
  exit 1
fi
for cmd in curl openssl python3 sha256sum base64; do
  command -v "$cmd" >/dev/null || { echo "Missing on this machine: $cmd" >&2; exit 1; }
done

# shellcheck source=tool/lib/bucket_urls.sh
source "$ROOT_DIR/tool/lib/bucket_urls.sh"
# The feed and its enclosures are user-facing, so they carry the CDN host.
# Every read that decides something reads the origin. ORIGIN_BASE_URL in the
# environment stands in for the bucket in a dry-run test; a release never
# sets it. See tool/lib/bucket_urls.sh.
ORIGIN_BASE_URL="${ORIGIN_BASE_URL:-$(origin_base_url "$BUCKET")}"
PUBLIC_BASE_URL="$(public_base_url "$BUCKET")"

gcloud_storage() {
  if [[ -n "$IMPERSONATE" ]]; then
    gcloud storage "$@" --impersonate-service-account="$IMPERSONATE"
  else
    gcloud storage "$@"
  fi
}

# ---------------------------------------------------------------------------
# The private key: present, and never inside the checkout, where it is one
# `git add -A` from public. Whoever holds it can ship an update every
# installed copy accepts and runs.
# ---------------------------------------------------------------------------
if [[ -z "$KEY_FILE" || ! -s "$KEY_FILE" ]]; then
  echo "error: --key=<private.pem> names no key: ${KEY_FILE:-(none)}" >&2
  exit 1
fi
KEY_FILE="$(cd "$(dirname "$KEY_FILE")" && pwd)/$(basename "$KEY_FILE")"
if [[ "$KEY_FILE" == "$ROOT_DIR"/* ]]; then
  echo "error: the key is inside the repo: $KEY_FILE" >&2
  echo "Keep the private key outside the checkout." >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# The key that signs must be the key that ships, and the feed this writes
# must be the feed the builds read. appcast.sh falls back to the key's own
# public half when linux/release.json has none (for a local feed); here that
# would "verify" a signature no installed copy can check, so both are
# required.
# ---------------------------------------------------------------------------
read -r SHIPPED_KEY SHIPPED_FEED < <(python3 -c '
import json, sys
c = json.load(open(sys.argv[1]))
print(c.get("eddsaPublicKey") or "-", c.get("appcastUrl") or "-")
' "$ROOT_DIR/linux/release.json")
if [[ "$SHIPPED_KEY" == - || "$SHIPPED_FEED" == - ]]; then
  echo "error: linux/release.json has no eddsaPublicKey or appcastUrl." >&2
  echo "No build could check or even find this update; see specs/release_ci.md." >&2
  exit 1
fi
SIGNING_KEY="$(openssl pkey -in "$KEY_FILE" -pubout -outform DER | tail -c 32 | base64 -w0)"
if [[ "$SIGNING_KEY" != "$SHIPPED_KEY" ]]; then
  echo "error: the signing key does not match eddsaPublicKey in linux/release.json." >&2
  echo "  Signing:  $SIGNING_KEY" >&2
  echo "  Shipped:  $SHIPPED_KEY" >&2
  echo "Publishing would produce updates every installed copy rejects." >&2
  exit 1
fi
echo "==> Signing key matches the one shipped in the app"

FEED_URL="$PUBLIC_BASE_URL$APPCAST_PATH"
if [[ "$SHIPPED_FEED" != "$FEED_URL" ]]; then
  if [[ "$BUCKET" == "$PRODUCTION_BUCKET" ]]; then
    echo "error: builds read their updates from $SHIPPED_FEED" >&2
    echo "(linux/release.json), but this would publish $FEED_URL." >&2
    exit 1
  fi
  # A staging bucket is served from its origin, never the CDN.
  echo "    note: test bucket — builds read $SHIPPED_FEED, not this feed"
fi

# ---------------------------------------------------------------------------
# What is promoted: exactly what pubspec.yaml names, already uploaded.
# ---------------------------------------------------------------------------
read -r APP_VERSION BUILD_NUMBER <<<"$(read_pubspec_version "$ROOT_DIR/pubspec.yaml")"
OBJECT_NAME="AppStudio-$APP_VERSION-x86_64.AppImage"
OBJECT_PATH="releases/linux/$APP_VERSION/b$BUILD_NUMBER/$OBJECT_NAME"
NEW_URL="$PUBLIC_BASE_URL$OBJECT_PATH"

echo
echo "==> Promoting App Studio $APP_VERSION (build $BUILD_NUMBER) into the Linux appcast"

WORK="$(mktemp -d)"
KEEP_WORK=0
trap '[[ "$KEEP_WORK" == 1 ]] || rm -rf "$WORK"' EXIT

# The live feed, from the origin and past every cache: it is the document
# being edited, and a stale copy would silently drop a release.
FEED="$WORK/appcast.xml"
EXISTING="$WORK/existing.xml"
if fetch_uncached "$ORIGIN_BASE_URL$APPCAST_PATH" >"$EXISTING" && [[ -s "$EXISTING" ]]; then
  cp "$EXISTING" "$FEED"
  FEED_MAX="$(sparkle_max_build <"$EXISTING")"
  echo "    the appcast serves up to build $FEED_MAX"
else
  rm -f "$EXISTING"
  FEED_MAX=0
  echo "    no appcast published yet: starting one"
fi

if [[ -f "$EXISTING" ]] \
  && grep -Eq "sparkle:version=\"$BUILD_NUMBER\"" "$EXISTING"; then
  echo "    build $BUILD_NUMBER is already in the appcast — nothing to promote."
  if [[ "$DRY_RUN" != 1 ]]; then
    # Re-running after a half-finished promote: catch the pointer up too.
    "$ROOT_DIR/tool/publish_downloads.sh" --platform=linux --bucket="$BUCKET" \
      ${IMPERSONATE:+--impersonate-service-account="$IMPERSONATE"}
  fi
  exit 0
fi
assert_build_is_newer "$BUILD_NUMBER" "$FEED_MAX"

# ---------------------------------------------------------------------------
# The bytes to sign come from the bucket and must be the upload they claim to be.
# ---------------------------------------------------------------------------
echo
echo "==> Fetching the uploaded AppImage"
APPIMAGE="$WORK/$OBJECT_NAME"
if ! curl -fsSL "$ORIGIN_BASE_URL$OBJECT_PATH" -o "$APPIMAGE"; then
  echo "error: nothing is uploaded at $ORIGIN_BASE_URL$OBJECT_PATH" >&2
  echo "Run the Release workflow (or tool/linux/publish_release.sh) first." >&2
  exit 1
fi
EXPECTED_SHA="$(
  curl -fsSL "$ORIGIN_BASE_URL$OBJECT_PATH.sha256" | awk '{print $1; exit}'
)" || true
if [[ -z "$EXPECTED_SHA" ]]; then
  echo "error: no .sha256 sidecar next to the uploaded AppImage" >&2
  exit 1
fi
ACTUAL_SHA="$(sha256sum "$APPIMAGE" | awk '{print $1}')"
if [[ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]]; then
  echo "error: the uploaded AppImage hashes $ACTUAL_SHA but its sidecar says $EXPECTED_SHA" >&2
  exit 1
fi
chmod +x "$APPIMAGE"
echo "    sha256 verified against the published sidecar"

# ---------------------------------------------------------------------------
# Sign and insert. appcast.sh reads the version and build out of the
# AppImage, so the item cannot describe it as another build.
# ---------------------------------------------------------------------------
echo
"$ROOT_DIR/tool/linux/appcast.sh" --key "$KEY_FILE" --url "$NEW_URL" \
  --feed "$FEED" "$APPIMAGE"

# Check the feed says exactly what we mean to publish: the new item first,
# for this build, this URL, this length, signed; every earlier item carried
# over unchanged.
echo
echo "==> Checking the feed"
python3 - "$FEED" "${EXISTING:-}" "$NEW_URL" "$BUILD_NUMBER" \
  "$(stat -c %s "$APPIMAGE")" <<'PY'
import os, sys
import xml.etree.ElementTree as ET

feed, old, url, build, length = sys.argv[1:6]
S = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"


def items(path):
    out = []
    for item in ET.parse(path).getroot().find("channel").findall("item"):
        e = item.find("enclosure")
        if e is None:
            sys.exit("error: an item has no enclosure")
        out.append({
            "url": e.get("url"),
            "build": e.get(S + "version"),
            "version": e.get(S + "shortVersionString"),
            "os": e.get(S + "os"),
            "signature": e.get(S + "edSignature"),
            "length": e.get("length"),
        })
    return out


new = items(feed)
before = items(old) if old and os.path.exists(old) else []
if not new:
    sys.exit("error: the feed has no items")
top = new[0]
expected = {"url": url, "build": build, "os": "linux-x86_64", "length": length}
for key, value in expected.items():
    if top[key] != value:
        sys.exit(f"error: the new item's {key} is {top[key]!r}, expected {value!r}")
if not top["signature"]:
    sys.exit("error: the new item is not signed")
if new[1:] != before:
    sys.exit("error: the earlier items did not come through unchanged")
for item in new:
    print(f"    {item['version']} (build {item['build']})  {item['url']}")
print(f"    {len(new)} signed item(s)")
PY

if [[ "$DRY_RUN" == "1" ]]; then
  KEEP_WORK=1
  echo
  echo "==> Dry run: not uploaded. The feed is at $FEED"
  exit 0
fi

# ---------------------------------------------------------------------------
# Upload. Deliberately without --if-generation-match=0: this object is meant
# to be replaced. Short max-age, as for the other appcasts.
# ---------------------------------------------------------------------------
echo
echo "==> Uploading the appcast"
gcloud_storage cp "$FEED" "gs://$BUCKET/$APPCAST_PATH" \
  --cache-control="public, max-age=300, must-revalidate" \
  --content-type="application/xml"

invalidate_cdn_path "$BUCKET" "/$APPCAST_PATH" \
  ${IMPERSONATE:+--impersonate-service-account="$IMPERSONATE"}

echo
echo "==> Verifying the published feed"
# From the origin, uncached: the edge may serve the old feed until the
# asynchronous invalidation lands, and what must be true now is that the
# bucket holds this one.
CHECK="$WORK/published.xml"
for attempt in 1 2 3 4 5; do
  fetch_uncached "$ORIGIN_BASE_URL$APPCAST_PATH" >"$CHECK" || true
  if diff -q "$FEED" "$CHECK" >/dev/null 2>&1; then
    break
  fi
  if [[ "$attempt" == 5 ]]; then
    echo "error: the published feed differs from what was generated" >&2
    diff "$FEED" "$CHECK" | head -20 >&2
    exit 1
  fi
  echo "    not visible yet (attempt $attempt), retrying"
  sleep 3
done

# The new enclosure must be fetchable where users fetch it, or the update
# check offers a download that fails. Releases are immutable and negative
# caching is off, so there is no cached 404 to trip over.
if ! curl -fsSL -I "$NEW_URL" >/dev/null 2>&1; then
  echo "error: enclosure is not reachable: $NEW_URL" >&2
  exit 1
fi
echo "    ok $NEW_URL"

echo
"$ROOT_DIR/tool/publish_downloads.sh" --platform=linux --bucket="$BUCKET" \
  ${IMPERSONATE:+--impersonate-service-account="$IMPERSONATE"}

echo
echo "Published: $FEED_URL"
echo "App Studio $APP_VERSION (build $BUILD_NUMBER) is now live for Linux updates."
