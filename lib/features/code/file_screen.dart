import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../access/kit/kit_host.dart';
import '../../contracts/clones.dart';
import '../../engines/references.dart';
import '../../managers/repository_model.dart' show textLimit;
import '../../managers/repository_session.dart';
import '../tasks/task_editing.dart';
import 'code_view_screen.dart';
import 'file_edit_screen.dart';

/// Opens [path] ([[GM-17]]): from the Code tab, a reference or a link.
/// [lines] are selected; with [revision] it shows that version, read-only.
Future<void> openFile(
  BuildContext context,
  RepositorySession session,
  String path, {
  LineRange? lines,
  String? revision,
}) {
  final record = session.record;
  if (record != null && revision == null) {
    ProviderScope.containerOf(context, listen: false)
        .read(recentFilesProvider(record).future)
        .then((recent) => recent.opened(path))
        .ignore();
  }
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => FileScreen(
        session: session,
        path: path,
        lines: lines,
        revision: revision,
      ),
    ),
  );
}

/// A file with what can be done to it: **Edit**, **Rename…**, **Delete…**
/// and **Copy path**, when it is a file of the checkout of a clone (not a
/// version pinned by a reference).
class FileScreen extends ConsumerStatefulWidget {
  const FileScreen({
    super.key,
    required this.session,
    required this.path,
    this.lines,
    this.revision,
  });

  final RepositorySession session;
  final String path;
  final LineRange? lines;
  final String? revision;

  @override
  ConsumerState<FileScreen> createState() => _FileScreenState();
}

class _FileScreenState extends ConsumerState<FileScreen> {
  late String _path = widget.path;

  /// Bumped after a save, so the viewer reads the file again.
  var _version = 0;

  RepositorySession get _session => widget.session;
  CloneRecord? get _record => _session.record;

  bool get _changeable => _record != null && widget.revision == null;

  Future<void> _edit() async {
    final record = _record!;
    final String text;
    try {
      text = await _session.readText(_path);
    } on KitReadException catch (error) {
      return _say(error.message);
    }
    final file = _session.state!.codeFiles
        .where((f) => f.path == _path)
        .firstOrNull;
    if (file != null && file.size > textLimit) {
      return _say('Files larger than 2 MB are not edited on the phone.');
    }
    if (!mounted) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => FileEditScreen(
          record: record,
          session: _session,
          path: _path,
          text: text,
        ),
      ),
    );
    if (saved == true && mounted) setState(() => _version++);
  }

  Future<void> _rename() async {
    final record = _record!;
    final to = await askPath(
      context,
      title: 'Rename',
      action: 'Rename',
      initial: _path,
    );
    if (to == null || to == _path || !mounted) return;
    final scope = EditScope(context);
    final done = await changeContent(scope, record, _session, 'code', () async {
      final files = await scope.container.read(
        fileWriterProvider(record).future,
      );
      await files.rename(_path, to);
      return true;
    });
    if (done == null || !mounted) return;
    final from = _path;
    setState(() {
      _path = to;
      _version++;
    });
    final recent = await ref.read(recentFilesProvider(record).future);
    await recent.moved(from, to);
  }

  Future<void> _delete() async {
    final record = _record!;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete $_path?'),
        content: const Text(
          'The deletion is a commit; the file stays in the history.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final scope = EditScope(context);
    final done = await changeContent(scope, record, _session, 'code', () async {
      final files = await scope.container.read(
        fileWriterProvider(record).future,
      );
      await files.delete(_path);
      return true;
    });
    if (done == null || !mounted) return;
    final recent = await ref.read(recentFilesProvider(record).future);
    await recent.moved(_path, null);
    scope.say('Deleted $_path.');
    if (mounted) Navigator.of(context).pop();
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) => CodeViewScreen(
    key: ValueKey('$_path@$_version'),
    session: _session,
    path: _path,
    lines: _version == 0 ? widget.lines : null,
    revision: widget.revision,
    actions: [
      if (_changeable)
        IconButton(
          tooltip: 'Edit',
          icon: const Icon(Icons.edit_outlined),
          onPressed: _edit,
        ),
      PopupMenuButton<String>(
        tooltip: 'More',
        onSelected: (action) => switch (action) {
          'rename' => _rename(),
          'delete' => _delete(),
          _ => Clipboard.setData(
            ClipboardData(text: _path),
          ).then((_) => _say('Copied $_path')),
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'path', child: Text('Copy path')),
          if (_changeable) ...[
            const PopupMenuItem(value: 'rename', child: Text('Rename…')),
            const PopupMenuItem(value: 'delete', child: Text('Delete…')),
          ],
        ],
      ),
    ],
  );
}

/// Asks for a file path in the repository; null when cancelled. The
/// writer checks it again.
Future<String?> askPath(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
}) => showDialog<String>(
  context: context,
  builder: (context) {
    final controller = TextEditingController(text: initial)
      ..selection = TextSelection.collapsed(offset: initial.length);
    return AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Path',
          hintText: 'src/app.ts',
          helperText: 'From the repository\'s root; / makes folders.',
        ),
        onSubmitted: (value) => Navigator.pop(context, value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text.trim()),
          child: Text(action),
        ),
      ],
    );
  },
);
