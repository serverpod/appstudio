import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:una/una.dart';

import '../process/new_project_view.dart';
import '../process/project_creator.dart';
import '../session/project_session.dart';
import '../theme/app_theme.dart';
import '../toolchain/toolchain_controller.dart';
import '../util/pretty_path.dart';
import '../widgets/error_banner.dart';
import 'landing_scaffold.dart';

/// Editors offered per row: one per line would make the section taller than
/// the two fields above it put together.
const _kIdeColumns = 3;

/// Pushes the New Project screen. Completes when it is left, whether the
/// project was created or cancelled.
///
/// A page rather than a dialog: creating a project is the whole task for as
/// long as it lasts, there is nothing behind it worth reading through a
/// blurred barrier, and a stray click outside a form holding a typed name
/// should not throw it away. Cancel pops back to whatever opened it.
Future<void> showNewProjectScreen(
  BuildContext context, {
  required ToolchainController toolchains,
  required ProjectSession session,
}) {
  final actions = SessionNewProjectView(
    toolchains: toolchains,
    session: session,
  );
  return Navigator.of(context).push(
    UnaPageRoute<void>(
      builder: (context) => NewProjectScreen(actions: actions),
    ),
  );
}

/// The real [NewProjectView]: `serverpod create` through [ProjectCreator], and
/// the folder picker and remembered location through [ProjectSession].
class SessionNewProjectView implements NewProjectView {
  SessionNewProjectView({required this.toolchains, required this.session});

  final ToolchainController toolchains;
  final ProjectSession session;

  @override
  String get suggestedDirectory => session.suggestedNewProjectDirectory;

  @override
  Future<String?> pickDirectory(String current) => getDirectoryPath(
    confirmButtonText: 'Choose',
    initialDirectory: Directory(current).existsSync() ? current : null,
  );

  @override
  Future<String> create({
    required String name,
    required String parentDirectory,
    required Set<IdeIntegration> ides,
    void Function(String status)? onStatus,
  }) => ProjectCreator(toolchains: toolchains).create(
    name: name,
    parentDirectory: parentDirectory,
    ides: ides,
    onStatus: onStatus,
  );

  @override
  Future<void> rememberDirectory(String path) =>
      session.setNewProjectDirectory(path);

  @override
  void openProject(String path) => session.openPath(path);
}

/// The New Project page: the app's name over an ordinary form, in the small
/// pre-project window and the app's own theme, like the start page.
class NewProjectScreen extends StatelessWidget {
  const NewProjectScreen({
    super.key,
    required this.actions,
    this.initialName = '',
    this.initialIde,
    this.createOnOpen = false,
  });

  final NewProjectView actions;

  /// Passed through to [NewProjectDialog].
  final String initialName;
  final IdeIntegration? initialIde;
  final bool createOnOpen;

  @override
  Widget build(BuildContext context) {
    return LandingScaffold(
      child: UnaColumn(
        gap: GapSize.lg,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Align(
            alignment: AlignmentDirectional.centerStart,
            child: AppTitle(subtitle: 'New project'),
          ),
          Expanded(
            child: NewProjectDialog(
              actions: actions,
              initialName: initialName,
              initialIde: initialIde,
              createOnOpen: createOnOpen,
            ),
          ),
        ],
      ),
    );
  }
}

/// Collects a project name, a location and an editor, runs `serverpod
/// create`, then opens the new project.
///
/// The form of [NewProjectScreen], under its old name: it was a dialog over
/// the landing backdrop once. It fills the height it is given — the form
/// scrolls, the buttons stay at the bottom.
class NewProjectDialog extends StatefulWidget {
  const NewProjectDialog({
    super.key,
    required this.actions,
    this.initialName = '',
    this.initialIde,
    this.createOnOpen = false,
  });

  final NewProjectView actions;

  /// Prefills the form. Widgetbook uses these, with [createOnOpen], to show
  /// each of the form's states on its own.
  final String initialName;
  final IdeIntegration? initialIde;

