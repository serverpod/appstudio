import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'system_hardware.dart';

/// The memory App Studio asks for, in GB as computers are sold.
const kRequiredMemoryGb = 16;

/// The processor App Studio asks for, in logical cores. Four cores with two
/// threads each pass, as does every Apple Silicon Mac; a dual-core laptop and
/// a four-core, four-thread budget chip do not. A proxy for speed, chosen
/// because it is instant and the same on every start: it says nothing about
/// how fast each core is.
const kRequiredLogicalCores = 8;

const _gib = 1024 * 1024 * 1024;

/// Below this the computer does not have [kRequiredMemoryGb].
///
/// Not 16 GiB itself: a computer sold with 16 GB reports less wherever the
/// figure is what the OS can use rather than what is fitted — Linux always,
/// Windows when the firmware does not say — and integrated graphics can hold
/// back 2 GB of it. The next size down, 12 GB, reports under 12.
const kMemoryPassBytes = 13 * _gib;

enum RequirementKind { memory, processor }

/// One thing the computer has less of than App Studio asks for.
@immutable
class RequirementShortfall {
  const RequirementShortfall.memory({required int foundGb})
    : kind = RequirementKind.memory,
      found = foundGb,
      needed = kRequiredMemoryGb;

  const RequirementShortfall.processor({required int foundCores})
    : kind = RequirementKind.processor,
      found = foundCores,
      needed = kRequiredLogicalCores;

  final RequirementKind kind;

  /// GB of memory, or logical cores.
  final int found;
  final int needed;

  String get label => switch (kind) {
    RequirementKind.memory => 'Memory',
    RequirementKind.processor => 'Processor',
  };

  /// What the computer has: "8 GB", "4 cores".
  String get foundText => switch (kind) {
    RequirementKind.memory => '$found GB',
    RequirementKind.processor => found == 1 ? '1 core' : '$found cores',
  };

  /// What App Studio asks for: "16 GB needed", "8 cores needed".
  String get neededText => switch (kind) {
    RequirementKind.memory => '$needed GB needed',
    RequirementKind.processor => '$needed cores needed',
  };

  @override
  bool operator ==(Object other) =>
      other is RequirementShortfall &&
      other.kind == kind &&
      other.found == found &&
      other.needed == needed;

  @override
  int get hashCode => Object.hash(kind, found, needed);

  @override
  String toString() => '${kind.name}=$found/$needed';
}

/// Where [hardware] falls short, memory first. Empty when it meets the
/// requirements — and for whatever could not be read: a reading that failed
/// is no reason to tell someone their computer is too slow.
List<RequirementShortfall> findShortfalls(SystemHardware hardware) => [
  if (hardware.memoryBytes case final bytes? when bytes < kMemoryPassBytes)
    RequirementShortfall.memory(foundGb: (bytes / _gib).round()),
  if (hardware.logicalCores case final cores?
      when cores < kRequiredLogicalCores)
    RequirementShortfall.processor(foundCores: cores),
];

/// What the launch gate needs: whether to stand in the way, what to say, and
/// the way past. `SystemRequirementsController` is the real one; Widgetbook
/// and the tests fake it.
abstract interface class SystemRequirementsView implements Listenable {
  /// Where this computer falls short. Empty on one that meets the
  /// requirements.
  List<RequirementShortfall> get shortfalls;

  /// The computer falls short and the user has not yet chosen to go on.
  bool get blocksLaunch;

  /// The user's "Try Anyway": remembered, so the question is not asked again
  /// on this computer.
  Future<void> tryAnyway();
}

/// Checks the computer against App Studio's requirements once, at launch,
/// and remembers a user who chose to go on regardless.
///
/// **The choice is kept with the readings it was made for**, not as a bare
/// flag: the same computer never asks twice, but one that reads differently
/// later — memory taken out, a virtual machine given fewer cores — asks
/// again. It lives in preferences, so an uninstall forgets it.
class SystemRequirementsController extends ChangeNotifier
    implements SystemRequirementsView {
  SystemRequirementsController({
    required this.shortfalls,
    this._triedAnyway = false,
  });

  /// Reads the hardware and the remembered choice. Never throws: launch
  /// waits on this, and a check that cannot run must not be what stops the
  /// app from starting — it then finds nothing wrong.
  static Future<SystemRequirementsController> create({
    SystemHardware? hardware,
  }) async {
    try {
      final shortfalls = findShortfalls(
        hardware ?? await readSystemHardware(),
      );
      if (shortfalls.isEmpty) {
        return SystemRequirementsController(shortfalls: const []);
      }
      final prefs = await SharedPreferences.getInstance();
      return SystemRequirementsController(
        shortfalls: shortfalls,
        triedAnyway: prefs.getString(_kTriedAnywayKey) == _signature(shortfalls),
      );
    } catch (_) {
      return SystemRequirementsController(shortfalls: const []);
    }
  }

  static const _kTriedAnywayKey = 'system_requirements.tried_anyway';

  /// The shortfalls as one stored value: `memory=8/16;processor=4/8`. It
  /// carries the requirement too, so raising one asks again.
  static String _signature(List<RequirementShortfall> shortfalls) =>
      shortfalls.join(';');

  @override
  final List<RequirementShortfall> shortfalls;

  bool _triedAnyway;

  @override
  bool get blocksLaunch => shortfalls.isNotEmpty && !_triedAnyway;

  @override
  Future<void> tryAnyway() async {
    if (!blocksLaunch) return;
    _triedAnyway = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kTriedAnywayKey, _signature(shortfalls));
    } catch (_) {
      // Not remembered, then: the worst case is being asked once more.
    }
  }
}
