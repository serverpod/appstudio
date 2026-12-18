# App Studio — every command for running the app and releasing it. The
# Makefile is the whole interface: no release step should require running a
# tool/ script by hand.
#
# Run locally:
#   make start             Run the app (flutter run -d macos)
#   make deps              flutter pub get + CEF/pods
#   make widgetbook        Every screen and dialog, in every state (Widgetbook)
#   make start_driver      The app, drivable by an agent through the Dart MCP server
#   make widgetbook_driver Widgetbook, drivable the same way
#   make clean             Drop build output and dist artifacts
#   make clean_all         Also drop CEF and Pods
#
# Release the app (two steps, so a build can be tested before it goes live):
#   make release V=1.2.3   Set the version, build, notarize, upload — the build
#                          is downloadable and testable, existing installs
#                          are NOT updated yet
#   make promote           Put the uploaded build in the appcast: auto-update
#                          goes live for every existing install
#
#   make set_version V=…   Set the version and bump both build counters
#   make build             Signed + notarized zip in dist/, nothing uploaded
#   make publish           Upload the built zip + refresh downloads/macos.json
#   make build_debug       Unsigned zip, local only
#
# A Mac builds for its own architecture, so these release the Apple silicon
# build from an Apple silicon Mac and the Intel build from an Intel one, each
# into its own appcast and downloads pointer (tool/lib/macos_arch.sh). CI
# releases both. `make promote ARCH=x86_64` (or ARCH=arm64) promotes the other
# architecture's uploaded build, and `make publish` takes ARCH the same way.
#
# Linux:
#   make appimage          Release build packed as an AppImage in dist/linux
#
.DEFAULT_GOAL := help

# Recipes use [[ ]] and read -p.
SHELL := /bin/bash

ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
CEF_STAMP := $(ROOT)/packages/webview_cef/macos/third/cef/version.txt
# ARCH=arm64 or ARCH=x86_64 on `make publish` and `make promote` picks the
# other macOS architecture. Unset, the scripts take this Mac's.
ARCH_FLAG := $(if $(ARCH),--arch=$(ARCH))

.PHONY: help start deps ensure_deps widgetbook start_driver widgetbook_driver \
        clean clean_all \
        set_version release build build_debug publish promote appimage

help:
	@echo "Run locally:"
	@echo "  make start             Run the app (flutter run -d macos)"
	@echo "  make deps              flutter pub get + CEF/pods"
	@echo "  make widgetbook        Every screen and dialog, in every state"
	@echo "  make start_driver      The app, drivable through the Dart MCP server"
	@echo "  make widgetbook_driver Widgetbook, drivable through the Dart MCP server"
	@echo "  make clean             Remove build/ and dist/ (keeps CEF)"
	@echo "  make clean_all         Also remove CEF and Pods"
	@echo ""
	@echo "Release the app:"
	@echo "  make release V=1.2.3   Set the version (or V=patch|minor|major|build),"
	@echo "                         build, notarize, upload. Testable by direct"
	@echo "                         download; existing installs are NOT updated yet."
	@echo "  make promote           Put the uploaded build in the appcast —"
	@echo "                         auto-update goes live for every install"
	@echo "                         for this Mac's architecture. ARCH=arm64 or"
	@echo "                         ARCH=x86_64 promotes the other one."
	@echo ""
	@echo "  make set_version V=…   Set the version and bump both build counters"
	@echo "  make build             Signed + notarized zip in dist/, no upload"
	@echo "  make publish           Upload the built zip + refresh the download links"
	@echo "  make build_debug       Unsigned zip, local only"
	@echo ""
	@echo "Linux:"
	@echo "  make appimage          Release build packed as an AppImage in dist/linux"
	@echo ""
	@echo "The app installs Flutter and the Serverpod CLI from their official"
	@echo "sources on first run, so no toolchain is needed to build or ship it."

# ---------------------------------------------------------------------------
# Run locally
# ---------------------------------------------------------------------------

# CEF is the one thing that must exist before the app can build at all.
ensure_deps:
	@if test -f "$(CEF_STAMP)"; then \
		echo "==> CEF ready"; \
	else \
		echo "==> CEF missing — running deps"; \
		$(MAKE) deps; \
	fi

deps:
	@echo "==> flutter pub get"
	cd "$(ROOT)" && flutter pub get
	@echo "==> macOS pods / CEF"
	cd "$(ROOT)/macos" && pod install

# Refuses to start while another `flutter run` of this repo is running. Every
# run builds into the same build/macos bundle, so a second one rebuilds and
# replaces the app the first is using. Other projects' runs are left alone:
# only a run whose working directory is this repo counts.
define refuse_second_run
	@for pid in $$(pgrep -f "flutter_tools.snapshot run" || true); do \
		cwd=$$(lsof -a -p $$pid -d cwd -Fn 2>/dev/null | sed -n 's/^n//p'); \
		if [ "$$cwd" = "$(ROOT)" ]; then \
			echo "error: flutter run is already active for this project (pid $$pid)."; \
			echo "       Stop it first — a second run would replace the app it is using."; \
			exit 1; \
		fi; \
	done
endef

start: ensure_deps
	$(refuse_second_run)
	@echo "==> flutter run -d macos"
	cd "$(ROOT)" && flutter run -d macos

# Widgetbook: every screen and dialog in every state, in both themes, for
# reviewing copy and layout. A second entry point into this package rather
# than an app of its own, so it runs in App Studio's own macOS runner — same
# fonts, assets and plugins — and needs CEF for the same reason `start` does.
widgetbook: ensure_deps
	$(refuse_second_run)
	@echo "==> flutter run -d macos -t widgetbook/main.dart"
	cd "$(ROOT)" && flutter run -d macos -t widgetbook/main.dart

