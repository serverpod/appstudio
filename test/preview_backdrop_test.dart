import 'package:appstudio/preview/preview_mode_controller.dart';
import 'package:appstudio/preview/preview_theme.dart';
import 'package:appstudio/process/serverpod_process.dart';
import 'package:appstudio/session/project_session.dart';
import 'package:appstudio/ui/preview_pane.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/toolchain_support.dart';
import 'support/una_test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('backdrop follows the previewed app brightness', () {
    expect(previewBackdropColor(Brightness.light), const Color(0xFFFFFFFF));
    expect(previewBackdropColor(Brightness.dark), const Color(0xFF000000));
  });

  Color backdropOf(WidgetTester tester) {
    final box = tester.widget<ColoredBox>(
      find.byKey(const ValueKey('preview-backdrop')),
    );
    return box.color;
  }

  /// The shell theme is deliberately the opposite of the preview default, so a
  /// backdrop wired to the wrong one would show up here.
  Future<PreviewModeController> pumpPane(WidgetTester tester) async {
    late final ServerpodProcessController process;
    await tester.runAsync(() async {
      process = ServerpodProcessController(
        toolchains: await emptyToolchainController(),
        session: ProjectSession(),
      );
    });
    addTearDown(process.dispose);

    final mode = PreviewModeController();
    addTearDown(mode.dispose);
    await tester.pumpWidget(
      testApp(
        PreviewPane(process: process, mode: mode),
        brightness: Brightness.dark,
      ),
    );
    await tester.pump();
    return mode;
  }

  /// Unmounting and pumping once flushes any timer the pane left queued, so
  /// the test can finish clean.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  }

  testWidgets('starts white for a light preview', (tester) async {
    await pumpPane(tester);

    expect(backdropOf(tester), const Color(0xFFFFFFFF));
    await unmount(tester);
  });

  testWidgets('stays two pixels clear of the phone screen\'s edge',
      (tester) async {
    tester.view.devicePixelRatio = 1.25;
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpPane(tester);

    final inset = tester.widget<Padding>(
      find.byKey(const ValueKey('preview-backdrop-inset')),
    );
    expect(inset.padding, const EdgeInsets.all(2 / 1.25));
    await unmount(tester);
  });

  testWidgets('turns black when the preview is switched to dark',
      (tester) async {
    final mode = await pumpPane(tester);

    // The panel's Light/Dark control sets this.
    mode.setPreviewBrightness(Brightness.dark);
    await tester.pump();
    expect(backdropOf(tester), const Color(0xFF000000));

    mode.setPreviewBrightness(Brightness.light);
    await tester.pump();
    expect(backdropOf(tester), const Color(0xFFFFFFFF));
    await unmount(tester);
  });
}
