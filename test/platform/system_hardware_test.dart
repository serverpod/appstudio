import 'dart:io';

import 'package:appstudio/platform/host_platform.dart';
import 'package:appstudio/platform/system_hardware.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/fake_windows_system.dart';

/// Reading the computer's memory and cores, on each OS, from any OS: no
/// process is started and nothing of the real machine is read.
void main() {
  const gib = 1024 * 1024 * 1024;

  /// A `sysctl` that never runs: the test fails if it is asked.
  Future<ProcessResult> noCommand(String exe, List<String> args) =>
      fail('ran $exe');

  group('Windows', () {
    test('takes what Windows reports as fitted', () async {
      final hardware = await readSystemHardware(
        host: HostPlatform.windows,
        windows: FakeWindowsSystem()..installedMemory = 16 * gib,
        run: noCommand,
        logicalCores: 12,
      );

      expect(hardware.memoryBytes, 16 * gib);
      expect(hardware.logicalCores, 12);
    });

    test('memory Windows cannot report is unknown, not zero', () async {
      final hardware = await readSystemHardware(
        host: HostPlatform.windows,
        windows: FakeWindowsSystem(),
        run: noCommand,
        logicalCores: 8,
      );

      expect(hardware.memoryBytes, isNull);
      expect(hardware.logicalCores, 8);
    });
  });

  group('macOS', () {
    test('asks sysctl for hw.memsize', () async {
      final commands = <String>[];
      final hardware = await readSystemHardware(
        host: HostPlatform.macos,
        run: (exe, args) async {
          commands.add('$exe ${args.join(' ')}');
          return ProcessResult(0, 0, '17179869184\n', '');
        },
        logicalCores: 10,
      );

      expect(commands, ['/usr/sbin/sysctl -n hw.memsize']);
      expect(hardware.memoryBytes, 16 * gib);
    });

    test('a sysctl that fails leaves the memory unknown', () async {
      final hardware = await readSystemHardware(
        host: HostPlatform.macos,
        run: (_, _) async => ProcessResult(0, 1, '', 'unknown oid'),
        logicalCores: 10,
      );

      expect(hardware.memoryBytes, isNull);
    });

    test('a sysctl that cannot be started leaves the memory unknown',
        () async {
      final hardware = await readSystemHardware(
        host: HostPlatform.macos,
        run: (_, _) async => throw const ProcessException('sysctl', []),
        logicalCores: 10,
      );

      expect(hardware.memoryBytes, isNull);
      expect(hardware.logicalCores, 10);
    });

    test('a sysctl that hangs does not hold up launch', () async {
      final hardware = await readSystemHardware(
        host: HostPlatform.macos,
        run: (_, _) => Future.delayed(
          const Duration(seconds: 30),
          () => ProcessResult(0, 0, '17179869184', ''),
        ),
        logicalCores: 10,
        timeout: const Duration(milliseconds: 20),
      );

      expect(hardware.memoryBytes, isNull);
    });
  });

  group('Linux', () {
    late Directory scratch;

    setUp(() async {
      scratch = await Directory.systemTemp.createTemp('system_hardware');
    });

    tearDown(() => scratch.delete(recursive: true));

    test('reads MemTotal from /proc/meminfo', () async {
      final meminfo = File(p.join(scratch.path, 'meminfo'))
        ..writeAsStringSync(
          'MemTotal:       16303428 kB\n'
          'MemFree:         1203948 kB\n'
          'MemAvailable:    9120312 kB\n',
        );

      final hardware = await readSystemHardware(
        host: HostPlatform.linux,
        run: noCommand,
        meminfoPath: meminfo.path,
        logicalCores: 16,
      );

      expect(hardware.memoryBytes, 16303428 * 1024);
      expect(hardware.logicalCores, 16);
    });

    test('a missing /proc/meminfo leaves the memory unknown', () async {
      final hardware = await readSystemHardware(
        host: HostPlatform.linux,
        run: noCommand,
        meminfoPath: p.join(scratch.path, 'nothing'),
        logicalCores: 4,
      );

      expect(hardware.memoryBytes, isNull);
      expect(hardware.logicalCores, 4);
    });

    test('a meminfo without MemTotal is not a reading', () {
      expect(parseMeminfoTotal('MemFree: 1203948 kB\n'), isNull);
      expect(parseMeminfoTotal(''), isNull);
    });
  });

  test('a core count of zero is unknown', () async {
    final hardware = await readSystemHardware(
      host: HostPlatform.windows,
      windows: FakeWindowsSystem()..installedMemory = 0,
      run: noCommand,
      logicalCores: 0,
    );

    expect(hardware.memoryBytes, isNull);
    expect(hardware.logicalCores, isNull);
  });
}
