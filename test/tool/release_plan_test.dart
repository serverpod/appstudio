@TestOn('mac-os || linux')
@Tags(['tool'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// What `tool/release_plan.sh` tells the release workflows to do for Linux,
/// and for the two macOS architectures.
///
/// The bucket is a folder read through curl's `file://` support
/// (`ORIGIN_BASE_URL`), so nothing here reaches the network.
void main() {
  final root = Directory.current.path;
  final plan = p.join(root, 'tool', 'release_plan.sh');
  const object =
      'releases/linux/1.2.3/b20/AppStudio-1.2.3-x86_64.AppImage';

  late Directory tmp;
  late Directory origin;
  late String pubspec;
  late String linuxJson;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('release_plan');
    origin = await Directory(p.join(tmp.path, 'bucket')).create();
    pubspec = p.join(tmp.path, 'pubspec.yaml');
    await File(pubspec).writeAsString('name: appstudio\nversion: 1.2.3+20\n');
    linuxJson = p.join(tmp.path, 'linux_release.json');
    await configureLinux(linuxJson, configured: true);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  /// Writes [path] (relative to the fake bucket).
  Future<void> put(String path, String contents) async {
    final file = File(p.join(origin.path, path));
    await file.parent.create(recursive: true);
    await file.writeAsString(contents);
  }

  /// A Linux appcast as tool/linux/appcast.sh writes it.
  String linuxFeed(List<int> builds) {
    final items = builds
        .map(
          (b) => '<item><enclosure url="https://example.com/$b" '
              'sparkle:version="$b" sparkle:shortVersionString="1.0.0" '
              'sparkle:os="linux-x86_64" sparkle:edSignature="x" '
              'length="1" type="application/octet-stream" /></item>',
        )
        .join('\n');
    return '<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">'
        '<channel>$items</channel></rss>';
  }

  /// A macOS appcast as `generate_appcast` writes it.
  String macosFeed(List<int> builds) {
    final items = builds
        .map(
          (b) => '<item><sparkle:version>$b</sparkle:version>'
              '<enclosure url="https://example.com/$b.zip" '
              'sparkle:edSignature="x" length="1" /></item>',
        )
        .join('\n');
    return '<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">'
        '<channel>$items</channel></rss>';
  }

  /// Runs the plan and returns its outputs.
  Future<Map<String, String>> run(String mode) async {
    final result = await Process.run(
      '/bin/bash',
      [plan, mode],
      environment: {
        'PUBSPEC': pubspec,
        'LINUX_RELEASE_JSON': linuxJson,
        'ORIGIN_BASE_URL': 'file://${origin.path}/',
      },
    );
    expect(result.exitCode, 0, reason: result.stderr as String);
    return {
      for (final line in (result.stdout as String).split('\n'))
        if (line.contains('='))
          line.substring(0, line.indexOf('=')):
              line.substring(line.indexOf('=') + 1),
    };
  }

  group('upload', () {
    test('skips Linux while linux/release.json has no feed or key', () async {
      await configureLinux(linuxJson, configured: false);
      final out = await run('upload');
      expect(out['linux'], 'skip');
      expect(out['linux_reason'], contains('linux/release.json'));
      expect(out['linux_build'], '20', reason: "pubspec's counter");
    });

    test('uploads a new build, to the public URL of its object', () async {
      final out = await run('upload');
      expect(out['linux'], 'upload');
      expect(out['linux_version'], '1.2.3');
      expect(out['linux_build'], '20');
      expect(out['linux_url'], 'https://asdl.serverpod.dev/$object');
    });

    test('skips a build whose sidecar is already uploaded', () async {
      await put('$object.sha256', 'abc  AppStudio-1.2.3-x86_64.AppImage\n');
      expect((await run('upload'))['linux'], 'skip');
    });

    test('stops on a number the Linux appcast has passed', () async {
      await put('appcast/linux/appcast.xml', linuxFeed([20]));
      final out = await run('upload');
      expect(out['linux'], 'error');
      expect(out['linux_reason'], contains('bump the build number'));
    });

    test('stops on a number downloads/linux.json already names', () async {
      // Uploaded but not yet promoted: only the pointer knows it.
      await put('downloads/linux.json',
          '{"latest": {"build": 18}, "preview": {"build": 20}}');
      expect((await run('upload'))['linux'], 'error');
    });

    test("reads the Linux feeds, not the macOS ones", () async {
      await put('appcast/macos/appcast.xml',
          '<rss><channel><item><sparkle:version>30</sparkle:version>'
          '</item></channel></rss>');
      expect((await run('upload'))['linux'], 'upload');
    });
  });

  group('promote', () {
    test('promotes an uploaded build newer than the appcast', () async {
      await put('$object.sha256', 'abc  AppStudio-1.2.3-x86_64.AppImage\n');
      await put('appcast/linux/appcast.xml', linuxFeed([19]));
      final out = await run('promote');
      expect(out['linux'], 'promote');
      expect(out['linux_reason'], contains('replaces build 19'));
    });

    test('skips a build already in the appcast', () async {
      await put('$object.sha256', 'abc  AppStudio-1.2.3-x86_64.AppImage\n');
      await put('appcast/linux/appcast.xml', linuxFeed([20, 19]));
      expect((await run('promote'))['linux'], 'skip');
    });

    test('stops on a build that was never uploaded', () async {
      final out = await run('promote');
      expect(out['linux'], 'error');
      expect(out['linux_reason'], contains('has not been uploaded'));
    });
  });

  // Apple silicon and Intel are separate builds of one version and build
  // number, each with a feed and a downloads pointer of its own. The arm64
  // outputs are `macos*`, the Intel ones `macos_x86_64*`.
  group('macOS architectures', () {
    const arm64 = 'releases/macos/1.2.3/b20/AppStudio-1.2.3-arm64.zip';
    const intel = 'releases/macos/1.2.3/b20/AppStudio-1.2.3-x86_64.zip';

    test('plans both, each to the public URL of its own zip', () async {
      final out = await run('upload');
      expect(out['macos'], 'upload');
      expect(out['macos_url'], 'https://asdl.serverpod.dev/$arm64');
      expect(out['macos_x86_64'], 'upload');
      expect(out['macos_x86_64_url'], 'https://asdl.serverpod.dev/$intel');
      expect(out['macos_x86_64_version'], '1.2.3');
      expect(out['macos_x86_64_build'], '20', reason: "pubspec's counter");
    });

    test('uploads the Intel build beside an arm64 one already there',
        () async {
      // The first run after Intel builds exist: arm64 of this version is up.
      await put('$arm64.sha256', 'abc  AppStudio-1.2.3-arm64.zip\n');
      final out = await run('upload');
      expect(out['macos'], 'skip');
      expect(out['macos_x86_64'], 'upload');
    });

    test('skips an Intel build whose sidecar is already uploaded', () async {
      await put('$intel.sha256', 'abc  AppStudio-1.2.3-x86_64.zip\n');
      final out = await run('upload');
      expect(out['macos_x86_64'], 'skip');
      expect(out['macos'], 'upload');
    });

    test('holds each build number against its own feeds', () async {
      // arm64 has seen build 20, promoted and as a pending upload. Neither
      // says anything about the Intel feed.
      await put('appcast/macos/appcast.xml', macosFeed([20, 19]));
      await put('downloads/macos.json',
          '{"latest": {"build": 20}, "preview": {"build": 20}}');
      var out = await run('upload');
      expect(out['macos'], 'error');
      expect(out['macos_x86_64'], 'upload');

      await put('appcast/macos-x86_64/appcast.xml', macosFeed([20]));
      out = await run('upload');
      expect(out['macos_x86_64'], 'error');
      expect(out['macos_x86_64_reason'], contains('bump the build number'));
    });

    test('stops on a number downloads/macos-x86_64.json already names',
        () async {
      await put('downloads/macos-x86_64.json',
          '{"latest": {"build": 18}, "preview": {"build": 20}}');
      final out = await run('upload');
      expect(out['macos_x86_64'], 'error');
      expect(out['macos'], 'upload');
    });

    test('promotes each from its own appcast', () async {
      await put('$arm64.sha256', 'abc  AppStudio-1.2.3-arm64.zip\n');
      await put('$intel.sha256', 'abc  AppStudio-1.2.3-x86_64.zip\n');
      await put('appcast/macos/appcast.xml', macosFeed([20, 19]));
      await put('appcast/macos-x86_64/appcast.xml', macosFeed([19]));
      final out = await run('promote');
      expect(out['macos'], 'skip');
      expect(out['macos_x86_64'], 'promote');
      expect(out['macos_x86_64_reason'], contains('replaces build 19'));
    });

    test('promotes the first Intel build into a feed that does not exist yet',
        () async {
      await put('$intel.sha256', 'abc  AppStudio-1.2.3-x86_64.zip\n');
      final out = await run('promote');
      expect(out['macos_x86_64'], 'promote');
    });

    test('cannot promote an Intel build that was never uploaded', () async {
      await put('$arm64.sha256', 'abc  AppStudio-1.2.3-arm64.zip\n');
      final out = await run('promote');
      expect(out['macos'], 'promote');
      expect(out['macos_x86_64'], 'error');
      expect(out['macos_x86_64_reason'], contains('has not been uploaded'));
    });
  });
}

Future<void> configureLinux(String path, {required bool configured}) =>
    File(path).writeAsString(configured
        ? '{"appcastUrl": "https://asdl.serverpod.dev/appcast/linux/appcast.xml", '
            '"eddsaPublicKey": "${'A' * 43}="}'
        : '{"appcastUrl": "", "eddsaPublicKey": ""}');
