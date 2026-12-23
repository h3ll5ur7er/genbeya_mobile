import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../access/git/git_objects.dart';
import '../../engines/pull_requests.dart';
import '../../managers/pulls.dart';
import '../../managers/repository_model.dart' show textLimit;
import 'pull_screen.dart';

/// A comment on lines, as desktop's comment dialog returns it.
typedef LineComment = ({
  String path,
  ({int from, int to}) lines,
  String revision,
  int? topic,
  String title,
  String comment,
  String? suggestion,
  String todo,
});

/// One file of a pull request as a unified diff ([[GM-20]]), the review's
/// threads under the last line of their ranges; with [onComment], line
/// numbers to tap for a range and **Comment** on it ([[GM-21]]).
class PullFileScreen extends StatefulWidget {
  const PullFileScreen({
    super.key,
    required this.pulls,
    required this.view,
    required this.file,
    this.onComment,
  });

  final PullsManager pulls;
  final PullView view;
  final PullFile file;

  /// Saves a comment; true when it was.
  final Future<bool> Function(LineComment comment)? onComment;

  @override
  State<PullFileScreen> createState() => _PullFileScreenState();
}

class _PullFileScreenState extends State<PullFileScreen> {
  late final Future<FileDiff> _diff = widget.pulls.diff(
    widget.view,
    widget.file,
  );

  /// The rows chosen, as indexes into the diff's lines, in order.
  int? _from;
  int? _to;

  List<DiffLine> _rows(FileDiff diff) => [
    for (final h in diff.hunks) ...h.lines,
  ];

  void _tap(int row) => setState(() {
    if (_from == null || _from != _to) {
      _from = _to = row;
    } else if (_from == row) {
      _from = _to = null;
    } else if (row < _from!) {
      _from = row;
    } else {
      _to = row;
    }
  });

  /// The chosen lines as desktop takes them: lines of the source where any
  /// is one, at its head; only removed lines are lines of the base.
  ({({int from, int to}) lines, String revision})? _range(FileDiff diff) {
    if (_from == null) return null;
    final chosen = _rows(diff).sublist(_from!, _to! + 1);
    final added = [
      for (final l in chosen)
        if (l.origin != '-' && l.newLine != null) l.newLine!,
    ];
    final removed = [
      for (final l in chosen)
        if (l.origin == '-' && l.oldLine != null) l.oldLine!,
    ];
    final c = widget.view.comparison;
    if (added.isNotEmpty) {
      return (lines: (from: added.first, to: added.last), revision: c.head!);
    }
    if (removed.isNotEmpty) {
      return (
        lines: (from: removed.first, to: removed.last),
        revision: c.base!,
      );
    }
    return null;
  }

  Future<void> _comment(FileDiff diff) async {
    final range = _range(diff);
    final onComment = widget.onComment;
    if (range == null || onComment == null) return;
    final path = widget.file.path;
    final bytes = await widget.pulls.session.git.readFileAt(
      range.revision,
      path,
      textLimit,
    );
    final text = bytes == null
        ? ''
        : utf8
              .decode(bytes, allowMalformed: true)
              .split('\n')
              .sublist(range.lines.from - 1)
              .take(range.lines.to - range.lines.from + 1)
              .join('\n');
    if (!mounted) return;
    final lines = range.lines.from == range.lines.to
        ? 'L${range.lines.from}'
        : 'L${range.lines.from}-L${range.lines.to}';
    final result = await showDialog<_CommentResult>(
      context: context,
      builder: (_) => _CommentDialog(
        where: '$path#$lines',
        text: text,
        topics: [
          for (final t in widget.view.body.topics)
            (line: t.line, title: t.title),
        ],
      ),
    );
    if (result == null || !mounted) return;
    final saved = await onComment((
      path: path,
      lines: range.lines,
      revision: range.revision,
      topic: result.topic,
      title: result.title,
      comment: result.comment,
      suggestion: result.suggestion,
      todo: result.todo,
    ));
    if (saved && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final file = widget.file;
    final notes = notesOf(widget.view, file);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const mono = TextStyle(
      fontFamily: 'monospace',
      fontSize: 12.5,
      height: 1.35,
    );
    return FutureBuilder(
      future: _diff,
      builder: (context, snapshot) {
        final diff = snapshot.data;
        final range = diff == null ? null : _range(diff);
        return Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(file.path.substring(file.path.lastIndexOf('/') + 1)),
                Text(
                  file.oldPath == null
                      ? file.path
                      : '${file.oldPath} → ${file.path}',
                  style: theme.textTheme.bodySmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          bottomNavigationBar: range == null || widget.onComment == null
              ? null
              : SafeArea(
                  child: Material(
                    color: scheme.secondaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: 'Clear the selection',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() => _from = _to = null),
                          ),
                          Expanded(
                            child: Text(
                              range.lines.from == range.lines.to
                                  ? 'Line ${range.lines.from}'
                                  : 'Lines ${range.lines.from}–${range.lines.to}',
                            ),
                          ),
                          FilledButton.icon(
                            onPressed: () => _comment(diff!),
                            icon: const Icon(
                              Icons.add_comment_outlined,
                              size: 18,
                            ),
                            label: const Text('Comment'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
          body: () {
            if (diff == null) {
              return snapshot.hasError
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text("Couldn't show the diff: ${snapshot.error}"),
                    )
                  : const Center(child: CircularProgressIndicator());
            }
            if (diff.binary) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Text('A binary file: no lines to show.'),
              );
            }
            if (diff.hunks.isEmpty) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  file.status == 'R'
                      ? 'Renamed, its content unchanged.'
                      : 'No lines changed.',
                ),
              );
            }
            final rows = <Widget>[];
            var index = 0;
            Widget gutter(String side, int? n, int row) => InkWell(
              key: ValueKey('$side-$row'),
              onTap: widget.onComment == null ? null : () => _tap(row),
              child: SizedBox(
                width: 40,
                child: Text(
                  n == null ? '' : '$n',
                  textAlign: TextAlign.right,
                  style: mono.copyWith(color: scheme.outline),
                ),
              ),
            );
            for (final hunk in diff.hunks) {
              rows.add(
                Container(
                  color: scheme.surfaceContainerHighest,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Text(
                    hunk.header,
                    style: mono.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              );
              for (final line in hunk.lines) {
                final row = index++;
                final chosen = _from != null && row >= _from! && row <= _to!;
                rows.add(
                  Container(
                    key: ValueKey('line-$row'),
                    color: chosen
                        ? scheme.primaryContainer
                        : switch (line.origin) {
                            '+' => Colors.green.withValues(alpha: 0.15),
                            '-' => scheme.errorContainer.withValues(alpha: 0.5),
                            _ => null,
                          },
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        gutter('old', line.oldLine, row),
                        gutter('new', line.newLine, row),
                        SizedBox(
                          width: 16,
                          child: Text(
                            line.origin,
                            textAlign: TextAlign.center,
                            style: mono,
                          ),
                        ),
                        Expanded(child: Text(line.text, style: mono)),
                      ],
                    ),
                  ),
                );
                if (line.origin != '-' && line.newLine != null) {
                  for (final note in notes.where(
                    (n) => n.line == line.newLine,
                  )) {
                    rows.add(
                      Card(
                        margin: const EdgeInsets.fromLTRB(48, 4, 8, 8),
                        color: note.outdated
                            ? scheme.surfaceContainer
                            : scheme.secondaryContainer,
                        child: ListTile(
                          dense: true,
                          leading: const Icon(
                            Icons.chat_bubble_outline,
                            size: 18,
                          ),
                          title: Text(note.title),
                          subtitle: note.text.isEmpty ? null : Text(note.text),
                        ),
                      ),
                    );
                  }
                }
              }
            }
            return ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: rows,
            );
          }(),
        );
      },
    );
  }
}

