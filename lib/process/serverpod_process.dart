import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../platform/host.dart';
import '../preview/preview_phase.dart';
import '../process/database_repair_view.dart';
import '../process/full_restart_view.dart';
import '../process/project_ready_view.dart';
import '../process/registration_code.dart';
import '../runner/runner_actions_view.dart';
import '../runner/runner_client.dart';
import '../runner/runner_discovery.dart';
import '../runner/runner_log.dart';
import '../runner/runner_ownership.dart';
import '../runner/runner_postgres.dart';
import '../runner/runner_protocol.dart';
import '../runner/server_status.dart';
import '../session/project_session.dart';
import '../toolchain/tool_status.dart';
import '../toolchain/toolchain.dart';
import '../toolchain/toolchain_controller.dart';
import 'process_killer.dart';
import 'project_dependencies.dart';
import 'tool_command.dart';

enum ProcessState { idle, starting, running, stopping }

/// `serverpod runner start` exited before a runner could be attached to.
/// [reason] is the last error the runner logged, when it got that far.
class RunnerStartFailed implements Exception {
  RunnerStartFailed(this.message, {this.reason});

  final String message;
  final String? reason;

  @override
  String toString() => message;
}

/// A `serverpod runner start` in flight: its output, and how it ended.
class RunnerLaunch {
  RunnerLaunch({
    required this.output,
    required this.exitCode,
    required this.kill,
  });

  final Stream<String> output;
  final Future<int> exitCode;
  final void Function() kill;
}

/// Brings a runner up for [serverDir] with [toolchain]'s Serverpod CLI.
/// Injectable so tests can stand a fake runner up in-process instead.
typedef RunnerLauncher =
    Future<RunnerLaunch> Function({
      required Toolchain toolchain,
      required String serverDir,
    });

/// Resolves the project's packages before a runner is started for it.
typedef DependencyResolver =
    Future<void> Function(
      String projectPath,
      RunnerLog log,
      bool Function() isCancelled,
    );

/// `(pid 12345)`, as `serverpod runner start` names the runner it spawned.
final _runnerPid = RegExp(r'\(pid (\d+)\)');

/// How far back from a runner going away an error it logged still counts as
/// the reason. Its last words land milliseconds before the socket closes; an
/// older error is more likely a request the pod failed an hour ago.
const kRunnerExitReasonWindow = Duration(seconds: 10);

