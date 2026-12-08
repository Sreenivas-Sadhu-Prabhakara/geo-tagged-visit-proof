/// Time formatting for the report. Every instant is stored in UTC; it is shown
/// in the technician's zone with the offset printed, so a report read in
/// Manila about a visit in Pune still says exactly when the photo was taken.
library;

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _two(int n) => n.toString().padLeft(2, '0');

/// `+05:30`, `+08:00`, `-03:00`.
String formatOffset(Duration offset) {
  final sign = offset.isNegative ? '-' : '+';
  final minutes = offset.inMinutes.abs();
  return '$sign${_two(minutes ~/ 60)}:${_two(minutes % 60)}';
}

/// `08 Dec 2026 14:03:22 +05:30`.
String formatStamp(DateTime utc, Duration offset) {
  final t = utc.toUtc().add(offset);
  return '${_two(t.day)} ${_months[t.month - 1]} ${t.year} '
      '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)} '
      '${formatOffset(offset)}';
}

/// `08 Dec 14:03` for lists on the phone, where the zone is the phone's own.
String formatShort(DateTime utc, Duration offset) {
  final t = utc.toUtc().add(offset);
  return '${_two(t.day)} ${_months[t.month - 1]} ${_two(t.hour)}:${_two(t.minute)}';
}

/// `20261208`, used in report numbers.
String compactDate(DateTime utc, Duration offset) {
  final t = utc.toUtc().add(offset);
  return '${t.year}${_two(t.month)}${_two(t.day)}';
}

/// `D:20261208083322Z`, the PDF date format (ISO 32000-1, 7.9.4), in UTC.
String pdfDate(DateTime utc) {
  final t = utc.toUtc();
  return 'D:${t.year}${_two(t.month)}${_two(t.day)}'
      '${_two(t.hour)}${_two(t.minute)}${_two(t.second)}Z';
}

/// `2h 05m`, `14m`.
String formatSpan(Duration d) {
  final m = d.inMinutes.abs();
  if (m < 60) return '${m}m';
  return '${m ~/ 60}h ${_two(m % 60)}m';
}
