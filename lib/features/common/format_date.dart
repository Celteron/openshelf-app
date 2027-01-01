import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

/// A date with its year ("2. März 2024"); Flutter's medium date has none.
String formatDate(BuildContext context, DateTime date) => DateFormat.yMMMd(
  Localizations.localeOf(context).toLanguageTag(),
).format(date);
