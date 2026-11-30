import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../access/kit/kit_host.dart';
import '../../contracts/clones.dart';
import '../../managers/repository_model.dart' show fileHash;
import '../../managers/repository_session.dart';
import '../kit/editor_toolbar.dart';
import '../kit/kit_view.dart';
import '../tasks/task_editing.dart';

/// A file of the checkout in the kit's editor ([[Experience#code]], US-18):
/// the language's highlighting, undo, find and replace. Save commits
/// `Edit <path>`; true when it did.
class FileEditScreen extends ConsumerStatefulWidget {
  const FileEditScreen({
    super.key,
    required this.record,
    required this.session,
    required this.path,
    required this.text,
  });

  final CloneRecord record;
  final RepositorySession session;
  final String path;

  /// The file's text when it was opened.
  final String text;

  @override
  ConsumerState<FileEditScreen> createState() => _FileEditScreenState();
}

class _FileEditScreenState extends ConsumerState<FileEditScreen> {
  late final KitHost _host;
  late final String _hash = fileHash(widget.text);
  var _dirty = false;
  var _saving = false;
  var _saveFailed = false;

  bool get _markdown =>
      RegExp(r'\.(md|markdown)$', caseSensitive: false).hasMatch(widget.path);

  @override
  void initState() {
    super.initState();
    _host = KitHost(
      files: widget.session.kitFiles(),
      onEditorState: (state) {
        if (state.dirty != _dirty) setState(() => _dirty = state.dirty);
      },
      onSave: (_, text) => _save(text),
    )..updateContext(widget.session.kitContext());
    // The kit's protocol knows content areas only; for an editor the area
    // only tags checkbox toggles, which it doesn't send.
    _host.edit(
      KitEdit(area: 'wiki', path: widget.path, text: widget.text, hash: _hash),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _host.setTheme(dark: Theme.of(context).brightness == Brightness.dark);
  }

  bool get _changed => _dirty || _saveFailed;

  Future<void> _save(String text) async {
    if (_saving) return;
    setState(() => _saving = true);
    final done = await changeContent(
      EditScope(context),
      widget.record,
      widget.session,
      'code',
      () async {
        final files = await ref.read(fileWriterProvider(widget.record).future);
        await files.save(widget.path, _hash, text);
        return true;
      },
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saveFailed = done == null;
    });
    if (done != null) Navigator.of(context).pop(true);
  }

  Future<bool> _discard() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard your changes?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Discard'),
            ),
          ],
        ),
      ) ??
      false;

  void _command(String command) => command.startsWith('insert:')
      ? _host.command('insert', text: command.substring(7))
      : _host.command(command);

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_changed || _saving,
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop) return;
      if (await _discard() && context.mounted) Navigator.of(context).pop();
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(widget.path.substring(widget.path.lastIndexOf('/') + 1)),
        actions: [
          _saving
              ? const Padding(
                  padding: EdgeInsets.all(16),
                  child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : TextButton(
                  onPressed: _changed ? () => _host.command('save') : null,
                  child: const Text('Save'),
                ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(child: KitView(host: _host)),
            EditorToolbar(onCommand: _command, markdown: _markdown),
          ],
        ),
      ),
    ),
  );
}
