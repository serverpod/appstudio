@TestOn('mac-os || linux')
@Tags(['tool'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Where `tool/lib/macos_arch.sh` puts each macOS architecture's release, and
/// that the app agrees with it.
///
/// Apple silicon and Intel are separate builds with separate feeds. A build
/// that reads the other architecture's feed is offered updates it cannot run,
/// and the feed URL is compiled in, so that cannot be fixed after it ships.
void main() {
  final root = Directory.current.path;
  final helper = p.join(root, 'tool', 'lib', 'macos_arch.sh');

  /// Runs a snippet with the helper sourced. Returns (exitCode, stdout).
  Future<(int, String)> sh(String script) async {
    final result = await Process.run('/bin/bash', [
      '-c',
      'set -euo pipefail\nsource "$helper"\n$script',
    ]);
    return (result.exitCode, (result.stdout as String).trim());
  }

  test('arm64 keeps the paths installed copies and the website read',
      () async {
    // Every copy installed before there was an Intel build has this feed
    // compiled in. Neither path may ever gain an architecture.
    expect(
        await sh('macos_appcast_path arm64'), (0, 'appcast/macos/appcast.xml'));
    expect(await sh('macos_downloads_path arm64'), (0, 'downloads/macos.json'));
  });

  test('Intel has a feed and a pointer of its own', () async {
    expect(await sh('macos_appcast_path x86_64'),
        (0, 'appcast/macos-x86_64/appcast.xml'));
    expect(await sh('macos_downloads_path x86_64'),
        (0, 'downloads/macos-x86_64.json'));
  });

  test('both zips sit in the one folder of their version and build',
      () async {
    expect(await sh('macos_object_path 1.2.3 7 arm64'),
        (0, 'releases/macos/1.2.3/b7/AppStudio-1.2.3-arm64.zip'));
    expect(await sh('macos_object_path 1.2.3 7 x86_64'),
        (0, 'releases/macos/1.2.3/b7/AppStudio-1.2.3-x86_64.zip'));
  });

  test('refuses an architecture App Studio is not released for', () async {
    for (final call in [
      'macos_appcast_path universal',
      'macos_downloads_path i386',
      'macos_object_path 1.2.3 7 aarch64',
      'macos_feed_plist_key ""',
    ]) {
      final (code, out) = await sh(call);
      expect(code, isNot(0), reason: call);
      expect(out, isEmpty, reason: 'no path to publish to by accident');
    }
  });

  test('lists the two architectures the workflows build', () async {
    expect(await sh(r'echo "${MACOS_ARCHS[*]}"'), (0, 'arm64 x86_64'));
  });

  group('the app reads the feeds the scripts publish', () {
    // Sparkle.xcconfig cannot hold "//" (it starts a comment anywhere on a
    // line), so the URLs are spelled with $(SPARKLE_SLASH).
    Future<String> xcconfigUrl(String setting) async {
      final text = await File(
        p.join(root, 'macos', 'Runner', 'Configs', 'Sparkle.xcconfig'),
      ).readAsString();
      final match = RegExp('^$setting\\s*=\\s*(.+)\$', multiLine: true)
          .firstMatch(text);
      expect(match, isNotNull, reason: '$setting is not set');
      return match!.group(1)!.trim().replaceAll(r'$(SPARKLE_SLASH)', '/');
    }

    Future<String> infoPlist() =>
        File(p.join(root, 'macos', 'Runner', 'Info.plist')).readAsString();

    test('an Apple silicon build polls the arm64 feed', () async {
      final (_, path) = await sh('macos_appcast_path arm64');
      expect(await xcconfigUrl('SPARKLE_FEED_URL'),
          'https://asdl.serverpod.dev/$path');
      final (_, key) = await sh('macos_feed_plist_key arm64');
      expect(key, 'SUFeedURL', reason: "Sparkle's own key");
      expect(
        await infoPlist(),
        contains('<key>$key</key>\n\t<string>\$(SPARKLE_FEED_URL)</string>'),
      );
    });

    test('an Intel build polls the Intel feed', () async {
      final (_, path) = await sh('macos_appcast_path x86_64');
      expect(await xcconfigUrl('SPARKLE_FEED_URL_X86_64'),
          'https://asdl.serverpod.dev/$path');
      final (_, key) = await sh('macos_feed_plist_key x86_64');
      expect(
        await infoPlist(),
        contains(
            '<key>$key</key>\n\t<string>\$(SPARKLE_FEED_URL_X86_64)</string>'),
      );
    });

    test('the updater picks the Intel key when compiled for Intel', () async {
      final swift = await File(
        p.join(root, 'macos', 'Runner', 'SparkleUpdater.swift'),
      ).readAsString();
      final (_, intelKey) = await sh('macos_feed_plist_key x86_64');
      final (_, armKey) = await sh('macos_feed_plist_key arm64');
      expect(
        swift,
        contains('#if arch(x86_64)\n'
            '    private static let feedKey = "$intelKey"\n'
            '  #else\n'
            '    private static let feedKey = "$armKey"\n'
            '  #endif'),
      );
    });
  });
}
