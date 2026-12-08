import 'package:appstudio/session/external_editors_view.dart';
import 'package:appstudio/ui/open_in_editor_buttons.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:una/una.dart';

import '../support/una_test_app.dart';

class _FakeEditors extends ChangeNotifier implements ExternalEditorsView {
  _FakeEditors([this._editors = const [], this._canOpen = true]);

  List<ExternalEditor> _editors;
  bool _canOpen;

  final opened = <String>[];

  @override
  List<ExternalEditor> get editors => _editors;

  @override
  bool get canOpen => _canOpen;

  set canOpen(bool value) {
    _canOpen = value;
    notifyListeners();
  }

  set editors(List<ExternalEditor> value) {
    _editors = value;
    notifyListeners();
  }

  @override
  Future<void> open(ExternalEditor editor) async => opened.add(editor.id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpButtons(WidgetTester tester, _FakeEditors editors) async {
    await tester.pumpWidget(
      testApp(
        Center(
          child: SizedBox(
            width: 380,
            child: OpenInEditorButtons(editors: editors),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  UnaButton featured(WidgetTester tester) =>
      tester.widget<UnaButton>(find.byType(UnaButton));

  testWidgets('features the first editor and lists the rest in a menu', (
    tester,
  ) async {
    final editors = _FakeEditors(const [
      ExternalEditor(id: 'cursor', label: 'Cursor'),
      ExternalEditor(id: 'vscode', label: 'VS Code'),
    ]);
    await pumpButtons(tester, editors);

    expect(find.text('Open in Cursor'), findsOneWidget);
    expect(find.text('Open in VS Code'), findsNothing);

    await tester.tap(find.byType(UnaIconButton));
    // Frame by frame: the menu animates in, and a menu item takes no tap
    // until it has.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('Open in VS Code'));
    await tester.pump(const Duration(milliseconds: 500));

    expect(editors.opened, ['vscode']);
  });

  testWidgets('one editor is one button, with no menu', (tester) async {
    await pumpButtons(
      tester,
      _FakeEditors(const [ExternalEditor(id: 'cursor', label: 'Cursor')]),
    );

    expect(find.byType(UnaButton), findsOneWidget);
    expect(find.byType(UnaIconButton), findsNothing);
  });

  testWidgets('draws nothing when no editor is available', (tester) async {
    await pumpButtons(tester, _FakeEditors());

    expect(find.byType(UnaButton), findsNothing);
    expect(find.textContaining('Open in'), findsNothing);
  });

  testWidgets('stays visible but disabled until the project runs', (
    tester,
  ) async {
    final editors = _FakeEditors(const [
      ExternalEditor(id: 'cursor', label: 'Cursor'),
    ], false);
    await pumpButtons(tester, editors);

    // Visible, so the user learns the control exists during the long first
    // compile — but inert, and dimmed rather than silently doing nothing.
    expect(find.text('Open in Cursor'), findsOneWidget);
    expect(featured(tester).onPressed, isNull);

    await tester.tap(find.text('Open in Cursor'), warnIfMissed: false);
    await tester.pump();
    expect(editors.opened, isEmpty);

    editors.canOpen = true;
    await tester.pump();
    expect(featured(tester).onPressed, isNotNull);
  });

  testWidgets('a tap opens that editor', (tester) async {
    final editors = _FakeEditors(const [
      ExternalEditor(id: 'cursor', label: 'Cursor'),
      ExternalEditor(id: 'vscode', label: 'VS Code'),
    ]);
    await pumpButtons(tester, editors);

    await tester.tap(find.text('Open in Cursor'));
    await tester.pump();

    expect(editors.opened, ['cursor']);
  });

  testWidgets('follows the controller when the project changes', (
    tester,
  ) async {
    final editors = _FakeEditors(const [
      ExternalEditor(id: 'cursor', label: 'Cursor'),
    ]);
    await pumpButtons(tester, editors);
    expect(find.text('Open in Cursor'), findsOneWidget);

    editors.editors = const [];
    await tester.pump();

    expect(find.textContaining('Open in'), findsNothing);
  });
}
