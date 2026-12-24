/// Planning on top of the tasks ([[GM-18]], Genbeya's
/// `src/utilities/planning.ts`): derived from their files and never
/// stored. Effort (estimate, logged, remaining, forecast, variance),
/// dependencies between tasks, the schedule by the critical path method
/// with each task's float, and the working calendar. Fields mean their
/// planning meaning by name: `estimate`, `remaining`, `duration`, `start`,
/// `due`, `milestone` and `depends_on`. The plan macros' charts are drawn
/// by the kit, from [PlanTask]s the app sends it.
library;

import '../contracts/model.dart';
import 'js.dart';
import 'time_log.dart';

export 'time_log.dart' show formatEffort, hoursPerDay, parseEffort;

/// A task as planning sees it (Genbeya's `PlanVersion`): its properties,
/// and the hours its time log adds up to.
class PlanTask {
  const PlanTask({
    required this.id,
    required this.path,
    required this.title,
    required this.status,
    required this.epic,
    required this.assignee,
    required this.labels,
    required this.type,
    required this.fields,
    required this.logged,
    required this.unreadable,
  });

  final String id;
  final String path;
  final String title;
  final String status;
  final String epic;
  final String assignee;
  final List<String> labels;
  final String type;
  final Map<String, FieldValue> fields;

  /// Hours logged in the time log.
  final num logged;

  /// Lines of the time log that are no entry.
  final int unreadable;

  Map<String, Object?> toJson() => {
    'id': id,
    'path': path,
    'title': title,
    'status': status,
    'epic': epic,
    'assignee': assignee,
    'labels': labels,
    'type': type,
    'fields': fields,
    'logged': logged,
    'unreadable': unreadable,
  };
}

/// Tasks as planning sees them, their time logs added up (`planTasks`).
List<PlanTask> planTasks(List<Task> tasks) => [
  for (final task in tasks)
    if (timeLogOf(task.body) case final log)
      PlanTask(
        id: task.id,
        path: task.path,
        title: task.title,
        status: task.status,
        epic: task.epic,
        assignee: task.assignee,
        labels: task.labels,
        type: task.type,
        fields: task.fields,
        logged: log.total,
        unreadable: log.unreadable.length,
      ),
];

// Effort.

/// A difference in hours, signed: `+2h`, `−3.5h`, `0h` (`formatVariance`).
String formatVariance(num hours) => hours > 0
    ? '+${formatEffort(hours)}'
    : hours < 0
    ? '−${formatEffort(-hours)}'
    : formatEffort(0);

/// The effort of a task: the original budget, what the time log adds up
/// to, what is still needed, where it will land, and how far that is from
/// the budget. Remaining is never estimate − logged: work grows and shrinks
/// as it is found.
typedef Effort = ({
  num? estimate,
  num logged,
  num? remaining,
  num? forecast,
  num? variance,
});

Effort effortOf(
  Map<String, FieldValue> fields,
  num logged, {
  required bool done,
}) {
  final estimate = parseEffort(fields['estimate']);
  final remaining = parseEffort(fields['remaining']) ?? (done ? 0 : null);
  final forecast = remaining == null ? null : logged + remaining;
  return (
    estimate: estimate,
    logged: logged,
    remaining: remaining,
    forecast: forecast,
    variance: forecast == null || estimate == null ? null : forecast - estimate,
  );
}

// Dependencies.

/// The task IDs a task depends on, upper case: a list, or IDs separated by
/// commas or spaces (`dependsOn`).
List<String> dependsOn(Map<String, FieldValue> fields) {
  final value = fields['depends_on'];
  final items = value is List
      ? [for (final item in value) jsString(item)]
      : value is String
      ? value.split(RegExp(r'[\s,]+'))
      : const <String>[];
  return {
    for (final item in items)
      if (item.trim().toUpperCase() case final id when id.isNotEmpty) id,
  }.toList();
}

/// `blocked` while a task it waits for is unfinished, `ready` once all
/// are done, `done` when it is done itself.
typedef Dependencies = ({
  Map<String, List<String>> waitsFor,
  Map<String, List<String>> blocks,
  Map<String, List<String>> problems,
  Map<String, String> states,
});

/// Finish-to-start dependencies between [tasks]; the last workflow state is
/// done (`dependenciesOf`).
Dependencies dependenciesOf(List<PlanTask> tasks, List<String> statuses) {
  final byId = {for (final task in tasks) task.id.toUpperCase(): task};
  bool done(String id) =>
      statuses.isNotEmpty && byId[id]?.status == statuses.last;
  final waitsFor = <String, List<String>>{};
  final blocks = <String, List<String>>{};
  final problems = <String, List<String>>{};
  void problem(String id, String text) => (problems[id] ??= []).add(text);
  for (final task in tasks) {
    final id = task.id.toUpperCase();
    final known = <String>[];
    for (final other in dependsOn(task.fields)) {
      if (other == id) {
        problem(id, 'depends on itself');
      } else if (!byId.containsKey(other)) {
        problem(id, "depends on $other, which doesn't exist");
      } else {
        known.add(other);
      }
    }
    if (known.isEmpty) continue;
    waitsFor[id] = known;
    for (final other in known) {
      (blocks[other] ??= []).add(id);
    }
  }
  for (final cycle in _cyclesOf(waitsFor)) {
    for (final id in cycle) {
      problem(id, 'is part of a cycle: ${[...cycle, cycle.first].join(' → ')}');
    }
  }
  final states = <String, String>{
    for (final e in waitsFor.entries)
      e.key: done(e.key)
          ? 'done'
          : e.value.every(done)
          ? 'ready'
          : 'blocked',
  };
  return (
    waitsFor: waitsFor,
    blocks: blocks,
    problems: problems,
    states: states,
  );
}

