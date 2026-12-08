import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../session/project_settings.dart' show kProjectSettingsDirName;

/// Captures what the preview shows right now as a PNG, or null when there is
/// nothing to capture.
typedef PreviewCapture = Future<Uint8List?> Function();

/// Where the preview pane offers its capture. One preview exists at a time;
/// the pane sets this while it is mounted and clears it when it goes.
///
/// A global, like `appAnalytics`, so the pane needs no new parameter threaded
/// through every layout that builds it (the compact window and the workspace).
final previewCaptureSlot = PreviewCaptureSlot();

class PreviewCaptureSlot {
  PreviewCapture? _capture;

  PreviewCapture? get capture => _capture;

  void attach(PreviewCapture capture) => _capture = capture;

  /// Clears the slot only if [capture] is still the one in it: a pane being
  /// replaced can dispose after its successor attached. `==`, not
  /// `identical`: two tear-offs of one method are equal but not identical.
  void detach(PreviewCapture capture) {
    if (_capture == capture) _capture = null;
  }
}

/// The file an agent reads to find the server, relative to the project root.
const kPreviewInfoFileName = 'preview.json';

/// Where screenshots are saved, relative to the project root's
/// [kProjectSettingsDirName].
const kPreviewScreenshotsDirName = 'screenshots';

/// Lets an AI agent working on the open project take a screenshot of the
/// preview, from outside App Studio and without an MCP server.
///
/// While a project is open, App Studio listens on `127.0.0.1` on a free port
/// and writes the address and a token to `<project>/.appstudio/preview.json`.
/// `POST /screenshot` with the token captures the preview through CEF, saves
/// the PNG under `<project>/.appstudio/screenshots/` and answers with its
/// path. The project's `AGENTS.md` tells the agent how.
///
/// - **Loopback only, and a token.** A web page in the user's browser can send
///   requests to localhost; it cannot read the token, which only the project's
///   files carry. A request with an `Origin` header — which only a browser
///   sends — is refused as well.
/// - **Plain TCP, not a Unix socket.** `curl` reaches it the same way on all
///   three platforms, and the afunix.sys crash on Windows is an AF_UNIX one.
class PreviewScreenshotServer {
  PreviewScreenshotServer({
    PreviewCaptureSlot? slot,
    DateTime Function()? now,
    this.captureTimeout = const Duration(seconds: 10),
  }) : _slot = slot ?? previewCaptureSlot,
       _now = now ?? DateTime.now;

  final PreviewCaptureSlot _slot;
  final DateTime Function() _now;
  final Duration captureTimeout;

  HttpServer? _server;
  String? _projectPath;
  String? _token;

  /// Serialises opens and closes: a project switch closes one and opens the
  /// next, and the session can notify again before either finished.
  Future<void> _pending = Future.value();

  String? get projectPath => _projectPath;
  int? get port => _server?.port;

  static File infoFileIn(String projectPath) =>
      File(p.join(projectPath, kProjectSettingsDirName, kPreviewInfoFileName));

  static Directory screenshotsDirIn(String projectPath) => Directory(
    p.join(projectPath, kProjectSettingsDirName, kPreviewScreenshotsDirName),
  );

  /// Serves [projectPath], or nothing when it is null. Following the same
  /// path again is a no-op.
  Future<void> follow(String? projectPath) {
    return _pending = _pending.then((_) async {
      if (projectPath == _projectPath) return;
      await _close();
      if (projectPath != null) await _open(projectPath);
    });
  }

  /// Stops serving and removes `preview.json`, so a quit leaves no address
  /// behind that nothing answers.
  Future<void> stop() => follow(null);

