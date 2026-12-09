import 'package:appstudio/preview/preview_device.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_cef/webview_cef.dart';

/// The preview's browser has to be created at the size and scale it is shown
/// at. Left at CEF's 1x1 default until the surface was mounted, the app
/// started in a single pixel — and when that first size then arrived with the
/// page already rendering, as it did on every project switch, it never took
/// effect: the preview stayed blank until a hot restart reloaded the page.
void main() {
  group('previewInitialSurfaceSize', () {
    test('a device preview is created at its viewport', () {
      expect(
        previewInitialSurfaceSize(PreviewView.phonePortrait),
        const Size(390, 844),
      );
      expect(
        previewInitialSurfaceSize(
          const PreviewView(PreviewDevice.phone, PreviewOrientation.landscape),
        ),
        const Size(844, 390),
      );
      expect(
        previewInitialSurfaceSize(
          const PreviewView(PreviewDevice.tablet, PreviewOrientation.portrait),
        ),
        const Size(820, 1180),
      );
    });

    test('the pane\'s size is not a phone\'s', () {
      expect(
        previewInitialSurfaceSize(
          PreviewView.phonePortrait,
          available: const Size(1200, 700),
        ),
        const Size(390, 844),
      );
    });

    test('a desktop preview takes the room the pane has', () {
      expect(
        previewInitialSurfaceSize(
          PreviewView.desktop,
          available: const Size(1200, 700),
        ),
        const Size(1200, 700),
      );
    });

    test('a desktop preview is never created degenerate', () {
      // Not laid out yet, or a pane squeezed shorter than its own header.
      for (final available in [null, Size.zero, const Size(1200, -40)]) {
        expect(
          previewInitialSurfaceSize(
            PreviewView.desktop,
            available: available,
          ),
          previewDesktopFallbackViewport,
          reason: '$available',
        );
      }
    });
  });

  group('WebViewController.initialize', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('webview_cef');
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        // Browser id, texture id.
        return call.method == 'create' ? [calls.length, 7] : null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    Object? createArguments() =>
        calls.singleWhere((call) => call.method == 'create').arguments;

    testWidgets('creates the browser at the size and scale it is given', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await WebviewManager().initialize();
        final controller = WebviewManager().createWebView(
          injectUserScripts: InjectUserScripts(),
        );
        await controller.initialize(
          'http://localhost:1234',
          initialSize: const Size(390, 844),
          devicePixelRatio: 2,
        );
      });

      expect(createArguments(), ['http://localhost:1234', 2.0, 390.0, 844.0]);
    });

    testWidgets('still creates one from a URL alone', (tester) async {
      await tester.runAsync(() async {
        await WebviewManager().initialize();
        final controller = WebviewManager().createWebView(
          injectUserScripts: InjectUserScripts(),
        );
        await controller.initialize('http://localhost:1234');
      });

      expect(createArguments(), 'http://localhost:1234');
    });
  });
}
