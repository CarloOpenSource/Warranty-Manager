/// Date arithmetic for warranty expiry calculations.
///
/// Dart's [DateTime] constructor silently normalizes overflows
/// (31 Jan + 1 month becomes 3 Mar). For warranty durations that is
/// wrong: the expiry would be days late. These helpers clamp the day
/// to the target month's length instead (31 Jan + 1 month = 28/29 Feb).
library;

/// Adds [months] months to [date], clamping the day to the target
/// month's last day when needed.
DateTime addMonthsClamped(DateTime date, int months) {
  final total = date.year * 12 + (date.month - 1) + months;
  final year = (total / 12).floor();
  final month = total % 12 + 1;
  final lastDay = DateTime(year, month + 1, 0).day;
  final day = date.day > lastDay ? lastDay : date.day;
  return DateTime(year, month, day);
}

/// Adds [years] years to [date] (29 Feb becomes 28 Feb in common years).
DateTime addYearsClamped(DateTime date, int years) =>
    addMonthsClamped(date, years * 12);

/// Expiry date for a warranty of [value] [unit]s starting at [start].
///
/// [unit] is the UI's German unit label: 'Wochen' (weeks) and 'Monate'
/// (months) are handled specially, everything else counts as years.
/// The result is capped at 31.12.2099, matching the previous inline
/// calculations in the add/edit screens.
DateTime warrantyExpiryDate({
  required DateTime start,
  required int value,
  required String unit,
}) {
  final DateTime result;
  if (unit == 'Wochen') {
    result = start.add(Duration(days: value * 7));
  } else if (unit == 'Monate') {
    result = addMonthsClamped(start, value);
  } else {
    result = addYearsClamped(start, value);
  }
  if (result.year > 2099) return DateTime(2099, 12, 31);
  return result;
}
