/// A task's `## Time log` section, ported from Genbeya's
/// `src/utilities/planning.ts`: reading its entries, adding one
/// ([[GM-18]]), and the split that activity and the merge use.
library;

import 'js.dart';

final _timeLog = RegExp(r'^##\s+Time log\s*$', caseSensitive: false);
final _sectionEnd = RegExp(r'^#{1,2}\s');
final _fence = RegExp(r'^\s*(`{3,}|~{3,})');
final _listItem = RegExp(r'^\s*[-*+]\s+');

/// Whether each line is inside a fenced code block, fences included.
List<bool> _fencedLines(List<String> lines) {
  String? fence;
  return [
    for (final line in lines)
      () {
        final marker = _fence.firstMatch(line)?.group(1);
        if (marker == null) return fence != null;
        if (fence == null) {
          fence = marker;
        } else if (marker[0] == fence![0] && marker.length >= fence!.length) {
          fence = null;
        }
        return true;
      }(),
  ];
}

/// The section from its heading to the next heading of level 1 or 2, and
/// the lines of its entries: list items outside code blocks.
({int start, int end, List<int> items})? _section(List<String> lines) {
  final fenced = _fencedLines(lines);
  var start = -1;
  for (var i = 0; i < lines.length; i++) {
    if (!fenced[i] && _timeLog.hasMatch(lines[i])) {
      start = i;
      break;
    }
  }
  if (start < 0) return null;
  var end = lines.length;
  for (var i = start + 1; i < lines.length; i++) {
    if (!fenced[i] && _sectionEnd.hasMatch(lines[i])) {
      end = i;
      break;
    }
  }
  return (
    start: start,
    end: end,
    items: [
      for (var i = start + 1; i < end; i++)
        if (!fenced[i] && _listItem.hasMatch(lines[i])) i,
    ],
  );
}

/// The time log's list items as written, and the description without the
/// section, for comparing versions of a task.
({String description, List<String> lines}) splitTimeLog(String body) {
  final lines = body.split(RegExp(r'\r?\n'));
  final section = _section(lines);
  if (section == null) return (description: body, lines: const []);
  return (
    description: [
      ...lines.sublist(0, section.start),
      ...lines.sublist(section.end),
    ].join('\n'),
    lines: [for (final index in section.items) lines[index].trim()],
  );
}

/// [body] with [lines] (time log list items, as written) after the last
/// entry of its time log section; the body as it is without one or without
/// lines to add. For the Genbeya merge, which keeps both sides' entries.
String appendTimeLogLines(String body, List<String> lines) {
  if (lines.isEmpty) return body;
  final newline = body.contains('\r\n') ? '\r\n' : '\n';
  final split = body.split(RegExp(r'\r?\n'));
  final section = _section(split);
  if (section == null) return body;
  final at = section.items.isEmpty ? section.start + 1 : section.items.last + 1;
  return [
    ...split.sublist(0, at),
    if (section.items.isEmpty) '',
    ...lines,
    ...split.sublist(at),
  ].join(newline);
}

/// Hours in a working day, for effort written in days.
const hoursPerDay = 8;

final _effort = RegExp(
  r'^\s*(\d+(?:\.\d+)?)\s*([hd])?\s*$',
  caseSensitive: false,
);

/// An effort field's hours (`16h`, `2d`, or a number of hours), as
/// desktop's `parseEffort` (utilities/planning.ts); null when it isn't one.
num? parseEffort(Object? value) {
  if (value is num) return value.isFinite && value >= 0 ? value : null;
  final match = value is String ? _effort.firstMatch(value) : null;
  if (match == null) return null;
  return double.parse(match[1]!) *
      (match[2]?.toLowerCase() == 'd' ? hoursPerDay : 1);
}

/// Hours as written in effort fields and the time log: `12.5h`
/// (`formatEffort`).
String formatEffort(num hours) =>
    '${jsNumber(double.parse(hours.toStringAsFixed(2)))}h';

/// One line of a time log: who spent how much on what, when.
typedef TimeEntry = ({String date, String author, num hours, String note});

/// A time log: its entries, its list items that are no entry (as written),
/// and the hours of all entries.
typedef TimeLog = ({
  List<TimeEntry> entries,
  List<String> unreadable,
  num total,
});

/// `- 2026-10-21 — Alex — 2h — Investigated the OAuth flow`; dashes of any
/// width, spaced.
final _entry = RegExp(
  r'^\s*[-*+]\s+(\d{4}-\d{2}-\d{2})\s+[—–-]\s+(.+?)\s+[—–-]\s+(\d+(?:\.\d+)?\s*[hd]?)(?:\s+[—–-]\s+(.*?))?\s*$',
  caseSensitive: false,
);

/// The time log of a task's description (`timeLogOf`).
TimeLog timeLogOf(String body) {
  final lines = body.split(RegExp(r'\r?\n'));
  final entries = <TimeEntry>[];
  final unreadable = <String>[];
  for (final index in _section(lines)?.items ?? const <int>[]) {
    final line = lines[index];
    final match = _entry.firstMatch(line);
    final hours = match == null ? null : parseEffort(match[3]);
    if (match == null || hours == null) {
      unreadable.add(line.trim());
    } else {
      entries.add((
        date: match[1]!,
        author: match[2]!,
        hours: hours,
        note: match[4] ?? '',
      ));
    }
  }
  return (
    entries: entries,
    unreadable: unreadable,
    total: entries.fold<num>(0, (sum, entry) => sum + entry.hours),
  );
}

String _oneLine(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// An entry as a line of the time log (`timeEntryLine`).
String timeEntryLine(TimeEntry entry) {
  final note = _oneLine(entry.note);
  return '- ${entry.date} — ${_oneLine(entry.author)} — ${formatEffort(entry.hours)}${note.isNotEmpty ? ' — $note' : ''}';
}

/// The description with [entry] after the last entry of its time log,
/// which is added at its end when it has none (`addTimeEntry`).
String addTimeEntry(String body, TimeEntry entry) {
  final newline = body.contains('\r\n') ? '\r\n' : '\n';
  final lines = body.split(RegExp(r'\r?\n'));
  final section = _section(lines);
  if (section == null) {
    final text = body.trimRight();
    return '$text${text.isNotEmpty ? newline + newline : ''}## Time log$newline$newline${timeEntryLine(entry)}$newline';
  }
  final last = section.items.isEmpty ? null : section.items.last;
  // The first entry goes below the heading, after a blank line.
  final added = last == null
      ? [
          ...lines.sublist(0, section.start + 1),
          '',
          timeEntryLine(entry),
          ...lines.sublist(section.start + 1),
        ]
      : [
          ...lines.sublist(0, last + 1),
          timeEntryLine(entry),
          ...lines.sublist(last + 1),
        ];
  return added.join(newline);
}