/// Each cycle once, from its first task in the order of [edges].
List<List<String>> _cyclesOf(Map<String, List<String>> edges) {
  final cycles = <List<String>>[];
  final finished = <String>{};
  final path = <String>[];
  void visit(String id) {
    final at = path.indexOf(id);
    if (at >= 0) {
      cycles.add(path.sublist(at));
      return;
    }
    if (finished.contains(id)) return;
    path.add(id);
    for (final next in edges[id] ?? const <String>[]) {
      visit(next);
    }
    path.removeLast();
    finished.add(id);
  }

  for (final id in edges.keys) {
    visit(id);
  }
  return cycles;
}

// The schedule: the critical path method over the work that is left.

/// Days as shown: `2d`, `0.5d` (`formatDays`).
String formatDays(num days) =>
    '${jsNumber(double.parse(days.toStringAsFixed(2)))}d';

final _date = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// Milliseconds of a `YYYY-MM-DD` date as JavaScript's `Date.parse` reads
/// it, at midnight UTC: a day past the month's end rolls over into the
/// next, as in V8 (`2026-02-30` is March 2).
double _parse(String date) {
  final parsed = _date.hasMatch(date)
      ? DateTime.tryParse('${date}T00:00:00Z')
      : null;
  return parsed == null ? double.nan : parsed.millisecondsSinceEpoch.toDouble();
}

num _daysBetween(String from, String to) =>
    ((_parse(to) - _parse(from)) / 86400000).roundOrNaN();

extension on double {
  num roundOrNaN() => isNaN ? double.nan : (this + 0.5).floorToDouble();
}

/// How many working days a task still takes, and where that comes from
/// (`duration`, `dates`, `effort`): its `duration`, else its `start` to
/// `due` (both days counted), else its remaining effort or estimate at
/// [hoursPerDay] hours a day. Null with none of them (`durationOf`).
({num days, String from})? durationOf(Map<String, FieldValue> fields) {
  final duration = parseEffort(fields['duration']);
  if (duration != null) return (days: duration / hoursPerDay, from: 'duration');
  final start = fields['start'] == null ? '' : jsString(fields['start']);
  final due = fields['due'] == null ? '' : jsString(fields['due']);
  if (_date.hasMatch(start) &&
      _date.hasMatch(due) &&
      due.compareTo(start) >= 0) {
    return (days: _daysBetween(start, due) + 1, from: 'dates');
  }
  final effort =
      parseEffort(fields['remaining']) ?? parseEffort(fields['estimate']);
  return effort == null ? null : (days: effort / hoursPerDay, from: 'effort');
}

/// A task in the schedule, in days from now (day 0 is today); `float` is
/// how long it can slip without delaying the end, `freeFloat` without
/// delaying a task that waits for it.
typedef ScheduledTask = ({
  String id,
  num duration,
  num earlyStart,
  num earlyFinish,
  num lateStart,
  num lateFinish,
  num float,
  num freeFloat,
  bool critical,
});

/// The scheduled tasks in an order where each comes after those it waits
/// for; how long until the last finishes; tasks with no duration, dates or
/// effort (counted as taking no time); tasks left out for a cycle.
typedef Schedule = ({
  List<ScheduledTask> tasks,
  num length,
  List<String> undetermined,
  List<String> cyclic,
});

/// Floats this close to zero are zero: fractions of days add up with
/// rounding errors.
const _epsilon = 1e-9;

num _max(num first, Iterable<num> rest) => rest.fold(
  first,
  (a, b) => a.isNaN || b.isNaN ? double.nan : (b > a ? b : a),
);
num _min(num first, Iterable<num> rest) => rest.fold(
  first,
  (a, b) => a.isNaN || b.isNaN ? double.nan : (b < a ? b : a),
);