# The same two, with Flutter Driver's extension switched on, so an agent can
# tap, type and take screenshots through the Dart MCP server. The entry points
# live in test_driver/, outside lib/, so flutter_driver never ships.
start_driver: ensure_deps
	$(refuse_second_run)
	@echo "==> flutter run -d macos -t test_driver/app.dart"
	cd "$(ROOT)" && flutter run -d macos -t test_driver/app.dart

widgetbook_driver: ensure_deps
	$(refuse_second_run)
	@echo "==> flutter run -d macos -t test_driver/widgetbook.dart"
	cd "$(ROOT)" && flutter run -d macos -t test_driver/widgetbook.dart

# Xcode leaves unknown files under Contents/Resources between builds, so a tree
# from before the toolchain moved out keeps a ~1.8 GB embed alive. distribute
# drops it defensively, but a clean build tree is the honest fix.
clean:
	@echo "==> flutter clean"
	cd "$(ROOT)" && flutter clean
	@echo "==> removing dist/"
	rm -rf "$(ROOT)/dist"
	@echo ""
	@echo "Kept (expensive to re-fetch, use clean_all to drop them too):"
	@echo "  packages/webview_cef/macos/third/cef   CEF binaries"
	@echo "  macos/Pods                             CocoaPods"
	@echo ""
	@echo "flutter clean also removed .dart_tool, so dart analyze will report"
	@echo "thousands of unresolved imports until you run: flutter pub get"

# Back to a fresh checkout. Re-fetches CEF (~380 MB) on the next build. Also
# drops toolchain/, what the retired tool-publishing pipeline left behind.
clean_all: clean
	@echo "==> removing CEF, Pods and any old toolchain/ build trees"
	rm -rf "$(ROOT)/packages/webview_cef/macos/third/cef"
	rm -rf "$(ROOT)/macos/Pods"
	rm -rf "$(ROOT)/toolchain"

# ---------------------------------------------------------------------------
# Release the app
#
# Two deliberate halves. `make release` ends with the build uploaded and
# testable by direct download, but invisible to auto-update; `make promote`
# is the separate, confirmed step that puts it in the appcast. That split is
# what lets a build be tried on another Mac before every install is offered it.
# ---------------------------------------------------------------------------

# Set the version. The build counter is bumped automatically and never reset —
# Sparkle compares CFBundleVersion, so a repeat or a rollback would make every
# installed copy stop seeing updates. It clears promoted releases AND uploads
# still waiting for promotion. Windows has a counter of its own
# (windows/release.json), bumped by the same rule in the same command.
#
#   make set_version V=1.2.3     make set_version V=patch
set_version:
	@test -n "$(V)" || { \
		echo "usage: make set_version V=1.2.3   (or V=patch|minor|major|build)"; \
		exit 1; \
	}
	cd "$(ROOT)" && ./tool/set_version.sh "$(V)"
	cd "$(ROOT)" && ./tool/windows/bump_build.sh

# Build, sign and notarize the zip into dist/macos. Nothing is uploaded.
build: ensure_deps
	@echo "==> distribute (signed + notarized)"
	cd "$(ROOT)" && NOTARIZE=1 ./tool/distribute_macos.sh

# Unsigned zip for local smoke tests on other Macs (xattr -cr may still be
# needed there). Never uploaded.
build_debug: ensure_deps
	@echo "==> distribute (unsigned, no notarization)"
	cd "$(ROOT)" && SIGN_IDENTITY="" NOTARIZE=0 ./tool/distribute_macos.sh

# Upload the built zip to the immutable releases/ path and point the
# downloads/macos.json "preview" entry at it. Does NOT touch the appcast.
# Safe to re-run: an upload of identical bytes is recognised and skipped.
# ARCH names the other architecture's zip, if dist/macos holds one.
publish:
	cd "$(ROOT)" && ./tool/publish_dist.sh $(ARCH_FLAG)

# The whole first half in one action: set the version, build, upload.
release: set_version
	@$(MAKE) build
	@$(MAKE) publish

# The second half: add the uploaded build to the Sparkle appcast, after which
# every installed copy is offered it. Asks first — this is the step that
# reaches users, and it cannot be taken back (build numbers never repeat).
#
# It promotes this Mac's architecture. ARCH=arm64 or ARCH=x86_64 promotes the
# other one, which needs no Mac of that kind.
promote:
	@grep '^version:' "$(ROOT)/pubspec.yaml" \
		| sed 's/^version: */  about to promote: /; s/$$/ ($(or $(ARCH),$(shell uname -m)))/'
	@read -r -p "Make this build the live auto-update for every install? [y/N] " a; \
		[[ $$a == [yY]* ]] || { echo "aborted"; exit 1; }
	cd "$(ROOT)" && ./tool/publish_appcast.sh $(ARCH_FLAG)

# ---------------------------------------------------------------------------
# Linux
#
# Builds on the machine it runs on and uploads nothing. Releases are built and
# uploaded by .github/workflows/release.yml (tool/linux/publish_release.sh)
# and promoted by promote.yml (tool/linux/promote_release.sh); see
# specs/release_ci.md. CEF downloads during the first CMake configure, so
# there is no deps step. FLUTTER, SKIP_BUILD, APPIMAGETOOL,
# APPIMAGE_UPDATE_INFO and APPIMAGE_FILE_URL are read from the environment;
# see the script.
# ---------------------------------------------------------------------------

appimage:
	cd "$(ROOT)" && ./tool/linux/build_appimage.sh
