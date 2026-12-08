import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../../agent/agent_controller.dart';
import '../../feature_flags.dart';
import '../../process/serverpod_process.dart';
import '../../runner/runner_log.dart';
import '../agent/agent_pane.dart';
import '../server_log/log_view_controller.dart';
import '../server_log/server_log_view.dart';

/// One tab per log: the agent when it is on, the server, then each Flutter
/// app the runner knows about.
List<UnaSegment<LeftPaneTab>> logPanelTabs(
  RunnerLog log, {
  bool agent = kOpenCodeAgentEnabled,
}) => [
  if (agent) const UnaSegment(value: LeftPaneTab.agent, label: Text('Agent')),
  const UnaSegment(value: LeftPaneTab.server, label: Text('Server')),
  for (final app in log.apps)
    UnaSegment(value: LogTab(AppLogSource(app.id)), label: Text(app.name)),
];

/// The logs inside the side panel, for the running project: [LogPanelView]
/// over the process's log, saying what an empty log means at the moment —
/// and the agent, when it is switched on.
class LogPanel extends StatelessWidget {
  const LogPanel({
    super.key,
    required this.agent,
    required this.process,
    required this.view,
  });

  final AgentController agent;
  final ServerpodProcessController process;

  /// The selected tab and the level filter, shared with the Logs menu.
  final LogViewController view;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: process,
      builder: (context, _) => LogPanelView(
        log: process.log,
        view: view,
        emptyMessage: switch (process.state) {
          ProcessState.starting => 'Waiting for the server to start…',
          ProcessState.idle => 'The server is not running.',
          _ => null,
        },
        agent: kOpenCodeAgentEnabled
            ? AgentPane(controller: agent, process: process)
            : null,
      ),
    );
  }
}

/// A tab per log over the log itself. Needs no controller, so Widgetbook
/// shows the real thing.
class LogPanelView extends StatelessWidget {
  const LogPanelView({
    super.key,
    required this.log,
    required this.view,
    this.emptyMessage,
    this.agent,
  });

  final RunnerLog log;
  final LogViewController view;

  /// Shown while the log has nothing in it.
  final String? emptyMessage;

  /// The Agent tab's content; no Agent tab without it.
  final Widget? agent;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([log, view]),
      builder: (context, _) {
        final tabs = logPanelTabs(log, agent: agent != null);
        // An app the runner dropped takes its tab with it.
        final selected = tabs.any((tab) => tab.value == view.tab)
            ? view.tab
            : LeftPaneTab.server;
        final source = switch (selected) {
          LogTab(:final source) => source,
          AgentTab() => const ServerLogSource(),
        };
        final logView = ServerLogView(
          log: log,
          source: source,
          view: view,
          emptyMessage: emptyMessage,
        );
        final agentPane = agent;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsetsDirectional.symmetric(
                horizontal: theme.layoutTheme.gap(GapSize.md),
                vertical: theme.layoutTheme.gap(GapSize.sm),
              ),
              child: tabs.length > 1
                  // A project with several apps can outgrow the column.
                  ? SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: UnaSegmentedControl<LeftPaneTab>(
                        segments: tabs,
                        value: selected,
                        onChanged: (tab) => view.tab = tab,
                      ),
                    )
                  : Text(
                      'Server log',
                      style: theme.textTheme.small.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
            const UnaDivider(margin: EdgeInsets.zero),
            Expanded(
              // The stack keeps the agent's scroll position across a switch.
              child: agentPane == null
                  ? logView
                  : IndexedStack(
                      index: selected is AgentTab ? 0 : 1,
                      sizing: StackFit.expand,
                      children: [agentPane, logView],
                    ),
            ),
          ],
        );
      },
    );
  }
}
