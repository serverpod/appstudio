import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:shimmer/shimmer.dart';
import 'package:una/una.dart';

import '../../agent/agent_controller.dart';
import '../../agent/agent_transcript.dart';
import '../../process/serverpod_process.dart';
import '../../theme/app_theme.dart';

class AgentPane extends StatefulWidget {
  const AgentPane({super.key, required this.controller, required this.process});

  final AgentController controller;
  final ServerpodProcessController process;

  @override
  State<AgentPane> createState() => _AgentPaneState();
}

class _AgentPaneState extends State<AgentPane> {
  final _scrollController = ScrollController();
  final _inputController = TextEditingController();
  final _inputFocus = FocusNode();
  bool _stickToBottom = true;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onController);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
  }

  @override
  void didUpdateWidget(covariant AgentPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
      _stickToBottom = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _inputController.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    _stickToBottom = pos.pixels >= pos.maxScrollExtent - 48;
  }

  void _scrollToBottom() {
    if (!_stickToBottom || !_scrollController.hasClients) return;
    _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
  }

  void _onController() {
    setState(() {});
    if (_stickToBottom) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    }
  }

  void _send() {
    final text = _inputController.text;
    if (text.trim().isEmpty) return;
    widget.controller.send(text);
    _inputController.clear();
    _stickToBottom = true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final c = widget.controller;
    final serverUp = widget.process.previewReady;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: _buildBody(context, scheme, theme, c, widget.process)),
        if (serverUp)
          DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.background,
              border: Border(top: paneBorderSide(scheme.border)),
            ),
            child: _Composer(
              agent: c,
              controller: _inputController,
              focusNode: _inputFocus,
              onSend: c.canSend ? _send : null,
              onStop: c.isBusy ? () => c.abort() : null,
            ),
          ),
      ],
    );
  }

  Widget _buildBody(
    BuildContext context,
    UnaColorScheme scheme,
    UnaThemeData theme,
    AgentController c,
    ServerpodProcessController process,
  ) {
    if (!c.projectSession.hasProject) {
      return _EmptyHint(
        icon: PhosphorIconsRegular.folderOpen,
        title: 'Open a project',
        subtitle:
            'The agent works inside the currently open Serverpod project.',
      );
    }

    if (!process.previewReady) {
      final starting = switch (process.state) {
        ProcessState.starting ||
        ProcessState.stopping ||
        ProcessState.running => true,
        ProcessState.idle => false,
      };
      return _GateMessage(
        text: starting ? 'Serverpod is starting' : 'Serverpod is not running',
      );
    }

    if (c.connection == AgentConnectionState.error) {
      return _EmptyHint(
        icon: PhosphorIconsRegular.warningCircle,
        title: 'Agent unavailable',
        subtitle: c.error ?? c.statusMessage ?? 'Something went wrong.',
      );
    }

    if (!c.hasProviders && c.messages.isEmpty) {
      return _AgentIdleArt(caption: _agentCaption(c));
    }

    if (c.messages.isEmpty) {
      return _AgentIdleArt(caption: _agentCaption(c));
    }

    // Permission and question cards are attached inline to the message that
    // triggered them, so the list only walks messages here.
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
      itemCount: c.messages.length + (_showTrailingThinking(c) ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= c.messages.length) {
          return _ThinkingStatus(label: _thinkingLabel(c));
        }
        final message = c.messages[index];
        if (_isVisuallyEmptyAssistant(message)) {
          return c.isBusy
              ? _ThinkingStatus(label: _thinkingLabel(c))
              : const SizedBox.shrink();
        }
        return _MessageBubble(
          message: message,
          onPermission: (part, reply) =>
              c.respondPermission(part: part, reply: reply),
          onAnswer: (part, answers) =>
              c.answerQuestion(part: part, answers: answers),
          onSkipQuestion: c.rejectQuestion,
        );
      },
    );
  }

  bool _showTrailingThinking(AgentController c) {
    if (!c.isBusy || c.messages.isEmpty) return false;
    final last = c.messages.last;
    return last.role == AgentMessageRole.user;
  }

  bool _isVisuallyEmptyAssistant(AgentChatMessage message) {
    if (message.role != AgentMessageRole.assistant) return false;
    for (final part in message.parts) {
      if (part is AgentTextPart && part.text.trim().isNotEmpty) return false;
      if (part is AgentReasoningPart && part.text.trim().isNotEmpty) {
        return false;
      }
      if (part is AgentToolPart && !part.hidden) return false;
      if (part is AgentPermissionPart) return false;
      if (part is AgentQuestionPart) return false;
      if (part is AgentErrorPart) return false;
    }
    return true;
  }

  String _thinkingLabel(AgentController c) {
    return switch (c.mode) {
      AgentChatMode.plan => 'Planning next moves',
      AgentChatMode.agent => 'Thinking',
    };
  }

  String _agentCaption(AgentController c) {
    return switch (c.connection) {
      AgentConnectionState.starting => 'Starting agent',
      AgentConnectionState.ready ||
      AgentConnectionState.busy => 'Ready when you are',
      AgentConnectionState.idle ||
      AgentConnectionState.error => 'Starting agent',
    };
  }
}

