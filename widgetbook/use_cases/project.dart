import 'package:appstudio/cloud/cloud_publish.dart';
import 'package:appstudio/preview/preview_device.dart';
import 'package:appstudio/preview/preview_phase.dart';
import 'package:appstudio/preview/registration_code_toast.dart';
import 'package:appstudio/process/database_repair_view.dart';
import 'package:appstudio/toolchain/tool_status.dart';
import 'package:appstudio/runner/runner_actions_view.dart';
import 'package:appstudio/runner/server_status.dart';
import 'package:appstudio/ui/hot_restart_button.dart';
import 'package:appstudio/ui/panel/stack_status_card.dart';
import 'package:appstudio/ui/server_log/log_view_controller.dart';
import 'package:appstudio/ui/migration_commands.dart';
import 'package:appstudio/ui/server_log/server_log_view.dart';
import 'package:appstudio/ui/project_started_dialog.dart';
import 'package:appstudio/ui/project_startup_dialog.dart';
import 'package:appstudio/ui/publish_to_cloud_button.dart';
import 'package:appstudio/ui/reset_database_dialog.dart';
import 'package:flutter/widgets.dart';
import 'package:widgetbook/widgetbook.dart';

import '../fakes/cloud.dart';
import '../fakes/project.dart';
import '../fakes/runner.dart';
import '../fakes/tools.dart';
import '../host.dart';
import '../studio_window.dart';

/// Flutter is missing, so the toolbar's warning badge shows.
final _missingFlutterInventory = ToolchainInventory(
  manifest: previewManifest,
  tools: {
    ...completeInventory.tools,
    ToolId.flutter: ToolStatus(
      spec: previewManifest[ToolId.flutter]!,
      candidates: const [],
      action: ToolAction.install,
    ),
  },
);

/// One dialog, over an open project.
Widget _overStudio(
  Widget dialog, {
  PreviewPhase phase = PreviewPhase.ready,
}) =>
    overStudio(dialog, window: StudioWindowMock(phase: phase));

