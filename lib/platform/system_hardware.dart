import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'host.dart';
import 'windows/win32_system.dart';
import 'windows/windows_system.dart';

/// What the computer has to run App Studio with, as far as it could be read.
/// A null is a reading that failed, never a zero.
@immutable
class SystemHardware {
  const SystemHardware({this.memoryBytes, this.logicalCores});

  /// The RAM fitted, or on Linux the RAM the kernel can use — a little less.
  final int? memoryBytes;

  /// Processor cores as the OS counts them: a core with two threads is two.
  final int? logicalCores;
}

/// Runs a short system command. Replaceable so tests start no process.
typedef SystemCommand =
    Future<ProcessResult> Function(String executable, List<String> arguments);

/// Reads the computer's memory and processor count.
///
/// Each OS has its own source for the memory, and none needs a tool that
/// might be missing: Windows is asked directly ([WindowsSystem]), macOS
/// through `sysctl`, which ships with it, and Linux from `/proc/meminfo`.
///
/// Never throws and never takes long: launch waits on it. A reading that
/// fails or stalls comes back null, and a null is not held against the
/// computer.
Future<SystemHardware> readSystemHardware({
  HostPlatform? host,
  WindowsSystem? windows,
  SystemCommand? run,
  String meminfoPath = '/proc/meminfo',
  int? logicalCores,
  Duration timeout = const Duration(seconds: 2),
}) async {
  final platform = host ?? currentHost;
  int? memory;
  try {
    memory = await _readMemory(
      platform,
      windows: windows,
      run: run ?? (exe, args) => Process.run(exe, args),
      meminfoPath: meminfoPath,
    ).timeout(timeout);
  } catch (_) {
    memory = null;
  }
  int? cores;
  try {
    cores = logicalCores ?? Platform.numberOfProcessors;
  } catch (_) {
    cores = null;
  }
  return SystemHardware(
    memoryBytes: memory != null && memory > 0 ? memory : null,
    logicalCores: cores != null && cores > 0 ? cores : null,
  );
}

Future<int?> _readMemory(
  HostPlatform host, {
  required WindowsSystem? windows,
  required SystemCommand run,
  required String meminfoPath,
}) async {
  if (host.isWindows) {
    return (windows ?? Win32System()).installedMemoryBytes();
  }
  if (host.isMacOS) {
    final result = await run('/usr/sbin/sysctl', ['-n', 'hw.memsize']);
    return result.exitCode == 0 ? int.tryParse('${result.stdout}'.trim()) : null;
  }
  return parseMeminfoTotal(await File(meminfoPath).readAsString());
}

/// `MemTotal` from `/proc/meminfo`, in bytes: `MemTotal:       16303428 kB`.
int? parseMeminfoTotal(String meminfo) {
  final match = RegExp(
    r'^MemTotal:\s+(\d+)\s*kB',
    multiLine: true,
    caseSensitive: false,
  ).firstMatch(meminfo);
  final kilobytes = match == null ? null : int.tryParse(match[1]!);
  return kilobytes == null ? null : kilobytes * 1024;
}