  /// Presses Create as soon as the form is up, so the progress and failure
  /// states can be looked at without anything to click. Ignored unless the
  /// prefill makes Create available.
  final bool createOnOpen;

  @override
  State<NewProjectDialog> createState() => _NewProjectDialogState();
}

class _NewProjectDialogState extends State<NewProjectDialog> {
  late final _nameController = TextEditingController(text: widget.initialName);
  late String _directory = widget.actions.suggestedDirectory;
  late final _directoryController = TextEditingController(
    text: prettyPath(_directory),
  );

  /// The one editor to configure. Picking one is mandatory, so this is null
  /// only until the user has answered — which is what holds Create disabled.
  late IdeIntegration? _ide = widget.initialIde;

  bool _creating = false;
  String? _status;
  String? _error;
  String? _errorLog;

  /// All of the CLI's output, which the banner's copy button takes;
  /// [_errorLog] is only the part of it shown.
  String? _errorOutput;

  /// Set when the project reached disk but could not be fully configured.
  String? _createdPath;

  @override
  void initState() {
    super.initState();
    _nameController.addListener(_onNameChanged);
    if (widget.createOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _create();
      });
    }
  }

  @override
  void dispose() {
    _nameController.removeListener(_onNameChanged);
    _nameController.dispose();
    _directoryController.dispose();
    super.dispose();
  }

  void _onNameChanged() {
    if (_error != null || _createdPath != null) {
      setState(() {
        _error = null;
        _errorLog = null;
        _errorOutput = null;
        _createdPath = null;
      });
    } else {
      setState(() {});
    }
  }

  String get _name => _nameController.text.trim();

  String? get _nameError => validateProjectName(_name);

  /// Create waits on the editor as well as the name. Picking one is mandatory,
  /// and a disabled button beside an unanswered question is a clearer way to
  /// say so than a prompt raised after the fact.
  bool get _canCreate =>
      !_creating && _name.isNotEmpty && _nameError == null && _ide != null;

  Future<void> _chooseDirectory() async {
    final path = await widget.actions.pickDirectory(_directory);
    if (path == null || !mounted) return;
    setState(() {
      _directory = p.normalize(path);
      _directoryController.text = prettyPath(_directory);
      _error = null;
      _errorLog = null;
      _errorOutput = null;
    });
  }

  Future<void> _create() async {
    if (!_canCreate) return;
    final name = _name;
    final ide = _ide!;
    setState(() {
      _creating = true;
      _status = 'Starting Serverpod…';
      _error = null;
      _errorLog = null;
      _errorOutput = null;
      _createdPath = null;
    });

    try {
      final path = await widget.actions.create(
        name: name,
        parentDirectory: _directory,
        ides: {ide},
        onStatus: (status) {
          if (mounted) setState(() => _status = status);
        },
      );
      await widget.actions.rememberDirectory(_directory);
      _openProject(path);
    } on ProjectCreationException catch (e) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _status = null;
        _error = e.message;
        _errorLog = e.log;
        _errorOutput = e.output;
        _createdPath = e.createdPath;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _status = null;
        _error = '$e';
      });
    }
  }

  void _openProject(String path) {
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.actions.openProject(path);
  }

  @override
  Widget build(BuildContext context) {
    final actions = _buildActions();

    // Mid-run there is no way out: the CLI keeps writing files either way.
    return PopScope(
      canPop: !_creating,
      child: UnaColumn(
        gap: GapSize.lg,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: _creating ? _buildProgress() : _buildForm(),
            ),
          ),
          if (actions.isNotEmpty)
            UnaRow(
              gap: GapSize.sm,
              mainAxisAlignment: MainAxisAlignment.end,
              children: actions,
            ),
        ],
      ),
    );
  }

  List<Widget> _buildActions() {
    if (_createdPath != null) {
      return [
        UnaButton.outline(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        UnaButton(
          onPressed: () => _openProject(_createdPath!),
          child: const Text('Open Anyway'),
        ),
      ];
    }
    // Mid-run there is nothing to press — Cancel cannot stop the CLI and
    // Create already ran — so the row disappears instead of dimming.
    if (_creating) return const [];
    return [
      UnaButton.outline(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      UnaButton(
        onPressed: _canCreate ? _create : null,
        child: const Text('Create'),
      ),
    ];
  }

  Widget _buildForm() {
    final theme = UnaTheme.of(context);
    // The error waits for a name: an empty field is unanswered, not wrong.
    final nameError = _name.isEmpty ? null : _nameError;

    return UnaColumn(
      gap: GapSize.lg,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error case final error?)
          ErrorBanner(message: error, log: _errorLog, fullLog: _errorOutput),
        UnaTextFormField(
          label: const Text('Project name'),
          controller: _nameController,
          placeholder: const Text('my_app'),
          autofocus: true,
          keyboardType: TextInputType.text,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9_]')),
            _LowerCaseFormatter(),
          ],
          onSubmitted: (_) => _create(),
          forceErrorText: nameError,
        ),
        InputDecorator(
          label: const Text('Location'),
          child: UnaRow(
            gap: GapSize.sm,
            children: [
              Expanded(
                child: UnaTextField(
                  controller: _directoryController,
                  readOnly: true,
                  leading: PhosphorIcon(
                    PhosphorIconsRegular.folder,
                    size: theme.style.buttonIconSize,
                    color: theme.colorScheme.mutedForeground,
                  ),
                ),
              ),
              UnaButton.outline(
                onPressed: _chooseDirectory,
                child: const Text('Choose…'),
              ),
            ],
          ),
        ),
        InputDecorator(
          label: const Text('External AI editor'),
          description: const Text(
            'Installs agent skills and MCP servers for the editor you pick.',
          ),
          child: _IdeRadios(
            selected: _ide,
            onChanged: (ide) => setState(() => _ide = ide),
          ),
        ),
      ],
    );
  }

  Widget _buildProgress() {
    final theme = UnaTheme.of(context);

    return UnaColumn(
      gap: GapSize.md,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Creating $_name',
          style: theme.textTheme.small.medium.copyWith(
            color: theme.colorScheme.foreground,
          ),
        ),
        const UnaProgressBar(),
        // What the CLI is doing right now — "Resolving dependencies…" — which
        // says more than a fixed "this can take a minute" did. Two lines, so a
        // long step does not make the page jump by growing a third.
        Text(
          _status ?? 'Working…',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.muted,
        ),
      ],
    );
  }
}

