import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../contracts/clones.dart';
import '../../contracts/model.dart';
import '../../engines/file_tree.dart';
import '../../managers/repository_model.dart';
import '../../managers/repository_session.dart';
import '../repository/changes_screen.dart';
import '../tasks/task_editing.dart';
import 'file_screen.dart';

/// Matches shown for a filter, at most.
const _matchLimit = 200;

/// **Code** ([[Experience#code]], [[GM-17]]): the checkout's files, one
/// folder at a time, a filter over every path, and the files opened lately
/// first; **New file** in the folder shown.
class FilesScreen extends ConsumerStatefulWidget {
  const FilesScreen({super.key, required this.session, this.record});

  final RepositorySession session;
  final CloneRecord? record;

  @override
  ConsumerState<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends ConsumerState<FilesScreen> {
  final _filter = TextEditingController();
  var _folder = '';
  List<String> _recent = const [];
  StreamSubscription<Object>? _changes;

  RepositoryState? _treeOf;
  List<FileNode> _tree = const [];

  RepositorySession get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _filter.addListener(() => setState(() {}));
    _changes = _session.changes.listen((_) {
      if (mounted) setState(() {});
      _loadRecent();
    });
    _loadRecent();
  }

  @override
  void dispose() {
    _changes?.cancel();
    _filter.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    final record = widget.record;
    if (record == null) return;
    try {
      final recent = await (await ref.read(recentFilesProvider(record).future))
          .list();
      if (mounted) setState(() => _recent = recent);
    } on Object {
      // Recent files are a convenience.
    }
  }

  List<FileNode> get _nodes {
    final state = _session.state!;
    if (!identical(state, _treeOf)) {
      _treeOf = state;
      _tree = buildFileTree([for (final f in state.codeFiles) f.path]);
    }
    if (_folder.isEmpty) return _tree;
    return findNode(_tree, _folder)?.children ?? const [];
  }

  Future<void> _open(String path) async {
    await openFile(context, _session, path);
    _loadRecent();
  }

  Future<void> _newFile() async {
    final record = widget.record;
    if (record == null) return;
    final path = await askPath(
      context,
      title: 'New file',
      action: 'Create',
      initial: _folder.isEmpty ? '' : '$_folder/',
    );
    if (path == null || path.isEmpty || !mounted) return;
    final scope = EditScope(context);
    final done = await changeContent(scope, record, _session, 'code', () async {
      final files = await scope.container.read(
        fileWriterProvider(record).future,
      );
      await files.create(path);
      return true;
    });
    if (done != null && mounted) await _open(path);
  }

  @override
  Widget build(BuildContext context) {
    final query = _filter.text.trim().toLowerCase();
    final paths = {for (final f in _session.state!.codeFiles) f.path};
    return PopScope(
      canPop: _folder.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _folder = _parent(_folder));
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Code'),
          actions: [
            if (widget.record != null)
              SyncBadge(record: widget.record!, session: _session),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(56),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: TextField(
                controller: _filter,
                decoration: InputDecoration(
                  hintText: 'Filter ${paths.length} files',
                  prefixIcon: const Icon(Icons.filter_list),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear the filter',
                          icon: const Icon(Icons.close),
                          onPressed: _filter.clear,
                        ),
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
          ),
        ),
        floatingActionButton: widget.record == null
            ? null
            : FloatingActionButton(
                // The Tasks tab, kept alive beside this one, has a button too.
                heroTag: 'new-file',
                tooltip: 'New file',
                onPressed: _newFile,
                child: const Icon(Icons.note_add_outlined),
              ),
        body: query.isNotEmpty ? _matches(paths, query) : _browse(paths),
      ),
    );
  }

  Widget _matches(Set<String> paths, String query) {
    // Names that match first, then paths, each in tree order.
    String name(String path) => path.substring(path.lastIndexOf('/') + 1);
    final byName = [
      for (final p in paths)
        if (name(p).toLowerCase().contains(query)) p,
    ]..sort();
    final byPath = [
      for (final p in paths)
        if (!name(p).toLowerCase().contains(query) &&
            p.toLowerCase().contains(query))
          p,
    ]..sort();
    final all = [...byName, ...byPath];
    if (all.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Text('No file matches.'),
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 88),
      children: [
        for (final path in all.take(_matchLimit))
          _fileTile(path, showPath: true),
        if (all.length > _matchLimit)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '${all.length - _matchLimit} more: type more of the name.',
            ),
          ),
      ],
    );
  }

  Widget _browse(Set<String> paths) {
    final theme = Theme.of(context);
    final recent = [
      for (final p in _recent)
        if (paths.contains(p)) p,
    ];
    final nodes = _nodes;
    return ListView(
      padding: const EdgeInsets.only(bottom: 88),
      children: [
        if (_folder.isNotEmpty)
          ListTile(
            leading: const Icon(Icons.arrow_upward),
            title: Text(_folder),
            subtitle: const Text('Up a folder'),
            onTap: () => setState(() => _folder = _parent(_folder)),
          ),
        if (_folder.isEmpty && recent.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text('Recent', style: theme.textTheme.titleSmall),
          ),
          for (final path in recent) _fileTile(path, showPath: true),
          const Divider(),
        ],
        if (nodes.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('No files here.'),
          ),
        for (final node in nodes)
          node.children != null
              ? ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(node.name),
                  trailing: Text('${node.children!.length}'),
                  onTap: () => setState(() => _folder = node.path),
                )
              : _fileTile(node.path),
      ],
    );
  }

  Widget _fileTile(String path, {bool showPath = false}) {
    final name = path.substring(path.lastIndexOf('/') + 1);
    return ListTile(
      leading: const Icon(Icons.description_outlined),
      title: Text(name),
      subtitle: showPath && path.contains('/')
          ? Text(path.substring(0, path.lastIndexOf('/')))
          : null,
      onTap: () => _open(path),
    );
  }

  static String _parent(String folder) =>
      folder.contains('/') ? folder.substring(0, folder.lastIndexOf('/')) : '';
}