/// Owns the project's Serverpod runner: starts or finds it, attaches to it,
/// mirrors its log, and sends it commands.
///
/// Serverpod 4.1 split `serverpod start` in two: a detached runner
/// (`serverpod runner serve`) that *is* the development stack, and clients
/// that attach to its socket — the CLI's TUI is one, and App Studio is
/// another. So there is no output to scrape any more: stages, log entries,
/// operations and the Flutter app's URL all arrive as structured events
/// (`lib/runner/`), and hot reload, hot restart and migrations are commands on
/// the same connection.
///
/// **A runner may not be ours.** One runner serves each server package, and a
/// terminal `serverpod start` or an AI agent may have brought it up first.
/// Opening such a project attaches to it. Closing the project stops the
/// runner whoever started it — the project is what the user is done with.
/// Ownership is recorded on disk ([recordOwnedRunner]) so a crash or a hot
/// restart of App Studio cannot strand a runner App Studio started.
///
/// **A runner can also come up while the project is open.** After its runner
/// stops or crashes, or App Studio's own start fails, an AI agent may bring
/// one up with `serverpod runner start` — the project's `AGENTS.md` tells it
/// to. [runnerWatchInterval] is how often App Studio looks for one then, and
/// it attaches as it would on opening the project.
class ServerpodProcessController extends ChangeNotifier
    implements
        DatabaseRepairView,
        FullRestartView,
        ProjectReadyView,
        RunnerActionsView {
  ServerpodProcessController({
    required this.toolchains,
    required this.session,
    RunnerLog? log,
    RunnerLauncher? launcher,
    DependencyResolver? dependencies,
    this.runnerWatchInterval = const Duration(seconds: 1),
  })  : log = log ?? RunnerLog(),
        _launcher = launcher ?? launchRunnerProcess,
        _resolveDependencies = dependencies {
    session.addListener(_onSessionChanged);
    _onSessionChanged();
  }

  final ToolchainController toolchains;
  final ProjectSession session;

  /// What the server log pane draws.
  final RunnerLog log;

  final RunnerLauncher _launcher;
  final DependencyResolver? _resolveDependencies;

  /// How often to look for a runner someone else started, while the project
  /// is open and has none attached ([_watchForRunner]).
  final Duration runnerWatchInterval;

  Timer? _watchTimer;
  bool _watchProbing = false;

  /// The runner that just went away or could not be attached to, which the
  /// watch must not take for a new one.
  int? _watchIgnoresPid;

  String? _boundProjectPath;

  /// Bumped by every project switch, so only the latest one starts a runner.
  int _switches = 0;

  /// Bumped by every start and stop, so a start overtaken by either drops out
  /// at its next await instead of attaching a runner nobody wants.
  int _epoch = 0;

  bool _starting = false;
  bool _preparing = false;
  bool _stopping = false;
  bool _restarting = false;
  Completer<void>? _stopDone;
  String? _error;

  /// The local databases the last failure found damaged
  /// ([findDamagedDatabases]), until the next start or stop.
  List<String> _damagedDatabases = const [];
  bool _resettingDatabase = false;

  String? _serverDir;
  RunnerLaunch? _launch;
  RunnerClient? _client;
  StreamSubscription<RunnerEvent>? _eventSub;
  RunnerStage? _stage;
  int? _exitCode;
  bool _canLaunchFlutterApps = false;
  bool _owned = false;
  int? _pid;

  String? _previewUrl;
  bool _live = false;
  bool _launchRequested = false;

  /// Whether App Studio started this runner, so is the first client to attach
  /// to it: the runner then launches the `auto_launch` apps itself.
  bool _runnerLaunchesApps = false;
  int _previewReloadToken = 0;
  String? _registrationCode;

  RunnerAction? _runningAction;
  RunnerAction? _failedAction;
  String? _actionError;

  /// The runner's stage, or null with no runner attached.
  RunnerStage? get stage => _stage;

  /// The toolbar's status line. Its own listenable: it follows the runner's
  /// operations too, which this controller deliberately does not notify for.
  late final ServerStatusView status = _ProcessServerStatus(this);

  /// What the server is doing, in one line: running, stopped and why, or —
  /// while busy — the latest operation in flight.
  ServerStatus serverStatus({DateTime? now}) {
    switch (state) {
      case ProcessState.stopping:
        return const ServerStatus.busy('Stopping the server');
      case ProcessState.idle:
        if (_resettingDatabase) {
          return const ServerStatus.busy('Resetting the database');
        }
        if (databaseIsDamaged) {
          return const ServerStatus.stopped(
            'Database error',
            detail: kDatabaseDamagedExplanation,
          );
        }
        return _error == null
            ? const ServerStatus.stopped('Stopped')
            : ServerStatus.stopped('Stopped', detail: _error);
      case ProcessState.starting || ProcessState.running:
        break;
    }
    if (_stage == RunnerStage.degraded) {
      return ServerStatus.stopped('Build failed', detail: error);
    }
    if (_error case final error?) {
      return ServerStatus.stopped('Failed', detail: error);
    }

    // The latest operation that has been running long enough to be worth
    // naming. A younger one is waited out rather than ignored.
    final at = now ?? DateTime.now();
    Duration? settlesIn;
    for (final operation in log.activeOperations.reversed) {
      if (_isStream(operation.label)) continue;
      final age = at.difference(operation.startedAt);
      if (age >= kStatusOperationDelay) {
        return ServerStatus.busy(_sentence(operation.label));
      }
      final wait = kStatusOperationDelay - age;
      if (settlesIn == null || wait < settlesIn) settlesIn = wait;
    }

    final app = previewApp;
    return switch (phase) {
      PreviewPhase.ready => const ServerStatus.running(),
      PreviewPhase.fetchingDependencies =>
        ServerStatus.busy('Fetching packages', settlesIn: settlesIn),
      PreviewPhase.startingServerpod =>
        ServerStatus.busy('Starting Serverpod', settlesIn: settlesIn),
      PreviewPhase.waitingForServer =>
        ServerStatus.busy('Starting the server', settlesIn: settlesIn),
      PreviewPhase.loadingApp => ServerStatus.busy(
          switch (app?.status.launchStage) {
            final stage? => _sentence(stage),
            null => 'Launching ${app?.name ?? 'the app'}',
          },
          settlesIn: settlesIn,
        ),
      PreviewPhase.connecting =>
        ServerStatus.busy('Loading the app', settlesIn: settlesIn),
      PreviewPhase.idle ||
      PreviewPhase.stopping ||
      PreviewPhase.failed =>
        const ServerStatus.stopped('Stopped'),
    };
  }

  /// The stack card's three parts. Server and database move together — the
  /// runner reports no state of its own for the embedded Postgres — except
  /// that a database App Studio found damaged is the one part that says so.
  StackStatus stackStatus() {
    switch (state) {
      case ProcessState.stopping:
        return StackStatus.allBusy('Stopping');
      case ProcessState.idle:
        if (_resettingDatabase) {
          return const StackStatus(
            server: StackPart(StackPartState.busy, 'Waiting'),
            database: StackPart(StackPartState.busy, 'Resetting'),
            app: StackPart(StackPartState.down, 'Stopped'),
          );
        }
        if (databaseIsDamaged) {
          return const StackStatus(
            server: StackPart(StackPartState.down, 'Stopped'),
            database: StackPart(StackPartState.down, 'Damaged'),
            app: StackPart(StackPartState.down, 'Stopped'),
          );
        }
        return StackStatus.allDown(_error == null ? 'Stopped' : 'Failed');
      case ProcessState.starting || ProcessState.running:
        break;
    }
    if (_stage == RunnerStage.degraded) {
      return StackStatus.allDown('Build failed');
    }
    if (_error != null) return StackStatus.allDown('Failed');

    const serverUp = StackPart(StackPartState.up, 'Running');
    final app = previewApp;
    final url = previewUrl;
    final stack = switch (phase) {
      PreviewPhase.ready => StackStatus(
          server: serverUp,
          database: serverUp,
          app: StackPart(
            StackPartState.up,
            url == null ? 'Running' : '${url.host}:${url.port}',
            link: url,
          ),
        ),
      PreviewPhase.loadingApp || PreviewPhase.connecting => const StackStatus(
          server: serverUp,
          database: serverUp,
          app: StackPart(StackPartState.busy, 'Launching'),
        ),
      PreviewPhase.fetchingDependencies => StackStatus.allBusy('Fetching packages'),
      PreviewPhase.startingServerpod ||
      PreviewPhase.waitingForServer => StackStatus.allBusy('Starting'),
      PreviewPhase.idle ||
      PreviewPhase.stopping ||
      PreviewPhase.failed => StackStatus.allDown('Stopped'),
    };
    // The app row goes by the app's own name once the runner has said it.
    return StackStatus(
      server: stack.server,
      database: stack.database,
      app: stack.app.titled(app?.name),
    );
  }

  /// A runner label as a status line, without the trailing dots the CLI adds
  /// for a terminal (`Launching Flutter app...`) — the spinner beside it
  /// already says it is in progress.
  ///
  /// The launch operation's aside is dropped too: the CLI names it
  /// `Launching <app> (first run may take 30-60s)`, which crowds a one-line
  /// status. Only that exact text, so nothing else the CLI adds in brackets is
  /// lost; the server log keeps the label whole.
  static String _sentence(String label) => label
      .replaceAll(_firstRunAside, '')
      .replaceAll(RegExp(r'[.…\s]+$'), '');

  static const _firstRunAside = ' (first run may take 30-60s)';

  /// An open method stream (`STREAM <endpoint>.<method>`, from the pod's
  /// session log). It stays in flight for as long as a client is connected —
  /// the whole time the app runs — so it says nothing about what the server
  /// is doing and would hold the spinner up forever. The log still shows it.
  static bool _isStream(String label) => label.startsWith('STREAM ');

  /// Whether the attached runner is one App Studio started, and so stops.
  bool get ownsRunner => _owned;

  ProcessState get state {
    if (_stopping) return ProcessState.stopping;
    if (_client != null) {
      return switch (_stage) {
        RunnerStage.running || RunnerStage.degraded => ProcessState.running,
        RunnerStage.stopping => ProcessState.stopping,
        RunnerStage.starting || null => ProcessState.starting,
      };
    }
    return _starting ? ProcessState.starting : ProcessState.idle;
  }

  PreviewPhase get phase {
    switch (state) {
      case ProcessState.idle:
        return _error != null ? PreviewPhase.failed : PreviewPhase.idle;
      case ProcessState.stopping:
        return PreviewPhase.stopping;
      case ProcessState.starting || ProcessState.running:
        break;
    }
    if (_error != null || _stage == RunnerStage.degraded) {
      return PreviewPhase.failed;
    }
    if (_preparing) return PreviewPhase.fetchingDependencies;
    if (_client == null) return PreviewPhase.startingServerpod;
    if (_previewUrl != null) {
      return _live ? PreviewPhase.ready : PreviewPhase.connecting;
    }
    final app = previewApp;
    if ((app?.status.launching ?? false) || _stage == RunnerStage.running) {
      return PreviewPhase.loadingApp;
    }
    return PreviewPhase.waitingForServer;
  }

  /// The Flutter app the preview shows: the one with a URL, else the one
  /// configured for the headless web device, else the first.
  FlutterAppLog? get previewApp {
    final apps = log.apps;
    return apps.where((app) => app.status.url != null).firstOrNull ??
        apps.where((a) => a.config.device == kHeadlessWebDevice).firstOrNull ??
        apps.firstOrNull;
  }

  /// Where the preview loads the app. The runner publishes it — `flutter run
  /// -d web-server` picks a free port, so it differs per project and per run.
  Uri? get previewUrl => switch (_previewUrl) {
        final url? => Uri.tryParse(url),
        null => null,
      };

  /// The Flutter app is being served, so CEF may load it.
  bool get previewReady =>
      _previewUrl != null &&
      (state == ProcessState.starting || state == ProcessState.running);

  /// The whole stack is up and the app is live in the preview.
  ///
  /// Stricter than [previewReady]: with `-d web-server` the app's `main()`
  /// only runs once a page has connected, and the page reports that itself.
  /// `PreviewPhase.ready` is the first moment there is a running project to
  /// hand to an editor.
  @override
  bool get projectIsReady => phase == PreviewPhase.ready;

  /// Increments when the preview should hard-reload.
  int get previewReloadToken => _previewReloadToken;

  /// Why the server is not running, if that is a failure.
  String? get error =>
      _error ??
      (_stage == RunnerStage.degraded
          ? 'The project failed to build, so the server is not running. The '
              'server log has the errors — it starts again as soon as the '
              'project builds.'
          : null);

  /// Sign-up code the server last logged, until dismissed or superseded.
  String? get registrationCode => _registrationCode;

  bool get canStop =>
      state == ProcessState.running || state == ProcessState.starting;

  /// True for the whole of [restart], across the stop *and* the start.
  ///
  /// Without it the UI sees a moment of [ProcessState.idle] between the two and
  /// flips the restart button to "start the server", which reads as the restart
  /// having failed.
  bool get isRestarting => _restarting;

  @override
  bool get isTransitioning =>
      _restarting ||
      state == ProcessState.starting ||
      state == ProcessState.stopping;

  @override
  bool get canRestart => session.hasProject && !isTransitioning;

  @override
  bool get isStopped => state == ProcessState.idle;

  @override
  bool get databaseIsDamaged => _damagedDatabases.isNotEmpty;

  @override
  bool get canHotRestart =>
      _client != null && _stage == RunnerStage.running && !_stopping;

  @override
  bool get canMigrate =>
      _client != null &&
      (_stage == RunnerStage.running || _stage == RunnerStage.degraded) &&
      !_stopping;

  @override
  RunnerAction? get runningAction => _runningAction;

  @override
  RunnerAction? get failedAction => _failedAction;

  @override
  String? get actionError => _actionError;

  void _onSessionChanged() {
    final path = session.projectPath;
    if (path == null) {
      _boundProjectPath = null;
      _stopWatching();
      unawaited(stop());
      return;
    }
    if (path == _boundProjectPath && state != ProcessState.idle) return;
    unawaited(_startForProject(path));
  }

  Future<void> _startForProject(String projectPath) async {
    final ticket = ++_switches;
    if (state != ProcessState.idle || _launch != null) await stop();
    if (ticket != _switches || session.projectPath != projectPath) return;
    _boundProjectPath = projectPath;
    await start();
  }

  /// Finds the project's runner and attaches to it, starting one first if
  /// none is running.
  Future<void> start() async {
    final projectPath = session.projectPath;
    if (projectPath == null || _starting || _client != null || _stopping) {
      return;
    }
    final epoch = ++_epoch;
    bool cancelled() => epoch != _epoch || session.projectPath != projectPath;

    _stopWatching();
    _starting = true;
    _error = null;
    _damagedDatabases = const [];
    _registrationCode = null;
    _launchRequested = false;
    _runnerLaunchesApps = false;
    _live = false;
    _previewUrl = null;
    _owned = false;
    _pid = null;
    // Cleared until found: the watch for a runner keys on it, and must not go
    // on watching the previous project's server after a failed switch.
    _serverDir = null;
    log.clear();
    notifyListeners();

    try {
      final serverDir = await findServerDirectory(projectPath);
      if (serverDir == null) {
        throw const RunnerDiscoveryException(
          'No Serverpod server package was found in this folder.',
        );
      }
      _serverDir = serverDir;

      final resolution = await _settle(serverDir, cancelled);
      if (cancelled()) return;
      switch (resolution) {
        case IncompatibleRunner(:final message):
          throw RunnerDiscoveryException(message);
        case LiveRunner(:final manifest, :final socketPath):
          final owned = await readOwnedRunner();
          _owned = owned?.matches(serverDir, manifest.pid) ?? false;
          _pid = manifest.pid;
          log.addLocal(
            _owned
                ? 'Reattaching to the Serverpod runner App Studio started '
                    '(pid ${manifest.pid}).'
                : 'Attaching to the Serverpod runner already running for this '
                    'project (pid ${manifest.pid}). It was started outside App '
                    'Studio; closing the project stops it.',
          );
          await _attach(socketPath, epoch);
        case NoRunner():
          _preparing = true;
          notifyListeners();
          await (_resolveDependencies ?? _pubGet)(
            projectPath,
            log,
            cancelled,
          );
          if (cancelled()) return;
          _preparing = false;
          notifyListeners();
          final socketPath = await _launchRunner(serverDir, cancelled);
          if (socketPath == null || cancelled()) return;
          _runnerLaunchesApps = true;
          await _attach(socketPath, epoch);
      }
    } on RunnerStartFailed catch (e) {
      if (cancelled()) return;
      final pid = _pid;
      _fail(e.message, reason: e.reason);
      _watchForRunner(ignoring: pid);
    } catch (e) {
      if (cancelled()) return;
      final pid = _pid;
      _fail('$e');
      // Whatever went wrong, someone can still bring a runner up — an agent
      // fixing the build error this start stopped on, say.
      _watchForRunner(ignoring: pid);
    } finally {
      if (epoch == _epoch) {
        _starting = false;
        _preparing = false;
        notifyListeners();
      }
    }
  }

  Future<void> _pubGet(
    String projectPath,
    RunnerLog log,
    bool Function() isCancelled,
  ) =>
      resolveProjectDependencies(
        projectPath,
        toolchain: toolchains.current,
        log: log,
        isCancelled: isCancelled,
      );

  /// Resolves the runner, waiting out one that is shutting down: it holds the
  /// package's lock until it has gone, and a runner started meanwhile would
  /// die on it.
  Future<RunnerResolution> _settle(
    String serverDir,
    bool Function() cancelled, {
    Duration patience = const Duration(seconds: 15),
  }) async {
    final waited = Stopwatch()..start();
    while (true) {
      final resolution = await resolveRunner(serverDir);
      final inTransit = switch (resolution) {
        LiveRunner(:final manifest) => manifest.stage == RunnerStage.stopping,
        _ => false,
      };
      if (!inTransit || waited.elapsed > patience || cancelled()) {
        return resolution;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  /// Runs `serverpod runner start` and waits for the runner it spawns to
  /// answer. Returns its socket, or null when cancelled.
  ///
  /// The CLI's public way up, rather than spawning the hidden `runner serve`
  /// ourselves: it handles the lock, a runner another client is starting at
  /// the same moment, and the options a running one was started with. It
  /// returns only once the whole stack is up — minutes on a cold project — but
  /// the runner answers within seconds of being spawned, so this attaches as
  /// soon as it does and lets the CLI finish on its own.
  Future<String?> _launchRunner(
    String serverDir,
    bool Function() cancelled,
  ) async {
    log.addLocal('serverpod runner start');
    final launch = await _launcher(
      toolchain: toolchains.current,
      serverDir: serverDir,
    );
    _launch = launch;
    _owned = true;

    var attached = false;
    final output = <String>[];
    unawaited(
      launch.output.forEach((line) {
        final plain = stripAnsi(line);
        if (_runnerPid.firstMatch(plain) case final match?) {
          _pid ??= int.tryParse(match[1]!);
        }
        output.add(plain);
        // Once attached the runner's own log takes over, and this would only
        // repeat it.
        if (!attached && plain.trim().isNotEmpty) log.addLocal(plain);
      }).catchError((_) {}),
    );
    int? exitCode;
    unawaited(launch.exitCode.then((code) => exitCode = code));

    while (true) {
      if (cancelled()) return null;
      final resolution = await resolveRunner(serverDir);
      if (resolution case LiveRunner(
        :final manifest,
        :final socketPath,
      ) when manifest.stage != RunnerStage.stopping) {
        attached = true;
        _pid = manifest.pid;
        await recordOwnedRunner(
          OwnedRunner(serverDir: serverDir, pid: manifest.pid),
        );
        return socketPath;
      }
      if (resolution case IncompatibleRunner(:final message)) {
        throw RunnerDiscoveryException(message);
      }
      if (exitCode != null) {
        _launch = null;
        // A runner refused at startup (a port held by something that is not
        // a runner, say) dies before it can be attached to, so its reason is
        // only in its log file. The pid comes from the CLI's output.
        final pid = _pid;
        throw RunnerStartFailed(
          'The Serverpod runner did not start (`serverpod runner start` exited '
          'with code $exitCode). The server log has its output.',
          reason: pid == null
              ? null
              : await runnerStartupError(serverDir, pid: pid),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  Future<void> _attach(String socketPath, int epoch) async {
    final client = await RunnerClient.connect(socketPath);
    if (epoch != _epoch) {
      await client.close();
      return;
    }
    _client = client;
    _eventSub = client.events.listen(_onEvent);
    await client.attach((snapshot) {
      log.applySnapshot(snapshot);
      _stage = snapshot.stage;
      _exitCode = snapshot.exitCode;
      _canLaunchFlutterApps = snapshot.canLaunchFlutterApps;
      _syncPreviewUrl();
    });
    unawaited(client.done.then((_) => _onDisconnected(client)));
    notifyListeners();
    _launchPreviewAppIfIdle();
  }

  void _onEvent(RunnerEvent event) {
    log.applyEvent(event);
    var changed = false;
    switch (event) {
      case StageChangedEvent(:final stage, :final exitCode):
        changed = _stage != stage;
        _stage = stage;
        _exitCode = exitCode ?? _exitCode;
      case ServerLogEvent(:final record):
        if (parseRegistrationCode(record.message) case final code?) {
          _registrationCode = code;
          changed = true;
        }
      case FlutterAppStateEvent() || FlutterAppsChangedEvent():
        // Launching → running moves the phase even with no URL change.
        changed = true;
      case _:
        break;
    }
    changed = _syncPreviewUrl() || changed;
    // Only phase-level changes notify: every listener of this controller
    // rebuilds the shell, and a busy server logs many times a second. The log
    // pane listens to [log] for the rest.
    if (changed) notifyListeners();
    _launchPreviewAppIfIdle();
  }

  /// Takes the preview app's URL, and whether that moved.
  bool _syncPreviewUrl() {
    final url = previewApp?.status.url;
    if (url == _previewUrl) return false;
    _previewUrl = url;
    // A new URL is a new page, so the app has to come up in it again.
    _live = false;
    return true;
  }

  /// Launches the preview app once per attach if the runner has not.
  ///
  /// Only `auto_launch` apps start by themselves, and a project created
  /// outside App Studio may not have it. An `auto_launch` app of a runner App
  /// Studio started is the runner's to launch: when another project holds the
  /// configured ports, it waits for the server's actual API port and builds
  /// the app against it, and a launch asked for meanwhile would point the app
  /// at the configured port, so at that other project's server.
  void _launchPreviewAppIfIdle() {
    final client = _client;
    final app = previewApp;
    if (client == null ||
        app == null ||
        (app.config.autoLaunch && _runnerLaunchesApps) ||
        _launchRequested ||
        !_canLaunchFlutterApps ||
        _stage != RunnerStage.running ||
        app.status.running ||
        app.status.launching) {
      return;
    }
    _launchRequested = true;
    unawaited(
      client.launchFlutterApp(app.id).catchError((Object e) {
        log.addLocal(
          'Could not launch ${app.name}.',
          level: RunnerLogLevel.warning,
          error: '$e',
        );
      }),
    );
  }

  Future<void> _onDisconnected(RunnerClient client) async {
    if (!identical(client, _client) || _stopping) return;
    await _eventSub?.cancel();
    _eventSub = null;
    final serverDir = _serverDir;
    final epoch = _epoch;

    // `_client` stays put while this decides what the drop means, so the
    // state does not flicker to idle on the way to "reattached" or "failed".
    if (serverDir != null) {
      final resolution = await resolveRunner(serverDir);
      if (epoch != _epoch || !identical(client, _client)) return;
      // The connection dropped under a live runner — a socket hiccup, not a
      // shutdown. Take a fresh snapshot.
      if (resolution case LiveRunner(
        :final manifest,
        :final socketPath,
      ) when manifest.stage != RunnerStage.stopping) {
        _client = null;
        try {
          await _attach(socketPath, epoch);
          return;
        } catch (_) {}
      }
      if (resolution case NoRunner(staleManifest: final manifest?)) {
        _exitCode = manifest.exitCode ?? _exitCode;
      }
    }

    // It has gone. Whoever stopped it, the session is over — until someone
    // starts another, which the watch picks up.
    final exitCode = _exitCode;
    // A runner that dies after the attach — a crash, or a shutdown it chose —
    // usually logged why on the way out; the exit code alone does not say.
    final reason = log
        .latestRunnerError(
          since: DateTime.now().subtract(kRunnerExitReasonWindow),
        )
        ?.message
        .trim();
    final wasOwned = _owned;
    final pid = _pid;
    _resetRunner();
    _watchForRunner(ignoring: pid);
    if (exitCode == 0) {
      log.addLocal('The Serverpod runner was stopped outside App Studio.');
    } else {
      _fail(
        exitCode == null
            ? 'The Serverpod runner stopped unexpectedly.'
            : 'The Serverpod runner stopped with exit code $exitCode.',
        reason: reason,
      );
    }
    notifyListeners();
    if (wasOwned) await clearOwnedRunner();
  }

  /// Stops the runner, waits for it to be gone, then starts a fresh one.
  ///
  /// A runner that failed to build is asked to retry instead — it is still
  /// up, and rebuilding is the part that needs doing. Starting from
  /// [ProcessState.idle] is a plain start: after a crash there is nothing to
  /// stop, and refusing to act would leave the one button that fixes it doing
  /// nothing.
  ///
  /// The stop applies to a runner App Studio found as much as to one it
  /// started — the user asked for a restart — and the runner that replaces it
  /// is App Studio's.
  @override
  Future<void> restart() async {
    final projectPath = session.projectPath;
    if (projectPath == null || isTransitioning) return;

    _restarting = true;
    notifyListeners();
    try {
      final client = _client;
      if (client != null && _stage == RunnerStage.degraded) {
        _error = null;
        log.addLocal('Retrying the build.');
        await client.retryStart();
        return;
      }
      if (_client != null || _launch != null) await stop();
      if (session.projectPath != projectPath) return;
      await start();
    } catch (e) {
      _fail('$e');
    } finally {
      _restarting = false;
      notifyListeners();
    }
  }

  /// Deletes the local database a crash left unable to start, then starts the
  /// server, which creates it again and applies the project's migrations.
  ///
  /// Only ever what [findDamagedDatabases] reports, and only while the server
  /// is stopped. The caller has asked the user: the data is lost.
  @override
  Future<void> resetDatabase() async {
    final projectPath = session.projectPath;
    final serverDir = _serverDir;
    if (projectPath == null ||
        serverDir == null ||
        !databaseIsDamaged ||
        isTransitioning) {
      return;
    }

    _restarting = true;
    _resettingDatabase = true;
    _stopWatching();
    notifyListeners();
    try {
      // None should be running on a database that cannot start, but the
      // Windows runner has left one behind before, and its files must not be
      // deleted under it.
      if (currentHost.isWindows) {
        await stopOrphanedPostgres(
          serverDir,
          isAlive: const ProcessKiller().isAlive,
          settle: Duration.zero,
        );
      }
      await resetDamagedDatabases(serverDir);
      _resettingDatabase = false;
      if (session.projectPath != projectPath) return;
      await start();
    } catch (e) {
      _resettingDatabase = false;
      _fail('The local database could not be reset. $e');
      _watchForRunner();
    } finally {
      _resettingDatabase = false;
      _restarting = false;
      notifyListeners();
    }
  }

  /// Hard-reloads the CEF preview, ignoring its cache.
  ///
  /// One reload path, and it is always the hard one — a plain navigation
  /// re-serves the cached `main.dart.js`, so a rebuilt app would look
  /// unchanged.
  void requestPreviewReload() {
    if (!previewReady) return;
    _previewReloadToken++;
    notifyListeners();
  }

  /// Stops the attached runner, whether App Studio started it or found it.
  ///
  /// Closing a project, switching, quitting and Sparkle's relaunch all come
  /// through here, and in each the user is done with the project's server —
  /// a runner a terminal or an agent started included.
  ///
  /// Awaitable on purpose: `teardownSession` waits on it, so a quit or an
  /// update never leaves a runner behind with nobody to stop it.
  ///
  /// It also ends the watch for a runner someone else starts: a stop is a quit,
  /// an update, a project switch or the first half of a restart, and in none
  /// of them should App Studio attach again on its own.
  Future<void> stop() async {
    _stopWatching();
    if (_stopping) return _stopDone?.future;
    if (state == ProcessState.idle && _launch == null) return;

    _epoch++;
    _stopping = true;
    final done = _stopDone = Completer<void>();
    notifyListeners();
    try {
      final client = _client;
      if (client != null) {
        log.addLocal('Stopping the Serverpod runner.');
        final serverDir = _serverDir;
        var stopped = false;
        try {
          await client.stop();
          await client.done.timeout(const Duration(seconds: 15));
          stopped = true;
        } catch (_) {
          _signalRunner();
        }
        if (stopped && serverDir != null && currentHost.isWindows) {
          await stopOrphanedPostgres(
            serverDir,
            isAlive: const ProcessKiller().isAlive,
          );
        }
        if (_owned) await clearOwnedRunner();
      } else if (_launch != null) {
        // Started but never attached: the CLI is still waiting for its
        // runner, and the runner may already exist.
        if (!currentHost.isWindows) _launch?.kill();
        _signalRunner();
        await clearOwnedRunner();
      }
    } finally {
      _resetRunner();
      _error = null;
      _damagedDatabases = const [];
      _stopping = false;
      notifyListeners();
      done.complete();
    }
  }

  /// The runner by signal, for when its socket cannot ask it. It handles
  /// SIGTERM as a graceful shutdown.
  ///
  /// Not on Windows, where there is no such request — only ending the process
  /// — and ending a process that holds AF_UNIX connections, as the runner and
  /// the CLI waiting on it do, has blue-screened Windows (afunix.sys,
  /// specs/windows_port.md). The runner is left up for
  /// `serverpod runner stop`, and the log says so.
  void _signalRunner() {
    final pid = _pid;
    if (pid == null || pid <= 0) return;
    if (currentHost.isWindows) {
      log.addLocal(
        'The Serverpod runner did not stop when asked and was left running. '
        'Stop it with `serverpod runner stop` in the server folder.',
        level: RunnerLogLevel.warning,
      );
      return;
    }
    unawaited(const ProcessKiller().requestStop(pid));
  }

  void _resetRunner() {
    unawaited(_eventSub?.cancel());
    _eventSub = null;
    final client = _client;
    _client = null;
    if (client != null && !client.isClosed) unawaited(client.close());
    _launch = null;
    _stage = null;
    _exitCode = null;
    _owned = false;
    _pid = null;
    _previewUrl = null;
    _live = false;
    _registrationCode = null;
    _starting = false;
    _preparing = false;
    log.detach();
  }

  /// Looks for a runner someone else starts for the open project, every
  /// [runnerWatchInterval], and attaches to the first that answers.
  ///
  /// Only after a runner went away or a start failed — never after [stop].
  /// [ignoring] is the pid of the runner that just went, so a manifest it left
  /// behind is never mistaken for a new one.
  void _watchForRunner({int? ignoring}) {
    _stopWatching();
    if (_disposed || _serverDir == null || session.projectPath == null) return;
    _watchIgnoresPid = ignoring;
    _watchTimer = Timer.periodic(
      runnerWatchInterval,
      (_) => unawaited(_probeForRunner()),
    );
  }

  void _stopWatching() {
    _watchTimer?.cancel();
    _watchTimer = null;
  }

  bool get _canAttachFromWatch =>
      _watchTimer != null &&
      state == ProcessState.idle &&
      !_restarting &&
      _launch == null &&
      session.projectPath != null;

  Future<void> _probeForRunner() async {
    final serverDir = _serverDir;
    if (_watchProbing || serverDir == null || !_canAttachFromWatch) return;
    _watchProbing = true;
    try {
      final resolution = await resolveRunner(serverDir);
      if (resolution case LiveRunner(:final manifest)
          when manifest.stage != RunnerStage.stopping &&
              manifest.pid != _watchIgnoresPid &&
              _canAttachFromWatch) {
        _stopWatching();
        await start();
      }
    } catch (_) {
      // A manifest caught mid-write or a socket path out of reach: the next
      // tick looks again.
    } finally {
      _watchProbing = false;
    }
  }

  /// Records a failure: [message] goes to the log, and [reason] — when the
  /// runner said why — is what the status shows instead. The runner's own line
  /// is already in the log, so it is not written twice.
  void _fail(String message, {String? reason}) {
    _error = (reason == null || reason.isEmpty) ? message : reason;
    log.addLocal(message, level: RunnerLogLevel.error);
    notifyListeners();
    unawaited(_lookForDatabaseDamage());
  }

  /// After a failure, checks whether the project's local database is beyond a
  /// retry: the status then says so and offers a reset in place of Try Again,
  /// which would only fail the same way.
  ///
  /// Whatever failed, not only a start that names the database: a database in
  /// this state cannot start, so it is the next failure if it is not this one.
  Future<void> _lookForDatabaseDamage() async {
    final serverDir = _serverDir;
    if (serverDir == null) return;
    final epoch = _epoch;
    final damaged = await findDamagedDatabases(serverDir);
    if (damaged.isEmpty ||
        epoch != _epoch ||
        serverDir != _serverDir ||
        _error == null ||
        listEquals(damaged, _damagedDatabases)) {
      return;
    }
    _damagedDatabases = damaged;
    log.addLocal(
      '$kDatabaseDamagedExplanation Resetting it deletes it and creates a '
      'new, empty one.',
      level: RunnerLogLevel.error,
      error: damaged.join('\n'),
    );
    notifyListeners();
  }

  /// Called by the preview pane once the Flutter app's `main()` is running in
  /// the page it loaded.
  void markPreviewLive() {
    if (!previewReady || _live) return;
    _live = true;
    _error = null;
    notifyListeners();
  }

  /// Clears the registration code banner (user dismissed it).
  void dismissRegistrationCode() {
    if (_registrationCode == null) return;
    _registrationCode = null;
    notifyListeners();
  }

  /// The runner answers once the server has rebooted and every Flutter app has
  /// restarted, so the reload lands on the new build. It also triggers a
  /// browser refresh of its own, but through DWDS, which leaves the cached
  /// `main.dart.js` in place — so the preview is hard-reloaded here as well.
  /// Only on success: reloading after a failed restart would re-serve the old
  /// app and make it look like the restart worked.
  @override
  Future<void> hotRestart() async {
    if (!canHotRestart) return;
    final ok = await _run(RunnerAction.hotRestart, (client) async {
      await client.hotRestart();
      return true;
    });
    if (ok ?? false) requestPreviewReload();
  }

  /// Hot-restarts a preview whose app never started in the page.
  ///
  /// The pane calls this when it has waited out a load and the app's `main()`
  /// still has not run, which otherwise leaves a blank page reported as
  /// running. A hot restart is what brings such a page back by hand, and a
  /// Full Restart costs minutes.
  ///
  /// True when the restart went through and asked for the preview's hard
  /// reload, which then reveals the page itself. False when nothing was
  /// restarted — the app is already live, no restart is possible now, or the
  /// runner refused — and the pane has to reveal what it has.
  Future<bool> recoverStalledPreview() async {
    if (!previewReady || _live || !canHotRestart) return false;
    log.addLocal(
      'The app did not start in the preview. Hot restarting it.',
      level: RunnerLogLevel.warning,
    );
    final token = _previewReloadToken;
    await hotRestart();
    return _previewReloadToken != token;
  }

  @override
  Future<MigrationResult?> createMigration({bool force = false}) =>
      _migration(
        RunnerAction.createMigration,
        (client) => client.createMigration(force: force),
      );

  @override
  Future<MigrationResult?> createRepairMigration({bool force = false}) =>
      _migration(
        RunnerAction.createRepairMigration,
        (client) => client.createRepairMigration(force: force),
      );

  @override
  Future<void> applyMigrations() async {
    if (!canMigrate) return;
    await _run(RunnerAction.applyMigrations, (client) async {
      await client.applyMigrations();
      return true;
    });
  }

  Future<MigrationResult?> _migration(
    RunnerAction action,
    Future<MigrationResult> Function(RunnerClient client) body,
  ) async {
    if (!canMigrate) return null;
    final result = await _run(action, body);
    if (result != null && result.isError && !result.abortedForWarnings) {
      _failedAction = action;
      _actionError = result.message;
      notifyListeners();
    }
    return result;
  }

  Future<T?> _run<T>(
    RunnerAction action,
    Future<T> Function(RunnerClient client) body,
  ) async {
    final client = _client;
    if (client == null || _runningAction != null) return null;
    _runningAction = action;
    _failedAction = null;
    _actionError = null;
    notifyListeners();
    try {
      return await body(client);
    } catch (e) {
      _failedAction = action;
      _actionError = '$e';
      log.addLocal(
        '${action.label} failed.',
        level: RunnerLogLevel.error,
        error: '$e',
      );
      return null;
    } finally {
      _runningAction = null;
      notifyListeners();
    }
  }

  bool _disposed = false;

  /// A runner outlives this controller's listeners: a stop or a disconnect can
  /// finish after `dispose()`, and has nobody left to tell.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    session.removeListener(_onSessionChanged);
    _stopWatching();
    if (canStop) unawaited(stop());
    _disposed = true;
    super.dispose();
  }
}

/// Starts `serverpod runner start --directory <serverDir>`.
///
/// The `--directory` is the server package, which App Studio finds itself
/// ([findServerDirectory]): given anything else the CLI would search from its
/// working directory, and could settle on a different package than the one
/// whose manifest App Studio watches.
///
/// An ordinary child, not a PTY. The runner it spawns is detached by the CLI,
/// so this process exits once the stack is up and nothing of ours depends on
/// it after that.
Future<RunnerLaunch> launchRunnerProcess({
  required Toolchain toolchain,
  required String serverDir,
}) async {
  final serverpod = toolchain.serverpodExecutable;
  if (serverpod == null) {
    throw Exception(toolchain.unavailableReason(ToolId.serverpodCli));
  }
  final command = resolveToolCommand(
    serverpod,
    ['runner', 'start', '--directory', serverDir],
  );
  final process = await Process.start(
    command.executable,
    command.arguments,
    workingDirectory: serverDir,
    environment: {
      ...toolchain.processEnvironment(),
      // Nothing renders escape codes any more; keep them out of the log. The
      // runner, the pod and `flutter run` inherit this.
      'TERM': 'dumb',
    }..removeWhere((key, _) => key == 'COLORTERM' || key == 'COLORFGBG'),
    includeParentEnvironment: false,
  );
  final lines = StreamController<String>();
  var open = 2;
  for (final stream in [process.stdout, process.stderr]) {
    stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(lines.add, onDone: () {
      if (--open == 0) unawaited(lines.close());
    });
  }
  return RunnerLaunch(
    output: lines.stream,
    exitCode: process.exitCode,
    kill: process.kill,
  );
}

/// [ServerpodProcessController.serverStatus] as a listenable: it changes with
/// the controller and with the runner's log, which carries the operations.
class _ProcessServerStatus implements ServerStatusView {
  _ProcessServerStatus(this._process)
      : _changes = Listenable.merge([_process, _process.log]);

  final ServerpodProcessController _process;
  final Listenable _changes;

  @override
  ServerStatus get serverStatus => _process.serverStatus();

  @override
  StackStatus get stackStatus => _process.stackStatus();

  @override
  void addListener(VoidCallback listener) => _changes.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _changes.removeListener(listener);
}
