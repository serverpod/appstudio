import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../process/database_repair_view.dart';
import '../widgets/app_dialog.dart';

/// Asks, then resets the project's damaged local database
/// ([DatabaseRepairView.resetDatabase]). Nothing is deleted on a cancel.
Future<void> confirmDatabaseReset(
  BuildContext context,
  DatabaseRepairView database,
) async {
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (context) => const ResetDatabaseDialog(),
  );
  if (!(confirmed ?? false)) return;
  await database.resetDatabase();
}

/// Asks before deleting a local database that can no longer start.
///
/// It says what happened and what the reset costs. There is no way to keep
/// the data — the files that hold it are the damaged ones — so the choice is
/// only whether to do it now.
class ResetDatabaseDialog extends StatelessWidget {
  const ResetDatabaseDialog({super.key});

  @override
  Widget build(BuildContext context) {
    return UnaDialog.alert(
      title: const Text('Reset the local database?'),
      description: const Text(
        '$kDatabaseDamagedExplanation\n\n'
        'Resetting deletes it and creates a new, empty one when the server '
        'starts. Any data stored in it is lost. Your code and migrations are '
        'not changed.',
      ),
      actions: [
        UnaButton.outline(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        UnaButton.destructive(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Reset Database'),
        ),
      ],
    );
  }
}
