#!/usr/bin/env bash
#
# Uploads the AppImage in dist/linux to the public bucket, under a path
# derived from the pubspec version, and refreshes the "preview" entry in
# downloads/linux.json. The Linux counterpart of tool/publish_dist.sh, with
# the same gates; .github/workflows/release.yml runs it.
#
# This does NOT touch the appcast. The uploaded build is reachable through its
# direct URL (printed at the end) so it can be tested first;
# tool/linux/promote_release.sh is what makes it the live update for installed
# copies.
#
# Object names are immutable: every upload uses --if-generation-match=0, so a
# name collision fails instead of overwriting. Re-running with the SAME bytes
# is fine — the upload is recognised and skipped. Different bytes under the
# same name need a new build number (make set_version V=build).
#
# The build number is pubspec.yaml's +N, the macOS counter
# (specs/linux_appimage.md, B4). Runs on Linux only: it reads the version out
# of the AppImage by running it (--appimage-extract).
#
# Usage:
#   tool/linux/publish_release.sh [--dry-run] [--bucket=NAME]
#                                 [--impersonate-service-account=SA]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tool/lib/pubspec_version.sh
source "$ROOT_DIR/tool/lib/pubspec_version.sh"
DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist/linux}"
BUCKET="${BUCKET:-serverpod-appstudio-toolchain}"
APPCAST_PATH="appcast/linux/appcast.xml"
DRY_RUN=0
IMPERSONATE=""

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --bucket=*) BUCKET="${arg#*=}" ;;
    --impersonate-service-account=*) IMPERSONATE="${arg#*=}" ;;
    *) echo "Unknown argument: $arg" >&2; exit 1 ;;
  esac
done

if [[ "$(uname -s)" != Linux ]]; then
  echo "publish_release.sh runs on Linux only: it runs the AppImage to read" \
    "its version." >&2
  exit 1
fi

# shellcheck source=tool/lib/bucket_urls.sh
source "$ROOT_DIR/tool/lib/bucket_urls.sh"
# The gate and the verification read the origin; the URL printed at the end
# is the one a person would hand out, so it is the CDN's. ORIGIN_BASE_URL in
# the environment stands in for the bucket in a dry-run test; a release never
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

read -r APP_VERSION BUILD_NUMBER <<<"$(read_pubspec_version "$ROOT_DIR/pubspec.yaml")"
OBJECT_NAME="AppStudio-$APP_VERSION-x86_64.AppImage"
OBJECT_PATH="releases/linux/$APP_VERSION/b$BUILD_NUMBER/$OBJECT_NAME"
APPIMAGE="$DIST_DIR/$OBJECT_NAME"

if [[ ! -f "$APPIMAGE" ]]; then
  echo "error: no AppImage at $APPIMAGE" >&2
  echo "Run 'make appimage' first." >&2
  exit 1
fi

echo "==> Publishing App Studio $APP_VERSION (build $BUILD_NUMBER, Linux x86_64)"
echo "    from  $APPIMAGE"
echo "    to    gs://$BUCKET/$OBJECT_PATH"
echo "    size  $(du -h "$APPIMAGE" | cut -f1)"

# ---------------------------------------------------------------------------
# A build with no feed or no key never checks for updates, so whoever installs
# it is stranded on it. release_plan.sh skips Linux in that state; this is the
# same rule for a run by hand.
# ---------------------------------------------------------------------------
if ! python3 -c '
import json, sys
c = json.load(open(sys.argv[1]))
sys.exit(0 if c.get("appcastUrl") and c.get("eddsaPublicKey") else 1)
' "$ROOT_DIR/linux/release.json"; then
  echo "error: linux/release.json has no appcastUrl or eddsaPublicKey." >&2
  echo "A build without them could never update; see specs/release_ci.md." >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# Installed copies order releases by build number alone. One that repeats or
# goes backwards is never offered, and an immutable object cannot be fixed.
# ---------------------------------------------------------------------------
echo
echo "==> Checking the build number is newer than everything in the Linux appcast"
PUBLISHED_MAX="$(published_max_build "$ORIGIN_BASE_URL$APPCAST_PATH")"
echo "    pubspec build $BUILD_NUMBER, highest promoted $PUBLISHED_MAX"
assert_build_is_newer "$BUILD_NUMBER" "$PUBLISHED_MAX"

