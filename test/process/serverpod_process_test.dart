// Starts real processes or opens AF_UNIX sockets: run in CI, not on the
// Windows dev laptop, where a process exiting with an AF_UNIX socket open has
// blue-screened Windows (afunix.sys). `flutter test -x process` skips it.
@Tags(['process'])
library;

import 'dart:async';
import 'dart:io';

import 'package:appstudio/preview/preview_phase.dart';
import 'package:appstudio/process/serverpod_process.dart';
import 'package:appstudio/runner/runner_actions_view.dart';
import 'package:appstudio/runner/runner_discovery.dart';
import 'package:appstudio/runner/runner_ownership.dart';
import 'package:appstudio/runner/runner_protocol.dart';
import 'package:appstudio/runner/server_status.dart';
import 'package:appstudio/session/project_session.dart';
import 'package:appstudio/toolchain/toolchain.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/afunix_guard.dart';
import '../support/fake_runner.dart';
import '../support/toolchain_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  settleAfUnixSocketsAfterAll();

  late ProjectSession session;
  late ServerpodProcessController process;
  late Directory scratch;
  final runners = <FakeRunner>[];
  var launches = 0;
  var launchedSnapshot = <String, Object?>{};

  /// Makes the next launches fail the way a project that does not build does:
  /// `serverpod runner start` exits non-zero and no runner answers.
  var launchFails = false;

  /// What a failing `serverpod runner start` prints.
  var failedLaunchOutput = ['The project failed to build.'];

  /// Stands a fake runner up the way `serverpod runner start` would, and
  /// reports the CLI as having exited cleanly once it answers.
  Future<RunnerLaunch> launcher({
    required Toolchain toolchain,
    required String serverDir,
  }) async {
    launches++;
    if (launchFails) {
      return RunnerLaunch(
        output: Stream.fromIterable(failedLaunchOutput),
        exitCode: Future.value(1),
        kill: () {},
      );
    }
    final runner = await FakeRunner.start(
      serverDir,
      pid: FakeRunner.fakePid(launches),
      snapshot: launchedSnapshot,
    );
    runners.add(runner);
    return RunnerLaunch(
      output: Stream.fromIterable([
        'Waiting for the runner (pid ${runner.pid}) to start...',
      ]),
      exitCode: Future.value(0),
      kill: () {},
    );
  }

  Future<void> until(bool Function() condition, {String? reason}) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!condition()) {
      if (DateTime.now().isAfter(deadline)) {
        fail('Timed out waiting for ${reason ?? 'condition'}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    scratch = await Directory.systemTemp.createTemp('appstudio_process');
    ownedRunnerRecordPathOverride = p.join(scratch.path, 'runner.json');
    launches = 0;
    launchedSnapshot = {};
    launchFails = false;
    failedLaunchOutput = ['The project failed to build.'];
    session = ProjectSession();
    process = ServerpodProcessController(
      toolchains: await emptyToolchainController(),
      session: session,
      launcher: launcher,
      dependencies: (_, _, _) async {},
      runnerWatchInterval: const Duration(milliseconds: 20),
    );
  });

  tearDown(() async {
    await process.stop();
    process.dispose();
    for (final runner in runners) {
      await runner.close();
      final root = Directory(p.dirname(runner.serverDir));
      if (await root.exists()) await root.delete(recursive: true);
    }
    runners.clear();
    ownedRunnerRecordPathOverride = null;
    await scratch.delete(recursive: true);
  });

  /// A project with a runner already up, started by someone else.
  Future<FakeRunner> projectWithRunner({
    String stage = 'running',
    Map<String, Object?> snapshot = const {},
  }) async {
    final root = await FakeRunner.createProject();
    final runner = await FakeRunner.start(
      FakeRunner.serverDirOf(root),
      stage: stage,
      snapshot: snapshot,
    );
    runners.add(runner);
    return runner;
  }

  Future<void> open(FakeRunner runner) async {
    await session.openPath(p.dirname(runner.serverDir));
    await until(() => process.stage != null, reason: 'attach');
  }

  group('with no project', () {
    test('restart does nothing', () async {
      await process.restart();

      expect(process.state, ProcessState.idle);
      expect(process.isRestarting, isFalse);
    });

    test('Full Restart is offered stopped, but not without a project', () {
      expect(process.isStopped, isTrue);
      expect(process.isTransitioning, isFalse);
      expect(process.canRestart, isFalse);
    });

    test('a preview reload is declined, and nobody is notified', () {
      var notifications = 0;
      process.addListener(() => notifications++);
      final before = process.previewReloadToken;

      process.requestPreviewReload();

      expect(process.previewReloadToken, before);
      expect(notifications, 0);
    });
  });

  group('a runner someone else started', () {
    test('is attached to, not started again', () async {
      final runner = await projectWithRunner();

      await open(runner);

      expect(launches, 0);
      expect(process.ownsRunner, isFalse);
      expect(process.state, ProcessState.running);
      expect(runner.calls, contains('snapshot'));
    });

    // The project is what the user is done with, whoever started its server.
    test('is stopped when the project closes', () async {
      final runner = await projectWithRunner();
      await open(runner);

      session.closeProject();
      await until(() => process.state == ProcessState.idle);

      expect(runner.calls, contains('stop'));
      await until(() => runner.isClosed, reason: 'the runner to stop');
    });

    test('stopping it elsewhere leaves App Studio idle, not failed', () async {
      final runner = await projectWithRunner();
      await open(runner);

      await runner.stopRunner();
      await until(() => process.state == ProcessState.idle);

      expect(process.phase, PreviewPhase.idle);
      expect(process.error, isNull);
    });

    test('a crash is a failure', () async {
      final runner = await projectWithRunner();
      await open(runner);

      await runner.crash();
      await until(() => process.state == ProcessState.idle);

      expect(process.phase, PreviewPhase.failed);
      expect(process.error, contains('stopped unexpectedly'));
    });

    test('a failure shows what the runner said, not its exit code', () async {
      final runner = await projectWithRunner();
      await open(runner);
      const reason = 'The database went away.';

      runner.emit(logEvent(reason, level: 'error'));
      await until(
        () => process.log.serverItems
            .whereType<RunnerLogRecord>()
            .any((r) => r.message == reason),
      );
      await runner.stopRunner(exitCode: 1);
      await until(() => process.state == ProcessState.idle);

      expect(process.error, reason);
      expect(process.serverStatus().detail, reason);
      // The log keeps the exit code, and the runner's line only once.
      final messages = process.log.serverItems
          .whereType<RunnerLogRecord>()
          .map((r) => r.message);
      expect(messages, contains(contains('exit code 1')));
      expect(messages.where((m) => m == reason), hasLength(1));
    });

    test('an old error is not taken for the reason', () async {
      final runner = await projectWithRunner();
      await open(runner);

      runner.emit({
        ...logEvent('Endpoint failed', level: 'error'),
        'time': DateTime.now()
            .subtract(kRunnerExitReasonWindow * 2)
            .toUtc()
            .toIso8601String(),
      });
      await until(
        () => process.log.serverItems
            .whereType<RunnerLogRecord>()
            .any((r) => r.message == 'Endpoint failed'),
      );
      await runner.stopRunner(exitCode: 1);
      await until(() => process.state == ProcessState.idle);

      expect(process.error, contains('exit code 1'));
    });
  });

  // An agent following the project's AGENTS.md runs `serverpod runner start`
  // when it finds nothing running — with the project open in App Studio.
  group('a runner started while the project is open', () {
    Future<FakeRunner> startAnother(String serverDir, int n) async {
      final runner = await FakeRunner.start(
        serverDir,
        pid: FakeRunner.fakePid(100 + n),
      );
      runners.add(runner);
      return runner;
    }

    test('is attached to after the last one was stopped', () async {
      final first = await projectWithRunner();
      await open(first);
      await first.stopRunner();
      await until(() => process.state == ProcessState.idle);

      final second = await startAnother(first.serverDir, 1);
      await until(
        () => process.state == ProcessState.running,
        reason: 'attach to the new runner',
      );

      expect(second.calls, contains('snapshot'));
      expect(launches, 0);
      expect(process.ownsRunner, isFalse);
    });

    test('is attached to after a crash, and clears the failure', () async {
      final first = await projectWithRunner();
      await open(first);
      await first.crash();
      await until(() => process.phase == PreviewPhase.failed);

      final second = await startAnother(first.serverDir, 2);
      await until(
        () => process.state == ProcessState.running,
        reason: 'attach to the new runner',
      );

      expect(second.calls, contains('snapshot'));
      expect(process.error, isNull);
    });

    test('is attached to after App Studio could not start one', () async {
      launchFails = true;
      // The runner started below is in `runners`, so tearDown removes this.
      final root = await FakeRunner.createProject();
      await session.openPath(root.path);
      await until(() => process.phase == PreviewPhase.failed);

      final runner = await startAnother(FakeRunner.serverDirOf(root), 3);
      await until(
        () => process.state == ProcessState.running,
        reason: 'attach to the runner the agent started',
      );

      expect(runner.calls, contains('snapshot'));
      expect(launches, 1);
      expect(process.ownsRunner, isFalse);
    });

    // A runner refused at startup — a port held by something that is not a
    // runner — dies before App Studio can attach, so the reason is only in
    // its log file. This is the path that case takes in practice.
    test('a start refused before attach shows the runner\'s logged error',
        () async {
      launchFails = true;
      final pid = FakeRunner.fakePid(7);
      failedLaunchOutput = [
        'ERROR: The runner (pid $pid) stopped during startup with exit code 1.',
      ];
      const refusal = 'The api server port 8080 is in use by something that '
          'is not a Serverpod runner. Free it, or change the port in '
          'config/development.yaml.';
      final root = await FakeRunner.createProject();
      addTearDown(() => root.delete(recursive: true));
      final logFile = File(runnerLogPath(FakeRunner.serverDirOf(root)));
      await logFile.parent.create(recursive: true);
      await logFile.writeAsString(
        '--- serverpod runner $pid started ---\n'
        '2026-11-26T16:20:58.530000 [INFO] Starting server in watch mode...\n'
        '2026-11-26T16:20:58.536156 [ERROR] $refusal\n',
      );

      await session.openPath(root.path);
      await until(() => process.phase == PreviewPhase.failed);

      expect(process.error, refusal);
      expect(
        process.log.serverItems
            .whereType<RunnerLogRecord>()
            .map((r) => r.message),
        contains(contains('exited with code 1')),
      );
    });

    // A stop is a quit, an update or a project switch: App Studio is done with
    // the project, and must not pick up whatever comes up for it next.
    test('is not attached to after App Studio stops', () async {
      final runner = await projectWithRunner();
      await open(runner);

      await process.stop();
      final next = await startAnother(runner.serverDir, 4);
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(process.state, ProcessState.idle);
      expect(next.calls, isEmpty);
    });
  });

  group('a runner App Studio started', () {
    Future<FakeRunner> openFresh() async {
      final root = await FakeRunner.createProject();
      await session.openPath(root.path);
      await until(() => process.stage != null, reason: 'attach');
      return runners.single;
    }

    test('is launched when none is running, and recorded as ours', () async {
      final runner = await openFresh();

      expect(launches, 1);
      expect(process.ownsRunner, isTrue);
      final owned = await readOwnedRunner();
      expect(owned?.pid, runner.pid);
    });

    test('is stopped when the project closes', () async {
      final runner = await openFresh();

      session.closeProject();
      await until(() => process.state == ProcessState.idle);

      expect(runner.calls, contains('stop'));
      expect(await readOwnedRunner(), isNull);
    });

    test('leaves an auto-launched app for the runner to launch', () async {
      // The runner waits for the server's API port when the configured one is
      // taken; a launch asked for first would build the app against 8080.
      launchedSnapshot = {
        'flutterApps': [demoApp],
      };
      final runner = await openFresh();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(runner.calls, isNot(contains('launchFlutterApp')));
    });

    test('still launches an app that is not auto-launched', () async {
      launchedSnapshot = {
        'flutterApps': [
          {...demoApp, 'autoLaunch': false},
        ],
      };
      final runner = await openFresh();

      await until(() => runner.calls.contains('launchFlutterApp'));
    });

    test('Full Restart stops it and starts a new one', () async {
      final first = await openFresh();

      await process.restart();

      expect(first.calls, contains('stop'));
      expect(launches, 2);
      expect(process.state, ProcessState.running);
      expect(process.isRestarting, isFalse);
    });
  });

  group('the preview', () {
    test('loads the URL the runner publishes, then waits for the page',
        () async {
      final runner = await projectWithRunner(
        snapshot: {
          'flutterApps': [demoApp],
          'launchingFlutterApps': ['demo'],
        },
      );
      await open(runner);
      expect(process.previewReady, isFalse);
      expect(process.phase, PreviewPhase.loadingApp);

      runner.emit({
        'event': 'flutterAppState',
        'appId': 'demo',
        'running': true,
        'launching': false,
        'url': 'http://localhost:51234',
      });
      await until(() => process.previewReady);

      expect(process.previewUrl, Uri.parse('http://localhost:51234'));
      expect(process.phase, PreviewPhase.connecting);

      process.markPreviewLive();
      expect(process.phase, PreviewPhase.ready);
      expect(process.projectIsReady, isTrue);
    });

    test('a progress update without a URL keeps the last one', () async {
      final runner = await projectWithRunner(
        snapshot: {
          'flutterApps': [demoApp],
          'runningFlutterApps': ['demo'],
          'flutterAppUrls': {'demo': 'http://localhost:51234'},
        },
      );
      await open(runner);
      process.markPreviewLive();

      runner.emit({
        'event': 'flutterAppState',
        'appId': 'demo',
        'running': true,
        'launching': false,
        'launchStage': 'Performing hot restart...',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(process.previewUrl, Uri.parse('http://localhost:51234'));
      expect(process.phase, PreviewPhase.ready);
    });

    test('an app that is not auto-launched is launched for the preview',
        () async {
      final runner = await projectWithRunner(
        snapshot: {
          'flutterApps': [
            {...demoApp, 'autoLaunch': false},
          ],
        },
      );

      await open(runner);
      await until(() => runner.calls.contains('launchFlutterApp'));
    });
  });

  group('runner stages', () {
    test('starting, then running, as the runner reports it', () async {
      final runner = await projectWithRunner(stage: 'starting');
      await open(runner);
      expect(process.state, ProcessState.starting);
      expect(process.phase, PreviewPhase.waitingForServer);
      expect(process.canHotRestart, isFalse);

      runner.emit({'event': 'stage', 'stage': 'running'});
      await until(() => process.state == ProcessState.running);

      expect(process.canHotRestart, isTrue);
    });

    test('a failed build is a failure Full Restart retries', () async {
      final runner = await projectWithRunner(stage: 'degraded');
      await open(runner);

      expect(process.phase, PreviewPhase.failed);
      expect(process.error, contains('failed to build'));
      expect(process.canMigrate, isTrue);
      expect(process.canHotRestart, isFalse);

      await process.restart();

      expect(runner.calls, contains('retryStart'));
      expect(runner.calls, isNot(contains('stop')));
    });
  });

  group('actions', () {
    test('hot restart hard-reloads the preview once it is done', () async {
      final runner = await projectWithRunner(
        snapshot: {
          'flutterApps': [demoApp],
          'runningFlutterApps': ['demo'],
          'flutterAppUrls': {'demo': 'http://localhost:51234'},
        },
      );
      await open(runner);
      final before = process.previewReloadToken;

      await process.hotRestart();

      expect(runner.calls, contains('hotRestart'));
      expect(process.previewReloadToken, before + 1);
      expect(process.runningAction, isNull);
    });

    test('a refused hot restart is reported and does not reload', () async {
      final runner = await projectWithRunner();
      runner.failures['hotRestart'] = 'Compilation failed.';
      await open(runner);
      final before = process.previewReloadToken;

      await process.hotRestart();

      expect(process.failedAction, RunnerAction.hotRestart);
      expect(process.actionError, 'Compilation failed.');
      expect(process.previewReloadToken, before);
    });

    group('a preview whose app never started', () {
      Future<FakeRunner> previewing() async {
        final runner = await projectWithRunner(
          snapshot: {
            'flutterApps': [demoApp],
            'runningFlutterApps': ['demo'],
            'flutterAppUrls': {'demo': 'http://localhost:51234'},
          },
        );
        await open(runner);
        expect(process.phase, PreviewPhase.connecting);
        return runner;
      }

      test('is hot-restarted, and the reload reveals it', () async {
        final runner = await previewing();
        final before = process.previewReloadToken;

        expect(await process.recoverStalledPreview(), isTrue);

        expect(runner.calls, contains('hotRestart'));
        expect(process.previewReloadToken, before + 1);
        // Still waiting: the reload's own wait is what marks it live.
        expect(process.phase, PreviewPhase.connecting);
        expect(
          process.log.serverItems
              .whereType<RunnerLogRecord>()
              .map((r) => r.message),
          contains('The app did not start in the preview. Hot restarting it.'),
        );
      });

      test('is left to the pane when the restart is refused', () async {
        final runner = await previewing();
        runner.failures['hotRestart'] = 'Compilation failed.';
        final before = process.previewReloadToken;

        expect(await process.recoverStalledPreview(), isFalse);
        expect(process.previewReloadToken, before);
      });

      test('is not restarted once it is live', () async {
        final runner = await previewing();
        process.markPreviewLive();

        expect(await process.recoverStalledPreview(), isFalse);
        expect(runner.calls, isNot(contains('hotRestart')));
      });

      test('is not restarted before the server is running', () async {
        final runner = await projectWithRunner(
          stage: 'starting',
          snapshot: {
            'flutterApps': [demoApp],
            'runningFlutterApps': ['demo'],
            'flutterAppUrls': {'demo': 'http://localhost:51234'},
          },
        );
        await open(runner);

        expect(await process.recoverStalledPreview(), isFalse);
        expect(runner.calls, isNot(contains('hotRestart')));
      });
    });

    test('a migration refused for warnings comes back for a force', () async {
      final runner = await projectWithRunner();
      runner.replies['createMigration'] = (params) => params['force'] == true
          ? {'message': 'Created.', 'created': true}
          : {
              'message': 'Column "nickname" will be dropped.',
              'abortedForWarnings': true,
              'isError': true,
            };
      await open(runner);

      final refused = await process.createMigration();
      expect(refused?.abortedForWarnings, isTrue);
      // Not an error the toolbar should colour: it is a question.
      expect(process.failedAction, isNull);

      final forced = await process.createMigration(force: true);
      expect(forced?.created, isTrue);
    });
  });

  group('the log', () {
    test('mirrors the snapshot, then every event', () async {
      final runner = await projectWithRunner(
        snapshot: {
          'serverEntries': [
            {
              'type': 'operation',
              'label': 'Compiling server',
              'success': true,
              'durationMs': 4862,
              'completedAt': '2026-10-07T20:21:31.884122',
            },
          ],
        },
      );
      await open(runner);

      runner.emit(logEvent('Webserver listening', level: 'info'));
      await until(
        () => process.log.serverItems
            .whereType<RunnerLogRecord>()
            .any((r) => r.message == 'Webserver listening'),
      );

      final items = process.log.serverItems.whereType<RunnerOperation>();
      expect(items.single.label, 'Compiling server');
      expect(
        process.log.serverItems.whereType<RunnerLogRecord>().map((r) => r.message),
        contains('Webserver listening'),
      );
    });

    test('picks up the registration code the server logs', () async {
      final runner = await projectWithRunner();
      await open(runner);

      runner.emit(
        logEvent('Registration code for a@b.se: <48775957>'),
      );
      await until(() => process.registrationCode != null);

      expect(process.registrationCode, '48775957');

      runner.emit(logEvent('Registration code for c@d.se: <22222222>'));
      await until(() => process.registrationCode == '22222222');

      process.dismissRegistrationCode();
      expect(process.registrationCode, isNull);
    });

    test('a busy log does not rebuild everything listening to the process',
        () async {
      final runner = await projectWithRunner();
      await open(runner);
      var notifications = 0;
      process.addListener(() => notifications++);

      for (var i = 0; i < 20; i++) {
        runner.emit(logEvent('line $i'));
      }
      await until(() => process.log.serverItems.length >= 20);

      expect(notifications, 0);
    });
  });

  group('server status', () {
    test('stopped with no project', () {
      expect(process.serverStatus().kind, ServerStatusKind.stopped);
      expect(process.serverStatus().message, 'Stopped');
    });

    test('running once the app is live in the preview', () async {
      final runner = await projectWithRunner(
        snapshot: {
          'flutterApps': [demoApp],
          'runningFlutterApps': ['demo'],
          'flutterAppUrls': {'demo': 'http://localhost:51234'},
        },
      );
      await open(runner);
      expect(process.serverStatus().kind, ServerStatusKind.busy);
      expect(process.serverStatus().message, 'Loading the app');

      process.markPreviewLive();

      expect(process.serverStatus(), const ServerStatus.running());
    });

    test('names the latest operation, without the terminal dots', () async {
      final runner = await projectWithRunner(stage: 'starting');
      await open(runner);
      final started = DateTime.now().subtract(const Duration(seconds: 3));
      runner
        ..emit({
          'event': 'operationStarted',
          'id': 'a',
          'label': 'Analyzing changes',
          'startedAt': started.toIso8601String(),
        })
        ..emit({
          'event': 'operationStarted',
          'id': 'b',
          'label': 'Compiling server...',
          'startedAt': started.add(const Duration(seconds: 1)).toIso8601String(),
        });
      await until(() => process.log.activeOperations.length == 2);

      final status = process.serverStatus();
      expect(status.kind, ServerStatusKind.busy);
      expect(status.message, 'Compiling server');
    });

    test('an operation too young to show is waited out, not shown', () async {
      final runner = await projectWithRunner(
        snapshot: {
          'flutterApps': [demoApp],
          'runningFlutterApps': ['demo'],
          'flutterAppUrls': {'demo': 'http://localhost:51234'},
        },
      );
      await open(runner);
      process.markPreviewLive();
      final now = DateTime.now();
      runner.emit({
        'event': 'operationStarted',
        'id': 'scope',
        'label': 'greeting.hello',
        'startedAt': now.toIso8601String(),
      });
      await until(() => process.log.activeOperations.isNotEmpty);

      final early = process.serverStatus(now: now);
      expect(early.kind, ServerStatusKind.running);

      final later = process.serverStatus(
        now: now.add(kStatusOperationDelay),
      );
      expect(later.kind, ServerStatusKind.busy);
      expect(later.message, 'greeting.hello');
    });

    test('an open method stream never shows, however long it runs', () async {
      final runner = await projectWithRunner(
        snapshot: {
          'flutterApps': [demoApp],
          'runningFlutterApps': ['demo'],
          'flutterAppUrls': {'demo': 'http://localhost:51234'},
        },
      );
      await open(runner);
      process.markPreviewLive();
      final started = DateTime.now().subtract(const Duration(minutes: 5));
      runner.emit({
        'event': 'operationStarted',
        'id': 'stream',
        'label': 'STREAM greeting.watch',
        'startedAt': started.toIso8601String(),
      });
      await until(() => process.log.activeOperations.isNotEmpty);

      final status = process.serverStatus();
      expect(status, const ServerStatus.running());
      expect(status.settlesIn, isNull);
    });

    test('a failed build is stopped, with the reason in the detail', () async {
      final runner = await projectWithRunner(stage: 'degraded');
      await open(runner);

      final status = process.serverStatus();
      expect(status.kind, ServerStatusKind.stopped);
      expect(status.message, 'Build failed');
      expect(status.detail, contains('failed to build'));
    });

    test('the launch operation loses its first-run aside', () async {
      final runner = await projectWithRunner(stage: 'starting');
      await open(runner);
      runner.emit({
        'event': 'operationStarted',
        'id': 'launch',
        'label': 'Launching Demo app (first run may take 30-60s)',
        'startedAt': DateTime.now()
            .subtract(const Duration(seconds: 2))
            .toIso8601String(),
      });
      await until(() => process.log.activeOperations.isNotEmpty);

      expect(process.serverStatus().message, 'Launching Demo app');
    });
  });
}
