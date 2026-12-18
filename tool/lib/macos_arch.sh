# shellcheck shell=bash
#
# Where each macOS architecture's release lives in the bucket.
#
# App Studio ships two macOS builds, because CEF does. One is arm64, for Apple
# silicon, and one is x86_64, for Intel. The CEF podspec builds for the host
# alone (packages/webview_cef/macos/webview_cef.podspec). The two builds share
# pubspec.yaml's version and build number and the Sparkle key. Everything else
# is one per architecture:
#
#   arm64    releases/macos/<version>/b<build>/AppStudio-<version>-arm64.zip
#            appcast/macos/appcast.xml            downloads/macos.json
#   x86_64   releases/macos/<version>/b<build>/AppStudio-<version>-x86_64.zip
#            appcast/macos-x86_64/appcast.xml     downloads/macos-x86_64.json
#
# Two feeds, not one feed with two items per release. Sparkle can require
# Apple silicon of an item. That is sparkle:hardwareRequirements, which
# generate_appcast writes for an arm64-only bundle. It has no way to require
# Intel. An Intel item in the arm64 feed would be offered to every Apple
# silicon install, and between two items of one build number Sparkle takes
# whichever comes first in the file.
#
# The arm64 paths name no architecture, and must stay as they are. Every copy
# installed before there was an Intel build has that feed compiled in, and the
# website reads that pointer.
#
# Every script takes its paths from here, so the upload, the promotion, the
# plan and the build-number gate cannot disagree about which feed belongs to
# which build. The app's half is macos/Runner/Configs/Sparkle.xcconfig, and
# publish_dist.sh checks a build against it before uploading.
#
# Source this file. It defines functions and one array.

# The architectures released, in the order they are reported. The scripts
# that source this file read it.
# shellcheck disable=SC2034
MACOS_ARCHS=(arm64 x86_64)

# check_macos_arch <arch>
#
# Fails, naming the architecture, for anything App Studio is not released for.
check_macos_arch() {
  case "$1" in
    arm64 | x86_64) ;;
    *)
      echo "error: '$1' is not a macOS architecture App Studio is released for (arm64 or x86_64)" >&2
      return 1
      ;;
  esac
}

# macos_arch_label <arch>
#
# What a person calls it: "Apple silicon" or "Intel".
macos_arch_label() {
  check_macos_arch "$1" || return 1
  if [[ "$1" == arm64 ]]; then echo "Apple silicon"; else echo "Intel"; fi
}

# macos_object_path <version> <build> <arch>
#
# The immutable release zip.
macos_object_path() {
  check_macos_arch "$3" || return 1
  printf 'releases/macos/%s/b%s/AppStudio-%s-%s.zip\n' "$1" "$2" "$1" "$3"
}

# macos_appcast_path <arch>
#
# The Sparkle feed that builds of <arch> poll.
macos_appcast_path() {
  check_macos_arch "$1" || return 1
  if [[ "$1" == arm64 ]]; then
    echo "appcast/macos/appcast.xml"
  else
    echo "appcast/macos-$1/appcast.xml"
  fi
}

# macos_downloads_path <arch>
#
# The website's latest and preview pointer.
macos_downloads_path() {
  check_macos_arch "$1" || return 1
  if [[ "$1" == arm64 ]]; then
    echo "downloads/macos.json"
  else
    echo "downloads/macos-$1.json"
  fi
}

# macos_feed_plist_key <arch>
#
# The Info.plist key a build of <arch> takes its feed from, as
# SparkleUpdater.swift reads it. Both builds carry SUFeedURL. An Intel build
# reads its own key instead.
macos_feed_plist_key() {
  check_macos_arch "$1" || return 1
  if [[ "$1" == arm64 ]]; then echo "SUFeedURL"; else echo "AppStudioIntelFeedURL"; fi
}