class _GateMessage extends StatelessWidget {
  const _GateMessage({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          text,
          style: theme.textTheme.muted,
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}

class _AgentIdleArt extends StatelessWidget {
  const _AgentIdleArt({required this.caption});

  final String caption;

  static const _asset = 'assets/robot.webp';

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final artSize = ((constraints.maxWidth * 0.45).clamp(96.0, 220.0)) / 2;
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: artSize,
                  height: artSize,
                  child: Image.asset(
                    _asset,
                    fit: BoxFit.contain,
                    alignment: Alignment.center,
                    filterQuality: FilterQuality.medium,
                    gaplessPlayback: true,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  caption,
                  style: theme.textTheme.muted,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PhosphorIcon(icon, size: 28, color: scheme.mutedForeground),
            const SizedBox(height: 12),
            Text(
              title,
              style: theme.textTheme.p.semibold,
              textAlign: TextAlign.center,
            ),
            if (subtitle.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                subtitle,
                style: theme.textTheme.muted,
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ThinkingStatus extends StatelessWidget {
  const _ThinkingStatus({required this.label});

  final String label;

  /// Matches assistant bubble text inset: 1px border + 12px padding.
  static const _bubbleTextInset = 1.0 + 12.0;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final style = theme.textTheme.small.copyWith(
      fontSize: 13,
      color: scheme.mutedForeground,
      height: 1.4,
    );

    return Padding(
      padding: const EdgeInsets.only(
        left: _bubbleTextInset,
        bottom: 12,
        top: 2,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Shimmer.fromColors(
          baseColor: scheme.mutedForeground.withValues(alpha: 0.45),
          highlightColor: scheme.foreground.withValues(alpha: 0.85),
          period: const Duration(milliseconds: 1400),
          child: Text(label, style: style),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.onPermission,
    required this.onAnswer,
    required this.onSkipQuestion,
  });

  final AgentChatMessage message;
  final void Function(AgentPermissionPart part, AgentPermissionReply reply)
  onPermission;
  final void Function(AgentQuestionPart part, List<List<String>> answers)
  onAnswer;
  final void Function(AgentQuestionPart part) onSkipQuestion;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final isUser = message.role == AgentMessageRole.user;
    final bodyStyle = theme.textTheme.small.copyWith(
      fontSize: 13,
      color: scheme.foreground,
      height: 1.4,
    );
    final codeStyle = theme.textTheme.small.copyWith(
      fontFamily: kMonoFont,
      fontSize: 12,
      height: 1.55,
      backgroundColor: scheme.muted,
      color: scheme.foreground,
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Align(
        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.92,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: isUser ? scheme.muted : scheme.background,
              borderRadius: theme.radii.lg,
              border: isUser
                  ? null
                  : Border.all(color: scheme.border.withValues(alpha: 0.6)),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final part in message.parts) ...[
                    if (part is AgentTextPart && part.text.trim().isNotEmpty)
                      isUser
                          ? Text(part.text, style: bodyStyle)
                          : MarkdownBody(
                              data: part.text,
                              selectable: true,
                              styleSheet: MarkdownStyleSheet(
                                p: bodyStyle,
                                code: codeStyle,
                                codeblockPadding: const EdgeInsets.fromLTRB(
                                  12,
                                  10,
                                  12,
                                  10,
                                ),
                                codeblockDecoration: BoxDecoration(
                                  color: scheme.muted,
                                  borderRadius: theme.radii.sm,
                                ),
                                a: bodyStyle.copyWith(color: scheme.tint),
                                listBullet: bodyStyle,
                                h1: bodyStyle.copyWith(fontSize: 15).semibold,
                                h2: bodyStyle.copyWith(fontSize: 14).semibold,
                                h3: bodyStyle.semibold,
                              ),
                            )
                    else if (part is AgentReasoningPart &&
                        part.text.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: _ReasoningBlock(part: part),
                      )
                    else if (part is AgentToolPart && !part.hidden)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 2),
                        child: _ToolRow(part: part),
                      )
                    else if (part is AgentPermissionPart)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: _PermissionCard(
                          part: part,
                          onReply: (reply) => onPermission(part, reply),
                        ),
                      )
                    else if (part is AgentQuestionPart)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: _QuestionCard(
                          key: ValueKey(part.id),
                          part: part,
                          onSubmit: (answers) => onAnswer(part, answers),
                          onSkip: () => onSkipQuestion(part),
                        ),
                      )
                    else if (part is AgentErrorPart)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          part.message,
                          style: theme.textTheme.small.copyWith(
                            fontSize: 13,
                            color: scheme.destructive,
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolRow extends StatefulWidget {
  const _ToolRow({required this.part});

  final AgentToolPart part;

  @override
  State<_ToolRow> createState() => _ToolRowState();
}

class _ToolRowState extends State<_ToolRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final part = widget.part;
    // Null while the tool runs: a spinner stands in for the icon.
    final IconData? statusIcon = switch (part.status) {
      AgentToolStatus.pending || AgentToolStatus.running => null,
      AgentToolStatus.completed => PhosphorIconsRegular.checkCircle,
      AgentToolStatus.error => PhosphorIconsRegular.xCircle,
    };
    final statusColor = switch (part.status) {
      AgentToolStatus.pending || AgentToolStatus.running => scheme.tint,
      AgentToolStatus.completed => scheme.success,
      AgentToolStatus.error => scheme.destructive,
    };

    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.muted,
        borderRadius: theme.radii.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    if (statusIcon == null)
                      UnaSpinner(size: 14, color: statusColor)
                    else
                      PhosphorIcon(statusIcon, size: 14, color: statusColor),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        part.title?.isNotEmpty == true
                            ? part.title!
                            : part.tool,
                        style: theme.textTheme.small
                            .copyWith(
                              fontSize: 12,
                              fontFamily: kMonoFont,
                              height: 1.35,
                            )
                            .medium,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    PhosphorIcon(
                      _expanded
                          ? PhosphorIconsRegular.caretDown
                          : PhosphorIconsRegular.caretRight,
                      size: 14,
                      color: scheme.mutedForeground,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_expanded) ...[
            const UnaDivider(margin: EdgeInsets.zero),
            Padding(
              padding: const EdgeInsets.all(10),
              child: UnaSelectionArea(
                child: Text(
                  [
                    if (part.input != null && part.input!.isNotEmpty)
                      'Input:\n${part.input}',
                    if (part.output != null && part.output!.isNotEmpty)
                      'Output:\n${part.output}',
                    if (part.error != null && part.error!.isNotEmpty)
                      'Error:\n${part.error}',
                  ].where((e) => e.isNotEmpty).join('\n\n'),
                  style: theme.textTheme.small.copyWith(
                    fontFamily: kMonoFont,
                    fontSize: 11,
                    height: 1.55,
                    color: scheme.mutedForeground,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Collapsed model reasoning, so it never reads as part of the answer.
class _ReasoningBlock extends StatefulWidget {
  const _ReasoningBlock({required this.part});

  final AgentReasoningPart part;

  @override
  State<_ReasoningBlock> createState() => _ReasoningBlockState();
}

class _ReasoningBlockState extends State<_ReasoningBlock> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final labelStyle = theme.textTheme.small.copyWith(
      fontSize: 12,
      color: scheme.mutedForeground,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PhosphorIcon(
                    PhosphorIconsRegular.brain,
                    size: 13,
                    color: scheme.mutedForeground,
                  ),
                  const SizedBox(width: 6),
                  Text('Thinking', style: labelStyle),
                  const SizedBox(width: 2),
                  PhosphorIcon(
                    _expanded
                        ? PhosphorIconsRegular.caretDown
                        : PhosphorIconsRegular.caretRight,
                    size: 13,
                    color: scheme.mutedForeground,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.only(left: 19, bottom: 4),
            child: UnaSelectionArea(
              child: Text(
                widget.part.text.trim(),
                style: theme.textTheme.small.copyWith(
                  fontSize: 12,
                  height: 1.45,
                  color: scheme.mutedForeground,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _PermissionCard extends StatelessWidget {
  const _PermissionCard({required this.part, required this.onReply});

  final AgentPermissionPart part;
  final ValueChanged<AgentPermissionReply> onReply;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final busy = part.submitting;

    return _RequestCard(
      accent: scheme.warning,
      icon: PhosphorIconsRegular.shieldWarning,
      title: part.title,
      children: [
        if (part.details.isNotEmpty) ...[
          const SizedBox(height: 6),
          UnaSelectionArea(
            child: Text(
              part.details.join('\n'),
              style: theme.textTheme.small.copyWith(
                fontFamily: kMonoFont,
                fontSize: 11,
                height: 1.5,
                color: scheme.mutedForeground,
              ),
            ),
          ),
        ],
        if (part.resolved) ...[
          const SizedBox(height: 8),
          Text(
            switch (part.reply) {
              AgentPermissionReply.reject => 'Denied',
              AgentPermissionReply.always => 'Allowed — always',
              AgentPermissionReply.once => 'Allowed',
              null => 'Answered',
            },
            style: theme.textTheme.small.copyWith(
              fontSize: 12,
              color: scheme.mutedForeground,
            ),
          ),
        ] else ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              UnaButton.outline(
                size: UnaButtonSize.sm,
                onPressed: busy
                    ? null
                    : () => onReply(AgentPermissionReply.reject),
                child: const Text('Deny'),
              ),
              if (part.canRemember)
                UnaButton.outline(
                  size: UnaButtonSize.sm,
                  onPressed: busy
                      ? null
                      : () => onReply(AgentPermissionReply.always),
                  child: const Text('Always allow'),
                ),
              UnaButton(
                size: UnaButtonSize.sm,
                onPressed: busy
                    ? null
                    : () => onReply(AgentPermissionReply.once),
                child: const Text('Allow'),
              ),
            ],
          ),
        ],
        if (part.error != null) ...[
          const SizedBox(height: 8),
          Text(
            part.error!,
            style: theme.textTheme.small.copyWith(
              fontSize: 12,
              color: scheme.destructive,
            ),
          ),
        ],
      ],
    );
  }
}

class _QuestionCard extends StatefulWidget {
  const _QuestionCard({
    super.key,
    required this.part,
    required this.onSubmit,
    required this.onSkip,
  });

  final AgentQuestionPart part;
  final ValueChanged<List<List<String>>> onSubmit;
  final VoidCallback onSkip;

  @override
  State<_QuestionCard> createState() => _QuestionCardState();
}

class _QuestionCardState extends State<_QuestionCard> {
  /// Selected option labels per question index.
  late final List<Set<String>> _selected;

  /// Free-text answers per question index, when the question allows them.
  late final List<TextEditingController> _custom;
  late final List<bool> _customOpen;

  @override
  void initState() {
    super.initState();
    final count = widget.part.questions.length;
    _selected = List.generate(count, (_) => <String>{});
    _custom = List.generate(count, (_) => TextEditingController());
    _customOpen = List.filled(count, false);
  }

  @override
  void dispose() {
    for (final c in _custom) {
      c.dispose();
    }
    super.dispose();
  }

  List<String> _answerFor(int index) {
    final answer = <String>[..._selected[index]];
    if (_customOpen[index]) {
      final text = _custom[index].text.trim();
      if (text.isNotEmpty) answer.add(text);
    }
    return answer;
  }

  bool get _complete {
    for (var i = 0; i < widget.part.questions.length; i++) {
      if (_answerFor(i).isEmpty) return false;
    }
    return true;
  }

  void _toggle(int index, String label) {
    final question = widget.part.questions[index];
    setState(() {
      if (question.multiple) {
        if (!_selected[index].remove(label)) _selected[index].add(label);
      } else {
        _selected[index]
          ..clear()
          ..add(label);
        _customOpen[index] = false;
      }
    });
  }

  void _openCustom(int index) {
    final question = widget.part.questions[index];
    setState(() {
      _customOpen[index] = !_customOpen[index];
      if (_customOpen[index] && !question.multiple) _selected[index].clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final part = widget.part;
    final busy = part.submitting;

    if (part.resolved) {
      return _RequestCard(
        accent: scheme.border,
        icon: PhosphorIconsRegular.chatCircleText,
        title: part.questions.first.question,
        children: [
          const SizedBox(height: 6),
          Text(
            part.rejected
                ? 'Skipped'
                : (part.answers ?? const <List<String>>[])
                      .map((a) => a.join(', '))
                      .where((a) => a.isNotEmpty)
                      .join(' · '),
            style: theme.textTheme.small.copyWith(
              fontSize: 12,
              color: scheme.mutedForeground,
            ),
          ),
        ],
      );
    }

    return _RequestCard(
      accent: scheme.primary,
      icon: PhosphorIconsRegular.chatCircleText,
      title:
          part.questions.length == 1 && part.questions.first.header.isNotEmpty
          ? part.questions.first.header
          : 'A question for you',
      children: [
        for (var i = 0; i < part.questions.length; i++) ...[
          const SizedBox(height: 8),
          if (part.questions.length > 1 &&
              part.questions[i].header.isNotEmpty) ...[
            Text(
              part.questions[i].header.toUpperCase(),
              style: theme.textTheme.small
                  .copyWith(
                    fontSize: 10,
                    letterSpacing: 0.6,
                    color: scheme.mutedForeground,
                  )
                  .semibold,
            ),
            const SizedBox(height: 4),
          ],
          Text(
            part.questions[i].question,
            style: theme.textTheme.small.copyWith(fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 8),
          for (final option in part.questions[i].options)
            _QuestionOptionTile(
              label: option.label,
              description: option.description,
              selected: _selected[i].contains(option.label),
              multiple: part.questions[i].multiple,
              onTap: busy ? null : () => _toggle(i, option.label),
            ),
          if (part.questions[i].custom) ...[
            _QuestionOptionTile(
              label: 'Something else',
              description: '',
              selected: _customOpen[i],
              multiple: part.questions[i].multiple,
              onTap: busy ? null : () => _openCustom(i),
            ),
            if (_customOpen[i])
              Padding(
                padding: const EdgeInsets.only(left: 24, top: 2, bottom: 4),
                child: UnaTextField(
                  controller: _custom[i],
                  enabled: !busy,
                  minLines: 1,
                  maxLines: 4,
                  placeholder: const Text('Type your answer'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
          ],
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            UnaButton.ghost(
              size: UnaButtonSize.sm,
              onPressed: busy ? null : widget.onSkip,
              child: const Text('Skip'),
            ),
            const Spacer(),
            UnaButton(
              size: UnaButtonSize.sm,
              onPressed: busy || !_complete
                  ? null
                  : () => widget.onSubmit([
                      for (var i = 0; i < part.questions.length; i++)
                        _answerFor(i),
                    ]),
              child: const Text('Send'),
            ),
          ],
        ),
        if (part.error != null) ...[
          const SizedBox(height: 8),
          Text(
            part.error!,
            style: theme.textTheme.small.copyWith(
              fontSize: 12,
              color: scheme.destructive,
            ),
          ),
        ],
      ],
    );
  }
}

class _QuestionOptionTile extends StatefulWidget {
  const _QuestionOptionTile({
    required this.label,
    required this.description,
    required this.selected,
    required this.multiple,
    required this.onTap,
  });

  final String label;
  final String description;
  final bool selected;
  final bool multiple;
  final VoidCallback? onTap;

  @override
  State<_QuestionOptionTile> createState() => _QuestionOptionTileState();
}

class _QuestionOptionTileState extends State<_QuestionOptionTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final selected = widget.selected;
    final icon = widget.multiple
        ? (selected
              ? PhosphorIconsRegular.checkSquare
              : PhosphorIconsRegular.square)
        : (selected
              ? PhosphorIconsRegular.radioButton
              : PhosphorIconsRegular.circle);

    return MouseRegion(
      cursor: widget.onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          margin: const EdgeInsets.only(bottom: 4),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? scheme.selection
                : (_hovered ? scheme.muted : const Color(0x00000000)),
            borderRadius: theme.radii.sm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: PhosphorIcon(
                  icon,
                  size: 14,
                  color: selected ? scheme.tint : scheme.mutedForeground,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.label,
                      style: theme.textTheme.small
                          .copyWith(fontSize: 13)
                          .medium,
                    ),
                    if (widget.description.isNotEmpty)
                      Text(
                        widget.description,
                        style: theme.textTheme.small.copyWith(
                          fontSize: 12,
                          height: 1.35,
                          color: scheme.mutedForeground,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shared chrome for the permission and question cards.
class _RequestCard extends StatelessWidget {
  const _RequestCard({
    required this.accent,
    required this.icon,
    required this.title,
    required this.children,
  });

  final Color accent;
  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.muted,
        borderRadius: theme.radii.md,
        border: Border.all(color: accent.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: PhosphorIcon(icon, size: 16, color: accent),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.small
                        .copyWith(height: 1.35)
                        .semibold,
                  ),
                ),
              ],
            ),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _Composer extends StatefulWidget {
  const _Composer({
    required this.agent,
    required this.controller,
    required this.focusNode,
    required this.onSend,
    required this.onStop,
  });

  final AgentController agent;
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback? onSend;
  final VoidCallback? onStop;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  static const _maxLines = 15;
  static const _addModelSentinel = '__add_model__';

  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _hasText = widget.controller.text.trim().isNotEmpty;
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChanged);
    super.dispose();
  }

  void _onTextChanged() {
    final next = widget.controller.text.trim().isNotEmpty;
    if (next != _hasText) setState(() => _hasText = next);
  }

  IconData _modeIcon(AgentChatMode mode) => switch (mode) {
    AgentChatMode.agent => PhosphorIconsRegular.infinity,
    AgentChatMode.plan => PhosphorIconsRegular.listChecks,
  };

  String _shortModelLabel(AgentModelOption model) {
    final slash = model.label.lastIndexOf('/');
    if (slash >= 0 && slash < model.label.length - 1) {
      return model.label.substring(slash + 1).trim();
    }
    return model.label;
  }

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final agent = widget.agent;
    final canSend = widget.onSend != null && _hasText;
    final isBusy = agent.isBusy;

    return UnaPadding.all(
      2,
      child: UnaCard(
        child: UnaColumn(
          gap: GapSize.sm,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter): () {
                  if (canSend) widget.onSend!();
                },
              },
              child: UnaTextField(
                controller: widget.controller,
                focusNode: widget.focusNode,
                enabled: agent.canSend,
                minLines: 1,
                maxLines: _maxLines,
                style: theme.textTheme.small.copyWith(height: 1.4),
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                decoration: UnaDecoration.none,
                padding: EdgeInsets.zero,
                placeholder: const Text('What do you want to build?'),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: UnaRow(
                    gap: GapSize.xs,
                    children: [
                      _ModeChip(
                        mode: agent.mode,
                        onSelect: agent.setMode,
                        modeIcon: _modeIcon,
                      ),
                      Flexible(
                        child: _ModelPicker(
                          label: agent.defaultModelLabel ?? 'Select model',
                          models: agent.availableModels,
                          selectedValue: agent.defaultModel,
                          shortLabel: _shortModelLabel,
                          onSelect: (value) {
                            if (value == _addModelSentinel) {
                              agent.openSettings();
                              return;
                            }
                            agent.setDefaultModel(value);
                          },
                          addModelValue: _addModelSentinel,
                        ),
                      ),
                    ],
                  ),
                ),
                if (isBusy)
                  UnaIconButton.destructive(
                    size: UnaButtonSize.sm,
                    icon: const PhosphorIcon(PhosphorIconsFill.stop),
                    semanticLabel: 'Stop',
                    tooltip: 'Stop',
                    onPressed: widget.onStop,
                  )
                else
                  UnaIconButton(
                    size: UnaButtonSize.sm,
                    icon: const PhosphorIcon(PhosphorIconsRegular.arrowUp),
                    semanticLabel: 'Send',
                    tooltip: 'Send',
                    onPressed: canSend ? widget.onSend : null,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.mode,
    required this.onSelect,
    required this.modeIcon,
  });

  final AgentChatMode mode;
  final ValueChanged<AgentChatMode> onSelect;
  final IconData Function(AgentChatMode mode) modeIcon;

  @override
  Widget build(BuildContext context) {
    return UnaDropdownMenu(
      items: [
        for (final option in AgentChatMode.values)
          UnaMenuItem(
            leading: PhosphorIcon(modeIcon(option)),
            onPressed: () => onSelect(option),
            child: Text(option.label),
          ),
      ],
      builder: (context, controller, _) => UnaButton.secondary(
        size: UnaButtonSize.sm,
        onPressed: controller.toggle,
        leading: PhosphorIcon(modeIcon(mode)),
        trailing: const PhosphorIcon(PhosphorIconsRegular.caretDown),
        child: Text(mode.label),
      ),
    );
  }
}

class _ModelPicker extends StatelessWidget {
  const _ModelPicker({
    required this.label,
    required this.models,
    required this.selectedValue,
    required this.shortLabel,
    required this.onSelect,
    required this.addModelValue,
  });

  final String label;
  final List<AgentModelOption> models;
  final String? selectedValue;
  final String Function(AgentModelOption model) shortLabel;
  final ValueChanged<String> onSelect;
  final String addModelValue;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final display = () {
      final value = selectedValue;
      if (value == null) return label;
      for (final m in models) {
        if (m.value == value) return shortLabel(m);
      }
      final slash = value.indexOf('/');
      if (slash >= 0 && slash < value.length - 1) {
        return value.substring(slash + 1);
      }
      return label;
    }();

    return UnaDropdownMenu(
      constraints: const BoxConstraints(
        minWidth: 220,
        maxWidth: 320,
        maxHeight: 280,
      ),
      items: [
        UnaMenuRadioGroup<String>(
          value: selectedValue,
          onChanged: onSelect,
          children: [
            for (final model in models)
              UnaMenuRadioItem<String>(
                value: model.value,
                trailing: Text(model.providerId, style: theme.textTheme.muted),
                child: Text(shortLabel(model)),
              ),
          ],
        ),
        if (models.isNotEmpty) const UnaMenuDivider(),
        UnaMenuItem(
          leading: const PhosphorIcon(PhosphorIconsRegular.plus),
          onPressed: () => onSelect(addModelValue),
          child: const Text('Add model…'),
        ),
      ],
      builder: (context, controller, _) => UnaButton.ghost(
        size: UnaButtonSize.sm,
        onPressed: controller.toggle,
        trailing: const PhosphorIcon(PhosphorIconsRegular.caretDown),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 180),
          child: Text(display, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}
