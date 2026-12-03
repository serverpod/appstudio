import 'package:appstudio/platform/system_hardware.dart';
import 'package:appstudio/platform/system_requirements.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const gib = 1024 * 1024 * 1024;

  SystemHardware hardware({double? gb, int? cores}) => SystemHardware(
    memoryBytes: gb == null ? null : (gb * gib).round(),
    logicalCores: cores,
  );

  group('the requirements', () {
    test('16 GB and 8 logical cores meet them', () {
      expect(findShortfalls(hardware(gb: 16, cores: 8)), isEmpty);
      expect(findShortfalls(hardware(gb: 64, cores: 24)), isEmpty);
    });

    test('a 16 GB computer passes although it never reports all 16', () {
      // Linux: what the kernel can use.
      expect(findShortfalls(hardware(gb: 15.4, cores: 8)), isEmpty);
      // With 2 GB held back for integrated graphics.
      expect(findShortfalls(hardware(gb: 13.6, cores: 8)), isEmpty);
    });

    test('12 GB and less fall short, in the GB the computer was sold with',
        () {
      expect(
        findShortfalls(hardware(gb: 11.6, cores: 8)),
        [const RequirementShortfall.memory(foundGb: 12)],
      );
      expect(
        findShortfalls(hardware(gb: 7.7, cores: 8)),
        [const RequirementShortfall.memory(foundGb: 8)],
      );
    });

    test('fewer than 8 logical cores fall short', () {
      expect(
        findShortfalls(hardware(gb: 16, cores: 4)),
        [const RequirementShortfall.processor(foundCores: 4)],
      );
      expect(findShortfalls(hardware(gb: 16, cores: 7)), hasLength(1));
    });

    test('both are reported, memory first', () {
      expect(findShortfalls(hardware(gb: 8, cores: 4)), [
        const RequirementShortfall.memory(foundGb: 8),
        const RequirementShortfall.processor(foundCores: 4),
      ]);
    });

    test('a reading that failed is not held against the computer', () {
      expect(findShortfalls(const SystemHardware()), isEmpty);
      expect(findShortfalls(hardware(cores: 12)), isEmpty);
      expect(
        findShortfalls(hardware(gb: 8)),
        [const RequirementShortfall.memory(foundGb: 8)],
      );
    });

    test('are worded for the dialog', () {
      const memory = RequirementShortfall.memory(foundGb: 8);
      expect(memory.label, 'Memory');
      expect(memory.foundText, '8 GB');
      expect(memory.neededText, '16 GB needed');

      const processor = RequirementShortfall.processor(foundCores: 4);
      expect(processor.label, 'Processor');
      expect(processor.foundText, '4 cores');
      expect(processor.neededText, '8 cores needed');
      expect(
        const RequirementShortfall.processor(foundCores: 1).foundText,
        '1 core',
      );
    });
  });

  group('the launch gate', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<SystemRequirementsController> launch({double gb = 8, int cores = 4}) =>
        SystemRequirementsController.create(
          hardware: hardware(gb: gb, cores: cores),
        );

    test('is not raised on a computer that meets the requirements', () async {
      final requirements = await launch(gb: 16, cores: 8);

      expect(requirements.blocksLaunch, isFalse);
      expect(requirements.shortfalls, isEmpty);
    });

    test('is raised on one that falls short', () async {
      final requirements = await launch();

      expect(requirements.blocksLaunch, isTrue);
      expect(requirements.shortfalls, hasLength(2));
    });

    test('Try Anyway lifts it, and tells whoever is listening', () async {
      final requirements = await launch();
      var notified = 0;
      requirements.addListener(() => notified++);

      await requirements.tryAnyway();

      expect(requirements.blocksLaunch, isFalse);
      // Still known to fall short: only the question is settled.
      expect(requirements.shortfalls, hasLength(2));
      expect(notified, 1);
    });

    test('Try Anyway is remembered on the next launch', () async {
      await (await launch()).tryAnyway();

      expect((await launch()).blocksLaunch, isFalse);
    });

    test('a computer that reads differently later is asked again', () async {
      await (await launch(gb: 8, cores: 8)).tryAnyway();

      // The same computer, now short on cores too — a virtual machine given
      // fewer, say.
      expect((await launch(gb: 8, cores: 4)).blocksLaunch, isTrue);
      // And one short on something else altogether.
      expect((await launch(gb: 16, cores: 4)).blocksLaunch, isTrue);
    });

    test('Try Anyway on a computer that meets them does nothing', () async {
      final requirements = await launch(gb: 32, cores: 16);
      var notified = 0;
      requirements.addListener(() => notified++);

      await requirements.tryAnyway();

      expect(notified, 0);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), isEmpty);
    });
  });
}
