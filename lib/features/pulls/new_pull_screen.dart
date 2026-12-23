import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../contracts/model.dart';
import '../../managers/repository_session.dart';
import '../tasks/task_editing.dart';

/// **New pull request** from a branch ([[GM-21]], desktop's pull dialog):
/// the source and target from the branches this clone has, a title, the
/// reviewers among the repository's people, and a description. The pull
/// request returned is the one opened.
class NewPullScreen extends ConsumerStatefulWidget {
  const NewPullScreen({
    super.key,
    required this.session,
    required this.branches,
    required this.existing,
  });

  final RepositorySession session;

  /// Branch names, local and the remote's without `origin/`.
  final List<String> branches;
  final List<PullRequest> existing;

  @override
  ConsumerState<NewPullScreen> createState() => _NewPullScreenState();
}

class _NewPullScreenState extends ConsumerState<NewPullScreen> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  String? _source;
  String? _target;
  final _reviewers = <String>{};
  var _saving = false;

  @override
  void initState() {
    super.initState();
    _title.addListener(() => setState(() {}));
    // From another branch into the default one, as desktop proposes.
    final main =
        widget.branches
            .where((b) => b == 'main' || b == 'master')
            .firstOrNull ??
        widget.branches.firstOrNull;
    _target = main;
    _source = widget.branches.where((b) => b != main).firstOrNull;
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  bool get _ready =>
      _source != null &&
      _target != null &&
      _source != _target &&
      _title.text.trim().isNotEmpty;

  Future<void> _open() async {
    final record = widget.session.record;
    if (record == null || !_ready || _saving) return;
    setState(() => _saving = true);
    final scope = EditScope(context);
    final input = PullInput(
      title: _title.text,
      status: 'open',
      source: _source!,
      target: _target!,
      reviewers: _reviewers.toList(),
      body: _body.text,
    );
    Future<PullRequest?> run() async {
      final writer = await scope.container.read(
        pullWriterProvider(record).future,
      );
      return writer.open(input, widget.existing);
    }

    final pulls = widget.session.state!.place;
    final onContentBranch =
        pulls.branch != null && pulls.areas['pulls']?.name == 'branch';
    final opened = onContentBranch
        ? await changeContent(scope, record, widget.session, 'pulls', run)
        : await changeOnBranch(scope, run);
    if (!mounted) return;
    setState(() => _saving = false);
    if (opened != null) Navigator.of(context).pop(opened);
  }

  @override
  Widget build(BuildContext context) {
    final people = [for (final p in widget.session.state!.people) p.name];
    DropdownButtonFormField<String> branch(
      String label,
      String? value,
      void Function(String?) changed,
    ) => DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final b in widget.branches)
          DropdownMenuItem(
            value: b,
            child: Text(b, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: changed,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('New pull request'),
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
                  onPressed: _ready ? _open : null,
                  child: const Text('Open'),
                ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          branch('Merge', _source, (v) => setState(() => _source = v)),
          branch('Into', _target, (v) => setState(() => _target = v)),
          if (_source != null && _source == _target)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'A branch can\'t be merged into itself.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 8),
          TextField(
            controller: _title,
            decoration: const InputDecoration(labelText: 'Title'),
            textCapitalization: TextCapitalization.sentences,
          ),
          const SizedBox(height: 16),
          Text('Reviewers', style: Theme.of(context).textTheme.titleSmall),
          Wrap(
            spacing: 8,
            children: [
              for (final person in people)
                FilterChip(
                  label: Text(person),
                  selected: _reviewers.contains(person),
                  onSelected: (on) => setState(
                    () =>
                        on ? _reviewers.add(person) : _reviewers.remove(person),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _body,
            decoration: const InputDecoration(
              labelText: 'Description',
              alignLabelWithHint: true,
            ),
            minLines: 4,
            maxLines: 12,
            textCapitalization: TextCapitalization.sentences,
          ),
        ],
      ),
    );
  }
}