final projectFolder = WidgetbookFolder(
  name: 'Open project',
  children: [
    WidgetbookComponent(
      name: 'Studio window',
      useCases: [
        // The arrangements: where the panel goes, with the logs closed and
        // open.
        for (final (name, view) in [
          ('Phone', PreviewView.phonePortrait),
          (
            'Phone, landscape',
            const PreviewView(
              PreviewDevice.phone,
              PreviewOrientation.landscape,
            ),
          ),
          (
            'Tablet',
            const PreviewView(
              PreviewDevice.tablet,
              PreviewOrientation.portrait,
            ),
          ),
          (
            'Tablet, landscape',
            const PreviewView(
              PreviewDevice.tablet,
              PreviewOrientation.landscape,
            ),
          ),
          ('Desktop', PreviewView.desktop),
        ])
          for (final (suffix, logsOpen, collapsed) in [
            ('', false, false),
            (', logs open', true, false),
            (', panel minimized', false, true),
          ])
            WidgetbookUseCase(
              name: '$name$suffix',
              builder: (_) => studio(
                StudioWindowMock(
                  view: view,
                  logsOpen: logsOpen,
                  panelCollapsed: collapsed,
                ),
              ),
            ),
        for (final (name, phase) in [
          ('Fetching packages', PreviewPhase.fetchingDependencies),
          ('Booting Serverpod', PreviewPhase.startingServerpod),
          ('Loading the app', PreviewPhase.loadingApp),
          ('Running', PreviewPhase.ready),
          ('Stopped', PreviewPhase.idle),
        ])
          WidgetbookUseCase(
            name: name,
            builder: (_) => studio(StudioWindowMock(phase: phase)),
          ),
        WidgetbookUseCase(
          name: 'Launching the app',
          builder: (_) => studio(
            const StudioWindowMock(phase: PreviewPhase.connecting),
          ),
        ),
        WidgetbookUseCase(
          name: 'Project failed to build',
          builder: (_) => studio(
            const StudioWindowMock(
              phase: PreviewPhase.failed,
              errorMessage: 'The project failed to build, so the server is '
                  'not running. The server log has the errors — it starts '
                  'again as soon as the project builds.',
            ),
          ),
        ),
        WidgetbookUseCase(
          name: 'Database damaged',
          builder: (_) => studio(
            StudioWindowMock(
              phase: PreviewPhase.failed,
              status: const ServerStatus.stopped(
                'Database error',
                detail: kDatabaseDamagedExplanation,
              ),
              process: FakeFullRestart(isStopped: true),
              database: FakeDatabaseRepair(databaseIsDamaged: true),
            ),
          ),
        ),
        WidgetbookUseCase(
          name: 'App log tab',
          builder: (_) => studio(
            const StudioWindowMock(
              logsOpen: true,
              logTab: LogTab(AppLogSource(sampleAppId)),
            ),
          ),
        ),
        WidgetbookUseCase(
          name: 'Hot restarting',
          builder: (_) => studio(
            StudioWindowMock(
              actions: FakeRunnerActions(
                runningAction: RunnerAction.hotRestart,
              ),
            ),
          ),
        ),
        WidgetbookUseCase(
          name: 'Registration code',
          builder: (_) => studio(
            const StudioWindowMock(registrationCode: '842 117'),
          ),
        ),
        WidgetbookUseCase(
          name: 'Restarting',
          builder: (_) => studio(
            StudioWindowMock(
              phase: PreviewPhase.startingServerpod,
              process: FakeFullRestart(isTransitioning: true),
            ),
          ),
        ),
        WidgetbookUseCase(
          name: 'A tool went missing',
          builder: (_) => studio(
            StudioWindowMock(
              tools: FakeToolsView(inventory: _missingFlutterInventory),
            ),
          ),
        ),
        WidgetbookUseCase(
          name: 'No external editor',
          builder: (_) => studio(
            StudioWindowMock(editors: FakeExternalEditors()),
          ),
        ),
      ],
    ),
    WidgetbookComponent(
      name: 'Starting your project',
      useCases: [
        WidgetbookUseCase(
          name: 'Default',
          builder: (_) => _overStudio(
            phase: PreviewPhase.startingServerpod,
            ProjectStartupDialog(process: FakeProjectReady()),
          ),
        ),
      ],
    ),
    WidgetbookComponent(
      name: 'Your project has started',
      useCases: [
        WidgetbookUseCase(
          name: 'Cursor',
          builder: (_) =>
              _overStudio(const ProjectStartedDialog(editor: cursorEditor)),
        ),
        WidgetbookUseCase(
          name: 'Claude Code',
          builder: (_) =>
              _overStudio(const ProjectStartedDialog(editor: claudeEditor)),
        ),
        WidgetbookUseCase(
          name: 'No editor App Studio can open',
          builder: (_) =>
              _overStudio(const ProjectStartedDialog(editor: null)),
        ),
      ],
    ),
    WidgetbookComponent(
      name: 'Server log',
      useCases: [
        for (final (name, log) in [
          ('Running', sampleRunnerLog()),
          ('With an error', sampleRunnerLog(failure: true)),
          ('Launching the app', sampleRunnerLog(launching: true)),
          ('Empty', sampleRunnerLog(empty: true)),
        ])
          WidgetbookUseCase(
            name: name,
            builder: (_) => ComponentCanvas(
              width: 640,
              height: 520,
              child: ServerLogView(
                log: log,
                view: LogViewController(),
                source: const ServerLogSource(),
                emptyMessage: 'Waiting for the server to start…',
              ),
            ),
          ),
      ],
    ),
    WidgetbookComponent(
      name: 'Create the migration anyway?',
      useCases: [
        WidgetbookUseCase(
          name: 'Default',
          builder: (_) => _overStudio(
            ForceMigrationDialog(
              kind: 'migration',
              message: refusedMigration.message,
            ),
          ),
        ),
      ],
    ),
    WidgetbookComponent(
      name: 'Reset the local database?',
      useCases: [
        WidgetbookUseCase(
          name: 'Default',
          builder: (_) => _overStudio(
            const ResetDatabaseDialog(),
            phase: PreviewPhase.failed,
          ),
        ),
      ],
    ),
    WidgetbookComponent(
      name: 'Hot restart',
      useCases: [
        for (final (name, actions) in [
          ('Ready', FakeRunnerActions()),
          ('Server not running', FakeRunnerActions(canHotRestart: false)),
          (
            'Hot restarting',
            FakeRunnerActions(runningAction: RunnerAction.hotRestart),
          ),
          (
            'Hot restart failed',
            FakeRunnerActions(
              failedAction: RunnerAction.hotRestart,
              actionError: 'Compilation failed.',
            ),
          ),
        ])
          WidgetbookUseCase(
            name: name,
            builder: (_) => ComponentCanvas(
              width: null,
              child: HotRestartButton(actions: actions),
            ),
          ),
      ],
    ),
    WidgetbookComponent(
      name: 'Publish to Cloud',
      useCases: [
        for (final (name, run) in <(String, FakeCloudPublishRun Function())>[
          ('Running', FakeCloudPublishRun.running),
          (
            'Stopping',
            () => FakeCloudPublishRun(phase: CloudPublishPhase.cancelling),
          ),
          ('Done', FakeCloudPublishRun.succeeded),
          (
            'Done, no project id found',
            () => FakeCloudPublishRun(phase: CloudPublishPhase.succeeded),
          ),
          ('Failed', FakeCloudPublishRun.failed),
          ('Could not start', FakeCloudPublishRun.couldNotStart),
          ('Cancelled', FakeCloudPublishRun.cancelled),
        ])
          WidgetbookUseCase(
            name: name,
            builder: (_) => _overStudio(PublishToCloudDialog(run: run())),
          ),
        WidgetbookUseCase(
          name: 'Stop publishing?',
          builder: (_) => _overStudio(const CancelPublishDialog()),
        ),
      ],
    ),
    WidgetbookComponent(
      name: 'Registration code toast',
      useCases: [
        WidgetbookUseCase(
          name: 'Default',
          builder: (_) => ComponentCanvas(
            width: null,
            child: RegistrationCodeToast(code: '842 117', onDismiss: () {}),
          ),
        ),
      ],
    ),
    WidgetbookComponent(
      name: 'Full stack status',
      useCases: [
        for (final (name, status) in [
          ('Running', const ServerStatus.running()),
          ('Starting', const ServerStatus.busy('Compiling server')),
          ('Stopped', const ServerStatus.stopped('Stopped')),
          (
            'Failed',
            const ServerStatus.stopped(
              'Build failed',
              detail: 'The project failed to build.',
            ),
          ),
        ])
          WidgetbookUseCase(
            name: name,
            builder: (_) => ComponentCanvas(
              width: 360,
              child: StackStatusCard(
                status: FakeServerStatus(status),
                process: FakeFullRestart(
                  isStopped: status.kind == ServerStatusKind.stopped,
                ),
                database: FakeDatabaseRepair(),
                onViewLogs: () {},
              ),
            ),
          ),
        WidgetbookUseCase(
          name: 'Launching the app',
          builder: (_) => ComponentCanvas(
            width: 360,
            child: StackStatusCard(
              status: FakeServerStatus(
                const ServerStatus.busy('Launching demo_flutter'),
                stack: const StackStatus(
                  server: StackPart(StackPartState.up, 'Running'),
                  database: StackPart(StackPartState.up, 'Running'),
                  app: StackPart(
                    StackPartState.busy,
                    'Launching',
                    title: 'Demo app',
                  ),
                ),
              ),
              process: FakeFullRestart(),
              database: FakeDatabaseRepair(),
              onViewLogs: () {},
            ),
          ),
        ),
        WidgetbookUseCase(
          name: 'Database damaged',
          builder: (_) => ComponentCanvas(
            width: 360,
            child: StackStatusCard(
              status: FakeServerStatus(
                const ServerStatus.stopped(
                  'Database error',
                  detail: kDatabaseDamagedExplanation,
                ),
                stack: const StackStatus(
                  server: StackPart(StackPartState.down, 'Stopped'),
                  database: StackPart(StackPartState.down, 'Damaged'),
                  app: StackPart(StackPartState.down, 'Stopped'),
                ),
              ),
              process: FakeFullRestart(isStopped: true),
              database: FakeDatabaseRepair(databaseIsDamaged: true),
              onViewLogs: () {},
            ),
          ),
        ),
      ],
    ),
  ],
);
