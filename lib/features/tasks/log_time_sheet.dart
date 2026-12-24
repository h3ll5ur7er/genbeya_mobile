import 'package:material_ui/material_ui.dart';

import '../../engines/time_log.dart';

/// What **Log time** returns: the hours spent, what for, and the new
/// remaining effort as written (null to leave it).
typedef LoggedTime = ({num hours, String note, String? remaining});

/// **Log time** ([[Experience#tasks]], desktop's log time dialog): the time
/// spent, what for, and the new remaining effort, filled with the old one
/// minus the time spent. [remaining] is the task's remaining effort in
/// hours; [tracksRemaining] whether the project has a `remaining` field.
Future<LoggedTime?> showLogTime(
  BuildContext context, {
  required num? remaining,
  required bool tracksRemaining,
}) => showModalBottomSheet<LoggedTime>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) =>
      _LogTime(remaining: remaining, tracksRemaining: tracksRemaining),
);

class _LogTime extends StatefulWidget {
  const _LogTime({required this.remaining, required this.tracksRemaining});

  final num? remaining;
  final bool tracksRemaining;

  @override
  State<_LogTime> createState() => _LogTimeState();
}

class _LogTimeState extends State<_LogTime> {
  final _spent = TextEditingController();
  final _note = TextEditingController();
  final _remaining = TextEditingController();

  @override
  void initState() {
    super.initState();
    for (final c in [_spent, _note, _remaining]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_spent, _note, _remaining]) {
      c.dispose();
    }
    super.dispose();
  }

  num? get _hours {
    final hours = parseEffort(_spent.text.trim());
    return hours == null || hours == 0 ? null : hours;
  }

  /// The old remaining effort minus the time spent.
  String get _suggested {
    final before = widget.remaining;
    if (before == null) return '';
    final left = before - (_hours ?? 0);
    return formatEffort(left < 0 ? 0 : left);
  }

  String? get _problem {
    if (_spent.text.trim().isNotEmpty && _hours == null) {
      return 'Write the time spent as hours or days, such as 2h or 0.5d.';
    }
    if (_remaining.text.trim().isNotEmpty &&
        parseEffort(_remaining.text.trim()) == null) {
      return 'Write what is left as hours or days.';
    }
    return null;
  }

  void _submit() {
    final hours = _hours;
    if (hours == null || _problem != null) return;
    final typed = _remaining.text.trim();
    final remaining = typed.isNotEmpty
        ? typed
        : (_suggested.isEmpty ? null : _suggested);
    Navigator.pop<LoggedTime>(context, (
      hours: hours,
      note: _note.text.trim(),
      remaining: widget.tracksRemaining ? remaining : null,
    ));
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      16,
      0,
      16,
      16 + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Log time', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Row(
          children: [
            SizedBox(
              width: 110,
              child: TextField(
                controller: _spent,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Time spent',
                  hintText: '2h',
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _note,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'What for',
                  hintText: 'Optional',
                ),
              ),
            ),
          ],
        ),
        if (widget.tracksRemaining)
          TextField(
            controller: _remaining,
            decoration: InputDecoration(
              labelText: 'Remaining',
              hintText: _suggested.isEmpty
                  ? 'Optional, such as 4h'
                  : _suggested,
              helperText: _suggested.isEmpty
                  ? null
                  : 'Left empty: $_suggested, what was left minus the time spent.',
            ),
          ),
        if (_problem case final problem?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              problem,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: _hours != null && _problem == null ? _submit : null,
            child: const Text('Log'),
          ),
        ),
      ],
    ),
  );
}
