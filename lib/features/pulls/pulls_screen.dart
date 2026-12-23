import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../contracts/clones.dart';
import '../../managers/pulls.dart';
import '../../managers/repository_session.dart';
import '../repositories/providers.dart';
import '../repository/changes_screen.dart';
import '../repository/work_provider.dart';
import '../../contracts/model.dart';
import 'new_pull_screen.dart';
import 'pull_screen.dart';

/// The pulls manager of a session: with fetching when it is a clone's.
Future<PullsManager> pullsOf(WidgetRef ref, RepositorySession session) async {
  final record = session.record;
  if (record == null) {
    return PullsManager(session: session, git: null, access: null);
  }
  final work = await ref.read(workProvider(record).future);
  final manager = await ref.read(repositoriesManagerProvider.future);
  return PullsManager(
    session: session,
    git: work.git,
    access: () => manager.accessFor(record.url, record.credential),
  );
}

/// **Pull requests** ([[Experience#pull-requests]], [[GM-20]]): open (with
/// drafts), merged and closed, with their open to-dos, as desktop's list;
/// those whose file is only on a branch are marked read-only.
class PullsScreen extends ConsumerStatefulWidget {
  const PullsScreen({super.key, required this.session, this.record});

  final RepositorySession session;
  final CloneRecord? record;

  @override
  ConsumerState<PullsScreen> createState() => _PullsScreenState();
}

class _PullsScreenState extends ConsumerState<PullsScreen> {
  late Future<(PullsManager, List<PullItem>)> _items = _load();
  var _filter = 'open';
  StreamSubscription<Object>? _changes;

  @override
  void initState() {
    super.initState();
    _changes = widget.session.changes.listen((_) {
      if (mounted) {
        setState(() {
          _items = _load();
        });
      }
    });
  }

  @override
  void dispose() {
    _changes?.cancel();
    super.dispose();
  }

  Future<(PullsManager, List<PullItem>)> _load() async {
    final pulls = await pullsOf(ref, widget.session);
    return (pulls, await pulls.list());
  }

  static bool _in(String filter, String status) => switch (filter) {
    'open' => status == 'open' || status == 'draft',
    _ => status == filter,
  };

  Future<void> _refresh() async {
    final record = widget.record;
    if (record == null) return;
    try {
      final report = await syncRepository(ref, record, widget.session);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(describeSync(report))));
      }
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  Future<void> _new() async {
    final loaded = await _items;
    final (pulls, items) = loaded;
    final tips = await widget.session.git.branchTips(max: 500);
    final names =
        <String>{
              for (final t in tips)
                if (t.remote)
                  t.name.substring(t.name.indexOf('/') + 1)
                else
                  t.name,
            }
            .where((n) => n != 'HEAD' && !n.startsWith('mobile/rescue/'))
            .toList()
          ..sort();
    if (!mounted) return;
    final opened = await Navigator.of(context).push<PullRequest>(
      MaterialPageRoute(
        builder: (_) => NewPullScreen(
          session: widget.session,
          branches: names,
          existing: [for (final i in items) i.pull],
        ),
      ),
    );
    if (opened == null || !mounted) return;
    // A block: setState must not return the Future.
    setState(() {
      _items = _load();
    });
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PullScreen(session: widget.session, pulls: pulls, pull: opened),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    floatingActionButton: widget.record == null
        ? null
        : FloatingActionButton(
            // The Tasks and Code tabs, kept alive beside this one, have buttons too.
            heroTag: 'new-pull',
            tooltip: 'New pull request',
            onPressed: _new,
            child: const Icon(Icons.add),
          ),
    appBar: AppBar(
      title: const Text('Pull requests'),
      actions: [
        if (widget.record != null)
          SyncBadge(record: widget.record!, session: widget.session),
      ],
    ),
    body: FutureBuilder(
      future: _items,
      builder: (context, snapshot) {
        final loaded = snapshot.data;
        if (loaded == null) {
          return snapshot.hasError
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text("Couldn't read them: ${snapshot.error}"),
                )
              : const Center(child: CircularProgressIndicator());
        }
        final (pulls, items) = loaded;
        int count(String filter) =>
            items.where((i) => _in(filter, i.pull.status)).length;
        final shown = [
          for (final item in items.reversed)
            if (_in(_filter, item.pull.status)) item,
        ];
        return RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: SegmentedButton<String>(
                  segments: [
                    ButtonSegment(
                      value: 'open',
                      label: Text('Open ${count('open')}'),
                    ),
                    ButtonSegment(
                      value: 'merged',
                      label: Text('Merged ${count('merged')}'),
                    ),
                    ButtonSegment(
                      value: 'closed',
                      label: Text('Closed ${count('closed')}'),
                    ),
                  ],
                  selected: {_filter},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() => _filter = s.first),
                ),
              ),
              if (shown.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('None here.'),
                ),
              for (final item in shown) _tile(context, pulls, item),
              for (final problem in pulls.problems)
                ListTile(
                  leading: Icon(
                    Icons.warning_amber,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  title: Text(problem.path),
                  subtitle: Text(
                    problem.branch == null
                        ? problem.message
                        : '${problem.message} (on ${problem.branch})',
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );

  Widget _tile(BuildContext context, PullsManager pulls, PullItem item) {
    final pull = item.pull;
    final theme = Theme.of(context);
    return ListTile(
      title: Text(pull.title.isEmpty ? pull.id : pull.title),
      subtitle: Text(
        [
          pull.id,
          if (pull.author.isNotEmpty) pull.author,
          '${pull.source} → ${pull.target}',
          if (pull.branch != null) 'on ${pull.branch}, read-only',
        ].join(' · '),
      ),
      leading: Icon(
        switch (pull.status) {
          'draft' => Icons.edit_note,
          'merged' => Icons.merge,
          'closed' => Icons.block,
          _ => Icons.call_split,
        },
        color: pull.status == 'open' ? theme.colorScheme.primary : null,
        semanticLabel: pull.status,
      ),
      trailing: item.openTodos == 0
          ? null
          : Chip(
              avatar: const Icon(Icons.check_box_outline_blank, size: 16),
              label: Text('${item.openTodos}'),
              visualDensity: VisualDensity.compact,
            ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              PullScreen(session: widget.session, pulls: pulls, pull: pull),
        ),
      ),
    );
  }
}
