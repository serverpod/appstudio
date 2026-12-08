// Not tagged `process`: the server is plain TCP on 127.0.0.1. That tag keeps
// AF_UNIX sockets off Windows (afunix.sys), and none is opened here.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:appstudio/preview/preview_screenshot_server.dart';

/// The smallest valid PNG header: signature, then an IHDR of 3×2.
Uint8List _png({int width = 3, int height = 2}) {
  final bytes = BytesBuilder()
    ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    ..add([0, 0, 0, 13])
    ..add(ascii.encode('IHDR'));
  final size = ByteData(8)
    ..setUint32(0, width)
    ..setUint32(4, height);
  bytes
    ..add(size.buffer.asUint8List())
    ..add([8, 6, 0, 0, 0]);
  return bytes.toBytes();
}

void main() {
  late Directory project;
  late PreviewCaptureSlot slot;
  late PreviewScreenshotServer server;
  final client = HttpClient();

  setUp(() {
    project = Directory.systemTemp.createTempSync('appstudio_screenshot_test');
    slot = PreviewCaptureSlot();
    server = PreviewScreenshotServer(
      slot: slot,
      now: () => DateTime(2026, 12, 8, 14, 30, 5, 123),
    );
  });

  tearDown(() async {
    await server.stop();
    if (project.existsSync()) project.deleteSync(recursive: true);
  });

  tearDownAll(() => client.close(force: true));

  Map<String, dynamic> info() =>
      jsonDecode(
            PreviewScreenshotServer.infoFileIn(project.path).readAsStringSync(),
          )
          as Map<String, dynamic>;

  Future<(int, Map<String, dynamic>)> send({
    String method = 'POST',
    String path = '/screenshot',
    String? token,
    bool bearer = true,
    String? origin,
  }) async {
    final i = info();
    final base = Uri.parse(i['screenshotUrl'] as String);
    var uri = base.replace(path: path);
    if (token != null && !bearer) {
      uri = uri.replace(queryParameters: {'token': token});
    }
    final request = await client.openUrl(method, uri);
    if (token != null && bearer) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    if (origin != null) request.headers.set('origin', origin);
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    return (response.statusCode, jsonDecode(body) as Map<String, dynamic>);
  }

  test('writes preview.json while a project is open', () async {
    await server.follow(project.path);

    final i = info();
    expect(i['version'], 1);
    expect(i['pid'], pid);
    expect(i['screenshotUrl'], 'http://127.0.0.1:${server.port}/screenshot');
    expect(i['token'], hasLength(48));
    expect(i['screenshotsDirectory'], p.join('.appstudio', 'screenshots'));
  });

  test('saves the capture and answers with its path and size', () async {
    slot.attach(() async => _png(width: 390, height: 844));
    await server.follow(project.path);

    final (status, body) = await send(token: info()['token'] as String);

    expect(status, HttpStatus.ok, reason: '$body');
    final expected = p.join(
      project.path,
      '.appstudio',
      'screenshots',
      'preview-20261208-143005-123.png',
    );
    expect(body, {'path': expected, 'width': 390, 'height': 844});
    expect(File(expected).readAsBytesSync(), _png(width: 390, height: 844));
  });

  test('takes the token as a query parameter too', () async {
    slot.attach(() async => _png());
    await server.follow(project.path);

    final (status, _) = await send(
      token: info()['token'] as String,
      bearer: false,
    );

    expect(status, HttpStatus.ok);
  });

  test('refuses a missing or wrong token', () async {
    slot.attach(() async => _png());
    await server.follow(project.path);

    expect((await send()).$1, HttpStatus.unauthorized);
    expect((await send(token: 'nope')).$1, HttpStatus.unauthorized);
    expect(
      PreviewScreenshotServer.screenshotsDirIn(project.path).existsSync(),
      isFalse,
    );
  });

  test('refuses a browser, even with the token', () async {
    slot.attach(() async => _png());
    await server.follow(project.path);

    final (status, _) = await send(
      token: info()['token'] as String,
      origin: 'https://example.com',
    );

    expect(status, HttpStatus.forbidden);
  });

  test('says so when there is no preview to capture', () async {
    await server.follow(project.path);
    final token = info()['token'] as String;

    final (noPane, body) = await send(token: token);
    expect(noPane, HttpStatus.serviceUnavailable);
    expect(body['error'], contains('not open'));

    slot.attach(() async => null);
    final (notLoaded, _) = await send(token: token);
    expect(notLoaded, HttpStatus.serviceUnavailable);
  });

  test('answers only POST /screenshot', () async {
    await server.follow(project.path);
    final token = info()['token'] as String;

    expect((await send(method: 'GET', token: token)).$1, 405);
    expect((await send(path: '/other', token: token)).$1, 404);
  });

  test(
    'closing the project removes preview.json and stops listening',
    () async {
      await server.follow(project.path);
      final port = server.port!;

      await server.follow(null);

      expect(
        PreviewScreenshotServer.infoFileIn(project.path).existsSync(),
        isFalse,
      );
      await expectLater(
        Socket.connect(InternetAddress.loopbackIPv4, port),
        throwsA(isA<SocketException>()),
      );
    },
  );

  test('a switch serves the next project with a fresh token', () async {
    final other = Directory.systemTemp.createTempSync('appstudio_screenshot');
    addTearDown(() => other.deleteSync(recursive: true));
    await server.follow(project.path);
    final first = info()['token'];

    await server.follow(other.path);

    expect(
      PreviewScreenshotServer.infoFileIn(project.path).existsSync(),
      isFalse,
    );
    final next = jsonDecode(
      PreviewScreenshotServer.infoFileIn(other.path).readAsStringSync(),
    );
    expect(next['token'], isNot(first));
  });

  test('leaves a preview.json another App Studio wrote since', () async {
    await server.follow(project.path);
    final file = PreviewScreenshotServer.infoFileIn(project.path);
    file.writeAsStringSync('{"token": "someone else"}');

    await server.stop();

    expect(file.readAsStringSync(), '{"token": "someone else"}');
  });

  test('detach leaves a newer capture in place', () {
    Future<Uint8List?> first() async => null;
    Future<Uint8List?> second() async => null;
    slot
      ..attach(first)
      ..attach(second)
      ..detach(first);
    expect(slot.capture, same(second));
  });

  test('pngSize reads the IHDR and rejects anything else', () {
    expect(pngSize(_png(width: 780, height: 1688)), (780, 1688));
    expect(pngSize(Uint8List.fromList(List.filled(30, 0))), isNull);
  });
}