# ---------------------------------------------------------------------------
# The AppImage must contain the version it is about to be published as: a
# stale one from an older build would otherwise be served under a new number.
# ---------------------------------------------------------------------------
echo
echo "==> Checking the AppImage's contents match pubspec"
[[ -x "$APPIMAGE" ]] || chmod +x "$APPIMAGE"
UNPACK="$(mktemp -d)"
cleanup() { rm -rf "$UNPACK"; }
trap cleanup EXIT
(cd "$UNPACK" && "$APPIMAGE" --appimage-extract \
  usr/lib/appstudio/data/flutter_assets/version.json > /dev/null)
VERSION_JSON="$UNPACK/squashfs-root/usr/lib/appstudio/data/flutter_assets/version.json"
if [[ ! -f "$VERSION_JSON" ]]; then
  echo "error: no version.json inside the AppImage" >&2
  exit 1
fi
read -r IMAGE_VERSION IMAGE_BUILD < <(python3 -c '
import json, sys
v = json.load(open(sys.argv[1]))
print(v["version"], v["build_number"])' "$VERSION_JSON")
echo "    AppImage reports $IMAGE_VERSION (build $IMAGE_BUILD)"
if [[ "$IMAGE_VERSION" != "$APP_VERSION" || "$IMAGE_BUILD" != "$BUILD_NUMBER" ]]; then
  echo "error: the AppImage is $IMAGE_VERSION+$IMAGE_BUILD but pubspec.yaml says" \
    "$APP_VERSION+$BUILD_NUMBER. Run 'make appimage' again." >&2
  exit 1
fi
cleanup
trap - EXIT

SHA256="$(sha256sum "$APPIMAGE" | awk '{print $1}')"
BYTES="$(stat -c %s "$APPIMAGE")"
echo
echo "    sha256 $SHA256"

if [[ "$DRY_RUN" == "1" ]]; then
  echo
  echo "==> Dry run: nothing uploaded."
  exit 0
fi

# A re-run for bytes already in the bucket is fine; the same PATH holding
# DIFFERENT bytes means a rebuilt AppImage and needs a new build number.
ALREADY_PUBLISHED="$(
  curl -fsSL "$ORIGIN_BASE_URL$OBJECT_PATH.sha256" 2>/dev/null \
    | awk '{print $1; exit}' || true
)"
if [[ -n "$ALREADY_PUBLISHED" && "$ALREADY_PUBLISHED" != "$SHA256" ]]; then
  echo "error: gs://$BUCKET/$OBJECT_PATH already exists with different bytes." >&2
  echo "Published objects are immutable — bump the build number:" >&2
  echo "  make set_version V=build" >&2
  exit 1
fi

echo
if [[ -n "$ALREADY_PUBLISHED" ]]; then
  echo "==> Already uploaded (byte-identical) — skipping the upload"
else
  echo "==> Uploading"
  # --if-generation-match=0: only if the object does not exist yet.
  gcloud_storage cp "$APPIMAGE" "gs://$BUCKET/$OBJECT_PATH" \
    --if-generation-match=0 \
    --cache-control="public, max-age=31536000, immutable" \
    --content-type="application/vnd.appimage"

  SUMS="$(mktemp)"
  printf '%s  %s\n' "$SHA256" "$OBJECT_NAME" >"$SUMS"
  gcloud_storage cp "$SUMS" "gs://$BUCKET/$OBJECT_PATH.sha256" \
    --if-generation-match=0 \
    --cache-control="public, max-age=31536000, immutable" \
    --content-type="text/plain"
  rm -f "$SUMS"
fi

echo
echo "==> Verifying the upload"
CHECK="$(mktemp)"
curl -fsSL "$ORIGIN_BASE_URL$OBJECT_PATH" -o "$CHECK"
ACTUAL="$(sha256sum "$CHECK" | awk '{print $1}')"
rm -f "$CHECK"
if [[ "$ACTUAL" != "$SHA256" ]]; then
  echo "error: uploaded object hashes $ACTUAL, expected $SHA256" >&2
  exit 1
fi
echo "    ok ($BYTES bytes)"

# The website's "preview" pointer follows the newest upload.
echo
"$ROOT_DIR/tool/publish_downloads.sh" --platform=linux --bucket="$BUCKET" \
  ${IMPERSONATE:+--impersonate-service-account="$IMPERSONATE"}

echo
echo "Uploaded, NOT yet in the appcast — installed copies are untouched."
echo
echo "Test this build on a clean Linux:"
echo "  $PUBLIC_BASE_URL$OBJECT_PATH"
echo
echo "When it checks out, make it the live update with the Promote workflow"
echo "(or tool/linux/promote_release.sh)."