typedef _CommentResult = ({
  int? topic,
  String title,
  String comment,
  String? suggestion,
  String todo,
});

/// What to say about lines, as desktop's comment dialog asks it: in a new
/// topic or an existing one, a comment, an optional suggestion made by
/// editing the lines (written as a `diff` of them), and an optional to-do.
class _CommentDialog extends StatefulWidget {
  const _CommentDialog({
    required this.where,
    required this.text,
    required this.topics,
  });

  final String where;
  final String text;
  final List<({int line, String title})> topics;

  @override
  State<_CommentDialog> createState() => _CommentDialogState();
}

class _CommentDialogState extends State<_CommentDialog> {
  int? _topic;
  final _title = TextEditingController();
  final _comment = TextEditingController();
  late final _edited = TextEditingController(text: widget.text);
  final _todo = TextEditingController();
  var _suggesting = false;

  @override
  void initState() {
    super.initState();
    for (final c in [_title, _comment, _edited, _todo]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_title, _comment, _edited, _todo]) {
      c.dispose();
    }
    super.dispose();
  }

  String? get _suggestion => _suggesting && _edited.text != widget.text
      ? suggestionDiff(widget.text, _edited.text)
      : null;

  bool get _ready =>
      (_topic != null || _title.text.trim().isNotEmpty) &&
      (_comment.text.trim().isNotEmpty ||
          _suggestion != null ||
          _todo.text.trim().isNotEmpty);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Comment on ${widget.where}', overflow: TextOverflow.ellipsis),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.topics.isNotEmpty)
            DropdownButtonFormField<int?>(
              initialValue: _topic,
              decoration: const InputDecoration(labelText: 'Topic'),
              items: [
                const DropdownMenuItem(value: null, child: Text('New topic')),
                for (final t in widget.topics)
                  DropdownMenuItem(
                    value: t.line,
                    child: Text(t.title, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) => setState(() => _topic = value),
            ),
          if (_topic == null)
            TextField(
              controller: _title,
              decoration: const InputDecoration(labelText: 'Topic title'),
              textCapitalization: TextCapitalization.sentences,
            ),
          TextField(
            controller: _comment,
            decoration: const InputDecoration(labelText: 'Comment'),
            minLines: 2,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Suggest a change'),
            value: _suggesting,
            onChanged: (value) => setState(() => _suggesting = value),
          ),
          if (_suggesting)
            TextField(
              controller: _edited,
              decoration: const InputDecoration(
                labelText: 'The lines, as they should be',
              ),
              minLines: 2,
              maxLines: 10,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            ),
          TextField(
            controller: _todo,
            decoration: const InputDecoration(
              labelText: 'To-do',
              hintText: 'Optional: what has to be done',
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _ready
            ? () => Navigator.pop(context, (
                topic: _topic,
                title: _title.text.trim(),
                comment: _comment.text.trim(),
                suggestion: _suggestion,
                todo: _todo.text.trim(),
              ))
            : null,
        child: const Text('Comment'),
      ),
    ],
  );
}
