import 'package:material_ui/material_ui.dart';

import '../../contracts/model.dart';
import '../../engines/planning.dart';
import '../../engines/time_log.dart';
import '../../managers/plan.dart';
import '../../managers/task_views.dart' show today;

/// A task's planning ([[GM-18]], desktop's `task-plan.ts`): its effort
/// (estimate, logged, remaining, forecast, variance) with **Log time**, where
/// it stands on the critical path, what it waits for and blocks, and what
/// is wrong with its dependencies, milestone or time log. Nothing when the
/// project doesn't plan and the task has nothing to say.
class TaskPlanSection extends StatelessWidget {
  const TaskPlanSection({
    super.key,
    required this.task,
    required this.planning,
    required this.settings,
    this.onLogTime,
    this.onOpenTask,
  });

  final Task task;
  final Planning planning;
  final Settings settings;
  final VoidCallback? onLogTime;
  final void Function(String id)? onOpenTask;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final id = task.id.toUpperCase();
    final log = timeLogOf(task.body);
    final planned =
        settings.fields.any((f) => f.type == 'effort') ||
        log.entries.isNotEmpty ||
        log.unreadable.isNotEmpty;
    final scheduled = planning.scheduled[id];
    final waits = planning.dependencies.waitsFor[id] ?? const <String>[];
    final blocks = planning.dependencies.blocks[id] ?? const <String>[];
    final milestone = milestoneProblem(task.fields, planning.calendar);
    final problems = [...?planning.dependencies.problems[id], ?milestone];
    if (!planning.shown ||
        !(planned ||
            scheduled != null ||
            waits.isNotEmpty ||
            blocks.isNotEmpty ||
            problems.isNotEmpty)) {
      return const SizedBox.shrink();
    }
    final effort = effortOf(
      task.fields,
      log.total,
      done:
          settings.statuses.isNotEmpty && task.status == settings.statuses.last,
    );
    String hours(num? value) => value == null ? '—' : formatEffort(value);
    final entries = log.entries.length;
    final items = [
      ('Estimate', hours(effort.estimate), 'The original budget', 0),
      (
        'Logged',
        formatEffort(effort.logged),
        '$entries ${entries == 1 ? 'entry' : 'entries'} in the time log',
        0,
      ),
      ('Remaining', hours(effort.remaining), 'The effort still needed', 0),
      ('Forecast', hours(effort.forecast), 'Logged + remaining', 0),
      (
        'Variance',
        effort.variance == null ? '—' : formatVariance(effort.variance!),
        'Forecast − estimate',
        effort.variance ?? 0,
      ),
    ];
    String from(num days) {
      final date = workdayDate(today(), days, planning.calendar);
      return days == 0 && date == today()
          ? 'today'
          : 'on $date (in ${formatDays(days)})';
    }

    Widget ids(String label, List<String> list) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(label, style: theme.textTheme.labelLarge),
          for (final other in list)
            ActionChip(
              label: Text(() {
                final t = planning.tasks
                    .where((t) => t.id.toUpperCase() == other)
                    .firstOrNull;
                return t == null ? other : '$other · ${t.status}';
              }()),
              onPressed: onOpenTask == null ? null : () => onOpenTask!(other),
            ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text('Planning', style: theme.textTheme.titleMedium),
              ),
              if (onLogTime != null && planning.timeLog)
                TextButton.icon(
                  onPressed: onLogTime,
                  icon: const Icon(Icons.schedule, size: 18),
                  label: const Text('Log time'),
                ),
            ],
          ),
        ),
        if (planned)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 20,
              runSpacing: 8,
              children: [
                for (final (label, value, hint, variance) in items)
                  Tooltip(
                    message: hint,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label, style: theme.textTheme.labelSmall),
                        Text(
                          value,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: variance > 0
                                ? scheme.error
                                : variance < 0
                                ? Colors.green
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        if (log.unreadable.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              "${log.unreadable.length} ${log.unreadable.length == 1 ? 'line' : 'lines'} of the time log can't be read: "
              'write them as - 2026-10-21 — Name — 2h — What for.',
              style: TextStyle(color: scheme.error),
            ),
          ),
        if (scheduled != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text.rich(
              TextSpan(
                children: [
                  if (scheduled.critical) ...[
                    TextSpan(
                      text: 'On the critical path: ',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: scheme.error,
                      ),
                    ),
                    const TextSpan(
                      text: 'a day late here is a day late for the end. ',
                    ),
                  ] else ...[
                    TextSpan(
                      text: 'Float ${formatDays(scheduled.float)}: ',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    TextSpan(
                      text:
                          'can slip that long without delaying the end'
                          '${scheduled.float > scheduled.freeFloat ? ' (${formatDays(scheduled.freeFloat)} before a task waiting for it is delayed)' : ''}. ',
                    ),
                  ],
                  TextSpan(
                    text:
                        'Starts ${from(scheduled.earlyStart)} at the earliest, ${from(scheduled.lateStart)} at the latest; '
                        'takes ${formatDays(scheduled.duration)}.',
                  ),
                ],
              ),
            ),
          ),
        if (waits.isNotEmpty)
          ids(
            planning.dependencies.states[id] == 'blocked'
                ? 'Blocked by'
                : 'Waits for',
            waits,
          ),
        if (blocks.isNotEmpty) ids('Blocks', blocks),
        for (final problem in problems)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              '${task.id} $problem.',
              style: TextStyle(color: scheme.error),
            ),
          ),
        const SizedBox(height: 12),
      ],
    );
  }
}
