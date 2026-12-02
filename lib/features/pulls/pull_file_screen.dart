import 'package:material_ui/material_ui.dart';

import '../../access/git/git_objects.dart';
import '../../managers/pulls.dart';
import 'pull_screen.dart';

/// One file of a pull request as a unified diff ([[GM-20]]), the review's
/// threads under the last line of their ranges.
class PullFileScreen extends StatefulWidget {
  const PullFileScreen({
    super.key,
    required this.pulls,
    required this.view,
    required this.file,
  });

  final PullsManager pulls;
  final PullView view;
  final PullFile file;

  @override
  State<PullFileScreen> createState() => _PullFileScreenState();
}

class _PullFileScreenState extends State<PullFileScreen> {
  late final Future<FileDiff> _diff = widget.pulls.diff(
    widget.view,
    widget.file,
  );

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
      body: FutureBuilder(
        future: _diff,
        builder: (context, snapshot) {
          final diff = snapshot.data;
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
          Widget gutter(int? n) => SizedBox(
            width: 40,
            child: Text(
              n == null ? '' : '$n',
              textAlign: TextAlign.right,
              style: mono.copyWith(color: scheme.outline),
            ),
          );
          for (final hunk in diff.hunks) {
            rows.add(
              Container(
                color: scheme.surfaceContainerHighest,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(
                  hunk.header,
                  style: mono.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            );
            for (final line in hunk.lines) {
              rows.add(
                Container(
                  color: switch (line.origin) {
                    '+' => Colors.green.withValues(alpha: 0.15),
                    '-' => scheme.errorContainer.withValues(alpha: 0.5),
                    _ => null,
                  },
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      gutter(line.oldLine),
                      gutter(line.newLine),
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
                for (final note in notes.where((n) => n.line == line.newLine)) {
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
        },
      ),
    );
  }
}
