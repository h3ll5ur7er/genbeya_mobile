import 'package:material_ui/material_ui.dart';

import '../../contracts/model.dart';
import '../../managers/task_views.dart';
import 'task_look.dart';

/// A task as desktop cards show it: type, ID, assignee, title, epic,
/// priority, labels and date fields (overdue in red, soon in yellow).
class TaskCard extends StatelessWidget {
  const TaskCard({
    super.key,
    required this.task,
    required this.settings,
    required this.assigneeName,
    required this.onTap,
    this.onLongPress,
    this.showEpic = true,
    this.blockedBy,
    this.critical = false,
  });

  final Task task;
  final Settings settings;
  final String assigneeName;
  final VoidCallback onTap;

  /// **Move to…**, in the list; on the board a long press drags instead.
  final VoidCallback? onLongPress;
  final bool showEpic;

  /// The unfinished tasks it waits for, while it is blocked ([[GM-18]]).
  final List<String>? blockedBy;

  /// On the critical path: a day late here is a day late for the end.
  final bool critical;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dates = dueDatesOf(task, settings, today());
    final hasMeta =
        task.priority != 'none' ||
        task.labels.isNotEmpty ||
        (showEpic && task.epic.isNotEmpty) ||
        dates.isNotEmpty;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (task.type.isNotEmpty) ...[
                    TypeIcon(type: task.type, types: settings.types),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    displayId(task.id),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontFamily: 'monospace',
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (blockedBy case final blockers?) ...[
                    const SizedBox(width: 6),
                    Tooltip(
                      message: 'Blocked by ${blockers.join(', ')}',
                      child: Icon(
                        Icons.lock_outline,
                        key: const ValueKey('blocked'),
                        size: 14,
                        color: scheme.onSurfaceVariant,
                        semanticLabel: 'Blocked',
                      ),
                    ),
                  ],
                  if (critical) ...[
                    const SizedBox(width: 6),
                    Tooltip(
                      message: 'On the critical path: a day late here is a day late for the end',
                      child: Icon(
                        Icons.priority_high,
                        key: const ValueKey('critical'),
                        size: 14,
                        color: scheme.error,
                        semanticLabel: 'Critical',
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (task.assignee.isNotEmpty)
                    PersonAvatar(name: assigneeName),
                ],
              ),
              const SizedBox(height: 4),
              Text(task.title, style: theme.textTheme.bodyMedium),
              if (hasMeta) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (showEpic && task.epic.isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.folder_outlined,
                            size: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 2),
                          Text(task.epic, style: theme.textTheme.labelSmall),
                        ],
                      ),
                    if (task.priority != 'none')
                      PriorityIcon(priority: task.priority),
                    for (final label in task.labels) LabelChip(label),
                    for (final date in dates)
                      Text(
                        date.date,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: switch (date.tone) {
                            DueTone.overdue => toneColor('red', scheme),
                            DueTone.soon => toneColor('yellow', scheme),
                            null => scheme.onSurfaceVariant,
                          },
                          fontWeight: date.tone == DueTone.overdue
                              ? FontWeight.w600
                              : null,
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