  Future<void> _open(String projectPath) async {
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final token = _newToken();
      _server = server;
      _projectPath = projectPath;
      _token = token;
      server.listen((request) => unawaited(_handle(request)));
      await _writeInfo(projectPath, server.port, token);
    } catch (e) {
      // A project works without it; only the agent's screenshots are lost.
      debugPrint('preview screenshot server failed to start: $e');
      await _close();
    }
  }

  Future<void> _close() async {
    final server = _server;
    final projectPath = _projectPath;
    final token = _token;
    _server = null;
    _projectPath = null;
    _token = null;
    if (server != null) await server.close(force: true);
    if (projectPath != null && token != null) {
      await _removeInfo(projectPath, token);
    }
  }

  Future<void> _writeInfo(String projectPath, int port, String token) async {
    final file = infoFileIn(projectPath);
    await file.parent.create(recursive: true);
    final info = {
      'version': 1,
      'pid': pid,
      'screenshotUrl': 'http://127.0.0.1:$port/screenshot',
      'token': token,
      'screenshotsDirectory': p.join(
        kProjectSettingsDirName,
        kPreviewScreenshotsDirName,
      ),
    };
    // Through a temp file and a rename, so an agent never reads half of it.
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(info)}\n',
    );
    await temp.rename(file.path);
  }

  /// Deletes `preview.json` only while it is still ours — the token says so.
  /// Another App Studio may have opened the project since.
  Future<void> _removeInfo(String projectPath, String token) async {
    try {
      final file = infoFileIn(projectPath);
      if (!await file.exists()) return;
      final json = jsonDecode(await file.readAsString());
      if (json is Map && json['token'] == token) await file.delete();
    } catch (_) {
      // A leftover file is harmless: its address answers nothing.
    }
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final (status, body) = await _respond(request);
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write('${jsonEncode(body)}\n');
    } catch (e) {
      request.response
        ..statusCode = HttpStatus.internalServerError
        ..headers.contentType = ContentType.json
        ..write('${jsonEncode({'error': '$e'})}\n');
    }
    await request.response.close();
  }

  Future<(int, Map<String, Object?>)> _respond(HttpRequest request) async {
    if (request.headers.value('origin') != null) {
      return (HttpStatus.forbidden, {'error': 'Browsers may not call this.'});
    }
    if (request.uri.path != '/screenshot') {
      return (HttpStatus.notFound, {'error': 'Not found.'});
    }
    if (request.method != 'POST') {
      return (HttpStatus.methodNotAllowed, {'error': 'Use POST.'});
    }
    if (!_authorized(request)) {
      return (
        HttpStatus.unauthorized,
        {'error': 'Missing or wrong token. Read it from preview.json again.'},
      );
    }
    final projectPath = _projectPath;
    final capture = _slot.capture;
    if (projectPath == null || capture == null) {
      return (
        HttpStatus.serviceUnavailable,
        {'error': 'The preview is not open in App Studio.'},
      );
    }
    // Not `onTimeout: () => null`: a capture typed to return a non-null
    // future at runtime rejects a null fallback.
    Uint8List? png;
    try {
      png = await capture().timeout(captureTimeout);
    } on TimeoutException {
      png = null;
    }
    if (png == null || png.isEmpty) {
      return (
        HttpStatus.serviceUnavailable,
        {'error': 'The preview could not be captured. Is the app loaded?'},
      );
    }
    final dir = screenshotsDirIn(projectPath);
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, 'preview-${_stamp(_now())}.png'));
    await file.writeAsBytes(png, flush: true);
    final size = pngSize(png);
    return (
      HttpStatus.ok,
      {
        'path': file.path,
        if (size != null) 'width': size.$1,
        if (size != null) 'height': size.$2,
      },
    );
  }

  bool _authorized(HttpRequest request) {
    final token = _token;
    if (token == null) return false;
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    if (header == 'Bearer $token') return true;
    return request.uri.queryParameters['token'] == token;
  }

  static String _newToken() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 24; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  /// `20261208-143005-123`: sorts by time, and is a valid file name on every
  /// platform (no colons for Windows).
  static String _stamp(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}-'
        '${t.millisecond.toString().padLeft(3, '0')}';
  }
}

/// Width and height from a PNG's IHDR chunk, or null when [png] is not one.
@visibleForTesting
(int, int)? pngSize(Uint8List png) {
  const signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  if (png.length < 24) return null;
  for (var i = 0; i < signature.length; i++) {
    if (png[i] != signature[i]) return null;
  }
  final data = ByteData.sublistView(png);
  return (data.getUint32(16), data.getUint32(20));
}
