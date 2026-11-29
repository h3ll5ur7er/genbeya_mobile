import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../access/kit/kit_host.dart';
import '../../contracts/clones.dart';
import '../../managers/drafts.dart';
import '../../managers/repository_session.dart';
import '../../managers/repository_model.dart' show fileHash;
import '../kit/editor_toolbar.dart';
import '../kit/kit_view.dart';
import '../repositories/format.dart';
import '../tasks/task_editing.dart';
import 'add_photo.dart';

/// A wiki page's Markdown in the kit's editor ([[Experience#wiki]],
/// [[GM-16]]): the toolbar above the keyboard, **Preview** by swipe or
/// button, and the text kept as a draft while typing pauses, so it
/// survives the app being sent away. Saving commits `Edit <path>`; the page
/// returned is the saved one.
class PageEditScreen extends ConsumerStatefulWidget {
  const PageEditScreen({
    super.key,
    required this.record,
    required this.session,
    required this.page,
  });

  final CloneRecord record;
  final RepositorySession session;
  final KitPage page;

  @override
  ConsumerState<PageEditScreen> createState() => _PageEditScreenState();
}

class _PageEditScreenState extends ConsumerState<PageEditScreen> {
  late final KitHost _editor;
  late final KitHost _preview;
  final _pages = PageController();
  var _shown = 0;

  /// The editor's text as the kit last sent it (a draft), else the page's.
  late String _text = widget.page.content;
  var _dirty = false;
  var _saving = false;

  /// A draft given back on opening, or a save that didn't go through: the
  /// kit counts its text as saved then, so the screen keeps it unsaved.
  var _unsaved = false;

  /// Photos added and not committed yet, by path: they go with the save,
  /// when the text still shows them.
  final _images = <String, Uint8List>{};

  /// A draft written on an older version of the page, offered beside it.
  Draft? _older;
  var _opened = false;

  String get _path => widget.page.path;

  Future<Drafts> get _drafts => ref.read(draftsProvider(widget.record).future);

  @override
  void initState() {
    super.initState();
    _editor = KitHost(
      files: widget.session.kitFiles(),
      onEditorState: (state) {
        if (state.dirty != _dirty) setState(() => _dirty = state.dirty);
      },
      onDraft: (edit, text) {
        _text = text;
        _drafts.then((d) => d.keep(_path, edit.hash, text, images: _images));
        if (_shown == 1) _showPreview();
      },
      onSave: (_, text) => _save(text),
    )..updateContext(widget.session.kitContext());
    _preview = KitHost(files: _PendingFiles(widget.session.kitFiles(), _images))
      ..updateContext(widget.session.kitContext());
    _open();
  }

  Future<void> _open() async {
    final page = widget.page;
    Draft? draft;
    try {
      draft = await (await _drafts).of(_path);
    } on Object {
      // Without drafts the page opens as it is.
    }
    var text = page.content;
    if (draft != null && draft.text != page.content) {
      if (draft.baseHash == page.hash) {
        text = draft.text;
        _unsaved = true;
        _images.addAll(draft.images);
      } else {
        _older = draft;
      }
    }
    _text = text;
    _editor.edit(
      KitEdit(area: 'wiki', path: _path, text: text, hash: page.hash),
    );
    if (!mounted) return;
    setState(() => _opened = true);
    if (_unsaved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Your unsaved text from ${formatAgo(draft!.at)} is back.',
          ),
        ),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dark = Theme.of(context).brightness == Brightness.dark;
    _editor.setTheme(dark: dark);
    _preview.setTheme(dark: dark);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  bool get _changed => _dirty || _unsaved;