/// Editor radios, [_kIdeColumns] to a row.
///
/// Radios rather than checkboxes because exactly one editor is configured, and
/// picking one is required. It used to be a set of opt-ins that could all be
/// left clear, which needed a prompt after the fact to ask whether that was
/// really meant; a control that cannot express the empty answer says the same
/// thing up front.
class _IdeRadios extends StatelessWidget {
  const _IdeRadios({required this.selected, required this.onChanged});

  final IdeIntegration? selected;
  final ValueChanged<IdeIntegration> onChanged;

  @override
  Widget build(BuildContext context) {
    final spacing = UnaTheme.of(context).layoutTheme.gap(GapSize.sm);

    return LayoutBuilder(
      builder: (context, constraints) {
        // A fixed width per radio is what keeps the columns lined up in the
        // group's wrap.
        final width =
            (constraints.maxWidth - spacing * (_kIdeColumns - 1)) /
            _kIdeColumns;
        return UnaRadioGroup<IdeIntegration>(
          axis: Axis.horizontal,
          spacing: spacing,
          runSpacing: spacing,
          value: selected,
          onChanged: onChanged,
          items: [
            for (final ide in IdeIntegration.values)
              SizedBox(
                width: width,
                child: UnaRadio<IdeIntegration>(
                  value: ide,
                  label: Text(ide.label),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Serverpod project names are lowercase — fold as the user types instead of
/// rejecting the keystroke.
class _LowerCaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final lower = newValue.text.toLowerCase();
    if (lower == newValue.text) return newValue;
    return newValue.copyWith(text: lower);
  }
}
