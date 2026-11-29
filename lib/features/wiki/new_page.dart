import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../access/kit/kit_host.dart';
import '../../contracts/clones.dart';
import '../../engines/wiki_engine.dart';
import '../../managers/repository_session.dart';
import '../tasks/task_editing.dart';

/// Desktop's **New page** ([[GM-16]], wiki-actions.ts `createPage`): asks
/// for a name, `/` nesting it, and creates the page with its title as the
/// heading, committed as `Create page <title>`. [initial] fills the name: a
/// red reference's title, or `Parent/` for a subpage. The page created, or
/// null.
Future<KitPage?> askNewPage(
  BuildContext context,
  CloneRecord record,
  RepositorySession session, {
  String initial = '',
}) => showDialog<KitPage>(
  context: context,
  builder: (_) =>
      _NewPageDialog(record: record, session: session, initial: initial),
);

class _NewPageDialog extends ConsumerStatefulWidget {
  const _NewPageDialog({
    required this.record,
    required this.session,
    required this.initial,
  });

  final CloneRecord record;
  final RepositorySession session;
  final String initial;

  @override
  ConsumerState<_NewPageDialog> createState() => _NewPageDialogState();
}

class _NewPageDialogState extends ConsumerState<_NewPageDialog> {
  late final _name = TextEditingController(text: widget.initial)
    ..selection = TextSelection.collapsed(offset: widget.initial.length);
  var _busy = false;

  String get _root => widget.session.state!.settings.wikiRoot;

  /// Why the name can't be created, as desktop says it; null when it can.
  String? get _problem {
    final name = _name.text;
    if (name.trim().isEmpty) return null;
    if (pageNameProblem(name) case final problem?) return problem;
    final path = pagePath(_root, name);
    if (wikiPages(widget.session.state!.wiki).contains(path)) {
      return '${pageName(path, _root)} exists already.';
    }
    return null;
  }

  bool get _ready => _name.text.trim().isNotEmpty && _problem == null;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (!_ready || _busy) return;
    setState(() => _busy = true);
    final scope = EditScope(context);
    final page = await changeContent(
      scope,
      widget.record,
      widget.session,
      'wiki',
      () async {
        final pages = await scope.container.read(
          pageWriterProvider(widget.record).future,
        );
        return pages.create(_name.text);
      },
    );
    if (!mounted) return;
    if (page != null) {
      Navigator.pop(context, page);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New page'),
    content: TextField(
      controller: _name,
      autofocus: true,
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _create(),
      decoration: InputDecoration(
        labelText: 'Page name',
        hintText: 'Architecture/Database',
        helperText:
            'Use / to nest pages. The page is saved as Markdown in $_root/.',
        helperMaxLines: 3,
        errorText: _problem,
        errorMaxLines: 3,
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _ready && !_busy ? _create : null,
        child: const Text('Create'),
      ),
    ],
  );
}
