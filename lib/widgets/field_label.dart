import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../theme/app_theme.dart';

/// Caption above a form field.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    return Text(
      text,
      style: theme.textTheme.small.medium.copyWith(
        color: theme.colorScheme.foreground,
      ),
    );
  }
}