/// The critical path method over the unfinished [tasks]: finished ones are
/// left out, so tasks waiting only for them can start today (`scheduleOf`).
Schedule scheduleOf(
  List<PlanTask> tasks,
  Dependencies dependencies,
  List<String> statuses,
) {
  final open = [
    for (final t in tasks)
      if (statuses.isEmpty || t.status != statuses.last) t,
  ];
  final ids = {for (final t in open) t.id.toUpperCase()};
  List<String> before(String id) => [
    for (final o in dependencies.waitsFor[id] ?? const <String>[])
      if (ids.contains(o)) o,
  ];
  List<String> after(String id) => [
    for (final o in dependencies.blocks[id] ?? const <String>[])
      if (ids.contains(o)) o,
  ];
  final undetermined = <String>[];
  final duration = <String, num>{};
  for (final task in open) {
    final days = durationOf(task.fields)?.days;
    if (days == null) undetermined.add(task.id);
    duration[task.id.toUpperCase()] = days ?? 0;
  }
  // Kahn's order; what is never reached waits for a cycle.
  final waiting = {for (final id in ids) id: before(id).length};
  final order = [
    for (final id in ids)
      if (waiting[id] == 0) id,
  ];
  for (var i = 0; i < order.length; i++) {
    for (final next in after(order[i])) {
      waiting[next] = waiting[next]! - 1;
      if (waiting[next] == 0) order.add(next);
    }
  }
  final early = <String, num>{};
  for (final id in order) {
    early[id] = _max(0, [for (final o in before(id)) early[o]! + duration[o]!]);
  }
  final length = _max(0, [for (final id in order) early[id]! + duration[id]!]);
  final lateFinish = <String, num>{};
  for (final id in order.reversed) {
    lateFinish[id] = _min(length, [
      for (final o in after(id)) lateFinish[o]! - duration[o]!,
    ]);
  }
  final scheduled = [
    for (final id in order)
      () {
        final earlyStart = early[id]!;
        final days = duration[id]!;
        final finish = lateFinish[id]!;
        final float = _max(0, [finish - days - earlyStart]);
        final next = _min(length, [for (final o in after(id)) early[o]!]);
        final ScheduledTask entry = (
          id: open.firstWhere((t) => t.id.toUpperCase() == id).id,
          duration: days,
          earlyStart: earlyStart,
          earlyFinish: earlyStart + days,
          lateStart: finish - days,
          lateFinish: finish,
          float: float < _epsilon ? 0 : float,
          freeFloat: _max(0, [next - earlyStart - days]),
          critical: float < _epsilon,
        );
        return entry;
      }(),
  ];
  final placed = order.toSet();
  return (
    tasks: scheduled,
    length: length,
    undetermined: undetermined,
    cyclic: [
      for (final t in open)
        if (!placed.contains(t.id.toUpperCase())) t.id,
    ],
  );
}

// The calendar.

/// A task's `milestone` field, trimmed; empty without one (`milestoneOf`).
String milestoneOf(Map<String, FieldValue> fields) {
  final value = fields['milestone'];
  return value == null ? '' : jsString(value).trim();
}

const weekdays = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

/// The working week, the holidays and the milestones (`PlanCalendar`).
typedef PlanCalendar = ({
  List<String> workdays,
  List<String> holidays,
  List<Milestone> milestones,
});

PlanCalendar calendarOf(Settings settings) => (
  workdays: settings.workdays,
  holidays: settings.holidays,
  milestones: settings.milestones,
);

String _weekdayOf(String date) =>
    weekdays[(DateTime.parse('${date}T00:00:00Z').weekday - 1) % 7];

String _nextDay(String date) =>
    DateTime.parse('${date}T00:00:00Z')
        .add(const Duration(days: 1))
        .toIso8601String()
        .substring(0, 10);

/// Whether people work on [date] (`isWorkday`).
bool isWorkday(String date, PlanCalendar calendar) =>
    calendar.workdays.contains(_weekdayOf(date)) &&
    !calendar.holidays.contains(date);

/// The date of working day [days] counted from [today]: day 0 is the first
/// working day from today on; fractions count as the day they fall in
/// (`workdayDate`).
String workdayDate(String today, num days, PlanCalendar calendar) {
  if (calendar.workdays.isEmpty) return today;
  var date = today;
  while (!isWorkday(date, calendar)) {
    date = _nextDay(date);
  }
  final clamped = days < 0 ? 0 : (days > 10000 ? 10000 : days);
  for (var left = (clamped + 1e-9).floor(); left > 0;) {
    date = _nextDay(date);
    if (isWorkday(date, calendar)) left--;
  }
  return date;
}

/// The milestone a task's `milestone` field names, when the settings give
/// it a date (`milestoneDue`).
Milestone? milestoneDue(Map<String, FieldValue> fields, PlanCalendar calendar) {
  final name = milestoneOf(fields).toLowerCase();
  if (name.isEmpty) return null;
  return calendar.milestones
      .where((m) => m.name.toLowerCase() == name)
      .firstOrNull;
}

/// What is wrong with a task's dates against its milestone: due, or
/// starting, after it (`milestoneProblem`).
String? milestoneProblem(
  Map<String, FieldValue> fields,
  PlanCalendar calendar,
) {
  final milestone = milestoneDue(fields, calendar);
  if (milestone == null) return null;
  final dates = [
    for (final field in ['due', 'start'])
      if (fields[field] == null ? '' : jsString(fields[field]) case final date
          when _date.hasMatch(date))
        date,
  ];
  return dates.any((date) => date.compareTo(milestone.due) > 0)
      ? 'is due after its milestone ${milestone.name} (${milestone.due})'
      : null;
}
