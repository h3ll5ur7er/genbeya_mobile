/// The repository's tasks as planning sees them, worked out once per
/// loaded state ([[GM-18]], desktop's `TaskPlanning` and `Parts`): their
/// dependencies, where each stands on the critical path, the calendar, and
/// whether the project uses planning and the time log at all.
library;

import '../engines/planning.dart';
import '../engines/time_log.dart';
import 'repository_model.dart';

/// The fields planning reads, by their well-known names.
const planningFields = {
  'estimate',
  'remaining',
  'start',
  'due',
  'milestone',
  'depends_on',
  'duration',
};

typedef Planning = ({
  List<PlanTask> tasks,
  Dependencies dependencies,

  /// Where each task stands on the critical path, by upper-case ID:
  /// unfinished tasks that wait for or block another, or have a duration.
  /// Others are left out, since a lone task is trivially critical.
  Map<String, ScheduledTask> scheduled,
  PlanCalendar calendar,
  List<String> statuses,

  /// Whether the project uses planning: a planning field in its settings,
  /// or a time log with entries, and not left out in `unused`.
  bool shown,

  /// Whether it logs time: an entry somewhere, as desktop decides, or a
  /// `remaining` field, since the phone has no part settings to switch the
  /// time log on before the first entry.
  bool timeLog,
});

final _cache = Expando<Planning>();

Planning planningOf(RepositoryState state) => _cache[state] ??= _work(state);

Planning _work(RepositoryState state) {
  final settings = state.settings;
  final tasks = planTasks(state.tasks);
  final statuses = settings.statuses;
  final dependencies = dependenciesOf(tasks, statuses);
  final schedule = scheduleOf(tasks, dependencies, statuses);
  final byId = {for (final t in tasks) t.id.toUpperCase(): t};
  final scheduled = <String, ScheduledTask>{};
  for (final task in schedule.tasks) {
    final id = task.id.toUpperCase();
    final plan = byId[id];
    if (dependencies.waitsFor.containsKey(id) ||
        dependencies.blocks.containsKey(id) ||
        (plan != null && durationOf(plan.fields) != null)) {
      scheduled[id] = task;
    }
  }
  final logs = state.tasks.any((t) => timeLogOf(t.body).entries.isNotEmpty);
  final uses =
      settings.fields.any((f) => planningFields.contains(f.name)) || logs;
  final shown = uses && !settings.unused.contains('planning');
  return (
    tasks: tasks,
    dependencies: dependencies,
    scheduled: scheduled,
    calendar: calendarOf(settings),
    statuses: statuses,
    shown: shown,
    timeLog:
        (logs || settings.fields.any((f) => f.name == 'remaining')) &&
        !settings.unused.contains('timelog'),
  );
}

/// The unfinished tasks [id] waits for while it is blocked; null when it
/// isn't (desktop's card `blockedBy`).
List<String>? blockedBy(Planning planning, String id) {
  final key = id.toUpperCase();
  if (planning.dependencies.states[key] != 'blocked') return null;
  final done = planning.statuses.isEmpty ? null : planning.statuses.last;
  return [
    for (final other in planning.dependencies.waitsFor[key] ?? const <String>[])
      if (planning.tasks
              .where((t) => t.id.toUpperCase() == other)
              .firstOrNull
              ?.status !=
          done)
        other,
  ];
}
