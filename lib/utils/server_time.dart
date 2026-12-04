/// Server timestamps are Africa/Nairobi time (UTC+3, no daylight saving)
/// with no offset, e.g. `2026-12-04 14:32:10.123456`. Returns the moment in
/// UTC, or null if [value] isn't a timestamp.
DateTime? parseServerTime(Object? value) {
  if (value is! String || value.trim().isEmpty) return null;
  return DateTime.tryParse('${value.trim().replaceFirst(' ', 'T')}+03:00')?.toUtc();
}
