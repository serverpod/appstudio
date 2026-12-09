import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:appstudio/preview/preview_loading_backdrop.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The loading backdrop loops without a seam: the end of a cycle is the frame
/// it starts on, so no wash jumps back when the next one begins.
void main() {
  Future<Uint8List> frameAt(WidgetTester tester, Duration elapsed) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: const SizedBox(
          width: 120,
          height: 200,
          child: PreviewLoadingBackdrop(),
        ),
      ),
    );
    await tester.pump(elapsed);
    late Uint8List bytes;
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      bytes = data!.buffer.asUint8List();
      image.dispose();
    });
    await tester.pumpWidget(const SizedBox.shrink());
    return bytes;
  }

  testWidgets('a full cycle ends on the frame it began with', (tester) async {
    final start = await frameAt(tester, Duration.zero);
    // The last frame before the controller wraps, not the wrap itself.
    final end = await frameAt(
      tester,
      PreviewLoadingBackdrop.period - const Duration(milliseconds: 16),
    );
    final middle = await frameAt(tester, PreviewLoadingBackdrop.period ~/ 2);

    var largest = 0;
    for (var i = 0; i < start.length; i++) {
      final d = (start[i] - end[i]).abs();
      if (d > largest) largest = d;
    }
    // One frame's worth of drift, nothing like a jump.
    expect(largest, lessThanOrEqualTo(4));
    // And it does move in between.
    expect(middle, isNot(equals(start)));
  });
}