  Future<void> _save(String text) async {
    if (_saving) return;
    setState(() => _saving = true);
    final saved = await changeContent(
      EditScope(context),
      widget.record,
      widget.session,
      'wiki',
      () async {
        final pages = await ref.read(pageWriterProvider(widget.record).future);
        return pages.save(_path, widget.page.hash, text, images: _images);
      },
    );
    final drafts = await _drafts;
    if (saved != null) {
      await drafts.drop(_path);
    } else {
      // Not saved: the text stays, here and as a draft on its version.
      await drafts.keep(_path, widget.page.hash, text, images: _images);
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _unsaved = saved == null;
    });
    if (saved != null) Navigator.of(context).pop(saved);
  }

  Future<bool> _discard() async {
    final discard =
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
    if (discard) await (await _drafts).drop(_path);
    return discard;
  }

  void _command(String command) => command.startsWith('insert:')
      ? _editor.command('insert', text: command.substring(7))
      : _editor.command(command);

  Future<void> _photo() async {
    final photo = await addPhoto(
      context,
      ref,
      session: widget.session,
      page: _path,
      pending: _images.keys.toSet(),
    );
    if (photo == null || !mounted) return;
    setState(() {
      _images[photo.path] = photo.bytes;
      _unsaved = true;
    });
    _editor.command('insert', text: photo.reference);
    await (await _drafts).keep(_path, widget.page.hash, _text, images: _images);
  }

  void _showPreview() => _preview.show(
    KitPage(
      path: _path,
      title: widget.page.title,
      content: _text,
      hash: fileHash(_text),
    ),
  );

  void _go(int page) {
    _pages.animateToPage(
      page,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  void _showOlder(Draft draft) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.8,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Unsaved text from ${formatAgo(draft.at)}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  'Written on an older version of this page. Copy what you need into the page; '
                  'it is not written over the new version.',
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: SelectableText(
                    draft.text,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Row(
                  children: [
                    TextButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: draft.text));
                        Navigator.pop(context);
                      },
                      icon: const Icon(Icons.copy, size: 18),
                      label: const Text('Copy all'),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () {
                        Navigator.pop(context);
                        _dropOlder();
                      },
                      child: const Text('Discard it'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _dropOlder() async {
    await (await _drafts).drop(_path);
    if (mounted) setState(() => _older = null);
  }

  @override
  Widget build(BuildContext context) {
    final older = _older;
    return PopScope(
      canPop: !_changed || _saving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _discard() && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.page.title),
          actions: [
            IconButton(
              tooltip: _shown == 0 ? 'Preview' : 'Edit',
              icon: Icon(
                _shown == 0 ? Icons.visibility_outlined : Icons.edit_outlined,
              ),
              onPressed: () => _go(_shown == 0 ? 1 : 0),
            ),
            _saving
                ? const Padding(
                    padding: EdgeInsets.all(16),
                    child: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : TextButton(
                    // The kit answers with the text, which [_save] writes.
                    onPressed: _changed ? () => _editor.command('save') : null,
                    child: const Text('Save'),
                  ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              if (older != null)
                MaterialBanner(
                  content: Text(
                    'You have unsaved text from ${formatAgo(older.at)}, written on an older version of this page.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: _dropOlder,
                      child: const Text('Discard'),
                    ),
                    TextButton(
                      onPressed: () => _showOlder(older),
                      child: const Text('Show it'),
                    ),
                  ],
                ),
              Expanded(
                child: !_opened
                    ? const Center(child: CircularProgressIndicator())
                    : PageView(
                        controller: _pages,
                        onPageChanged: (page) {
                          setState(() => _shown = page);
                          if (page == 1) _showPreview();
                        },
                        children: [
                          KitView(host: _editor),
                          KitView(host: _preview),
                        ],
                      ),
              ),
              if (_shown == 0)
                EditorToolbar(onCommand: _command, onPhoto: _photo),
            ],
          ),
        ),
      ),
    );
  }
}

/// The page's files for the preview, with the photos not committed yet.
class _PendingFiles implements KitFiles {
  _PendingFiles(this._files, this._pending);

  final KitFiles _files;
  final Map<String, Uint8List> _pending;

  @override
  Future<Uint8List> image(String path) async =>
      _pending[path] ?? await _files.image(path);

  @override
  Future<String> file(String path) => _files.file(path);

  @override
  Future<String> fileAt(String path, String revision) =>
      _files.fileAt(path, revision);

  @override
  Future<String> planHistory(String? baseline) => _files.planHistory(baseline);
}
