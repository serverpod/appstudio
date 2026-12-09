import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:appstudio/theme/theme_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('ThemeController follows the system and cycles modes', () async {
    final controller = ThemeController();
    expect(controller.mode.name, 'system');
    await controller.load();
    expect(controller.mode.name, 'system');
    await controller.cycle();
    expect(controller.mode.name, 'light');
    await controller.cycle();
    expect(controller.mode.name, 'dark');
    await controller.cycle();
    expect(controller.mode.name, 'system');
  });

  test('a theme the user picked wins over the default', () async {
    SharedPreferences.setMockInitialValues({'theme_mode': 'dark'});
    final controller = ThemeController();
    await controller.load();
    expect(controller.mode.name, 'dark');
  });
}
