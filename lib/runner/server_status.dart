import 'package:flutter/foundation.dart';

/// What the side panel's status says about the server.
enum ServerStatusKind {
  /// Up and serving — a green dot.
  running,

  /// Not running, on purpose or not — a red square.
  stopped,

  /// Coming up, going down, or doing something — a spinner.
  busy,
}

/// The server's state in one line, under the stack card.
@immutable
class ServerStatus {
  const ServerStatus.running([this.message = 'Running'])
      : kind = ServerStatusKind.running,
        detail = null,
        settlesIn = null;

  const ServerStatus.stopped(this.message, {this.detail})
      : kind = ServerStatusKind.stopped,
        settlesIn = null;

  const ServerStatus.busy(this.message, {this.settlesIn})
      : kind = ServerStatusKind.busy,
        detail = null;

  final ServerStatusKind kind;

  /// The line shown: the state, or — while busy — the latest thing the runner
  /// is doing.
  final String message;

  /// More than fits on the line, such as the whole error. For the tooltip.
  final String? detail;

  /// When to look again although nothing has notified: an operation too young
  /// to show yet (see `kStatusOperationDelay`) becomes old enough to.
  final Duration? settlesIn;

  @override
  bool operator ==(Object other) =>
      other is ServerStatus &&
      other.kind == kind &&
      other.message == message &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(kind, message, detail);
}

/// How long an operation must run before the status shows it.
///
/// The pod reports every non-internal log scope as an operation — an endpoint
/// call included — and those last milliseconds. Shown at once, a busy server
/// would flicker a spinner on every request.
const kStatusOperationDelay = Duration(milliseconds: 400);

/// One layer of the running stack, as the side panel's stack card draws it:
/// a green light while it is up, a red one while it is down, a spinner while
/// it is on its way.
enum StackPartState { up, down, busy }

/// One row of the stack card.
@immutable
class StackPart {
  const StackPart(this.state, this.caption, {this.title, this.link});

  final StackPartState state;

  /// A word or two under the part's name: "Running", "Starting", "Build
  /// failed", or for the app, its address.
  final String caption;

  /// The part's own name, when it has one worth more than the row's generic
  /// one — the app's, "Fridgechef app" rather than "App".
  final String? title;

  /// Where the part is served, when it can be opened: the app's address,
  /// drawn as a link in place of [caption].
  final Uri? link;

  /// This part under [title], or as it is when [title] is null.
  StackPart titled(String? title) => title == null
      ? this
      : StackPart(state, caption, title: title, link: link);

  @override
  bool operator ==(Object other) =>
      other is StackPart &&
      other.state == state &&
      other.caption == caption &&
      other.title == title &&
      other.link == link;

  @override
  int get hashCode => Object.hash(state, caption, title, link);
}

/// The full stack a project runs — server, database, app — one part each.
///
/// The runner reports no state of its own for the database: the embedded
/// Postgres comes up and goes down with the server. So the database follows
/// the server, except when App Studio has found the database itself damaged,
/// where it alone says why.
@immutable
class StackStatus {
  const StackStatus({
    required this.server,
    required this.database,
    required this.app,
  });

  /// Everything down, with the same [caption] on each part.
  StackStatus.allDown(String caption)
      : server = StackPart(StackPartState.down, caption),
        database = StackPart(StackPartState.down, caption),
        app = StackPart(StackPartState.down, caption);

  /// Everything on its way up or down, with the same [caption] on each part.
  StackStatus.allBusy(String caption)
      : server = StackPart(StackPartState.busy, caption),
        database = StackPart(StackPartState.busy, caption),
        app = StackPart(StackPartState.busy, caption);

  final StackPart server;
  final StackPart database;
  final StackPart app;

  @override
  bool operator ==(Object other) =>
      other is StackStatus &&
      other.server == server &&
      other.database == database &&
      other.app == app;

  @override
  int get hashCode => Object.hash(server, database, app);
}

/// Everything the panel's status needs. `ServerpodProcessController`
/// provides one; Widgetbook fakes it.
abstract interface class ServerStatusView implements Listenable {
  /// What the server is doing, in one line.
  ServerStatus get serverStatus;

  /// The same moment, part by part.
  StackStatus get stackStatus;
}
