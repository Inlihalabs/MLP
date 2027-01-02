/// Supplies a calendar date in YYYY-MM-DD format.
///
/// The implementation may perform asynchronous date verification
/// or reject an operation when a trusted date is unavailable.
typedef ReferenceDateProvider = Future<String> Function();

/// Temporary local calendar date provider.
///
/// This implementation is intended for development and testing.
/// It must not be considered a trusted date source for production
/// data lifecycle operations.
Future<String> localCalendarReferenceDate() async {
  final now = DateTime.now();

  final year = now.year.toString().padLeft(4, '0');
  final month = now.month.toString().padLeft(2, '0');
  final day = now.day.toString().padLeft(2, '0');

  return '$year-$month-$day';
}
