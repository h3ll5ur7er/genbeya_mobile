import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../access/git/git_objects.dart';
import '../../access/kit/kit_host.dart';
import '../../contracts/model.dart';
import '../../engines/line_origins.dart';
import '../../engines/pull_requests.dart';
import '../../engines/remote_url.dart';
import '../../managers/pulls.dart';
import '../../managers/repositories_manager.dart' show defaultDepth;
import '../../managers/repository_session.dart';
import '../kit/kit_view.dart';
import '../repository/links.dart';
import '../repository/task_view_screen.dart';
import '../../managers/pull_writer.dart';
import '../repository/work_provider.dart';
import '../tasks/task_editing.dart';
import 'pull_file_screen.dart';

String _short(String? commit) => commit == null
    ? ''
    : commit.substring(0, commit.length < 7 ? commit.length : 7);

/// A pull request ([[Experience#pull-requests]], [[GM-20]]): the
/// **Conversation** (its branches, the reviewers' verdicts, **Ready to
/// merge?** condition by condition, the tasks it names and the file
/// rendered) and the **Files** it changes.
class PullScreen extends ConsumerStatefulWidget {
  const PullScreen({
    super.key,
    required this.session,
    required this.pulls,
    required this.pull,
  });

  final RepositorySession session;
  final PullsManager pulls;
  final PullRequest pull;

  @override
  ConsumerState<PullScreen> createState() => _PullScreenState();
}

class _PullScreenState extends ConsumerState<PullScreen> {
  /// The pull request as last saved or read.
  late PullRequest _pull = widget.pull;
  late Future<PullView> _view = widget.pulls.view(_pull);

  /// The reply being written, and where it goes: the topic or code range
  /// on that line of the body, or the discussion (null).
  final _draft = TextEditingController();
  int? _replyTo;
  String? _replyToTitle;
  var _saving = false;

  bool get _writable => widget.session.record != null;
  Future<Map<int, String?>>? _committers;
  late final KitHost _host;
  double _height = 120;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _host = KitHost(
      files: widget.session.kitFiles(),
      onHeight: (height) {
        if (mounted) setState(() => _height = height.clamp(60, 50000));
      },
      onFollow: (link) => followLink(context, widget.session, link),
      onToggle: (_, offset) async {
        final ticked = await _write((w) => w.toggle(_pull, offset));
        if (ticked == null && mounted) _showBody();
      },
    )..updateContext(widget.session.kitContext());
    _showBody();
  }

  void _showBody() => _host.show(
    KitMarkdown(
      area: 'pulls',
      path: _pull.path,
      source: _pull.body,
      hash: _pull.hash,
      checkboxes: _writable,
    ),
  );

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  /// Runs a review action and shows the pull request as saved. Where
  /// pull requests live in the checkout, the first one asks where commits
  /// go, as other edits do; onto a source branch there is nothing to ask.
  Future<PullRequest?> _write(
    Future<PullRequest?> Function(PullWriter writer) action,
  ) async {
    final record = widget.session.record;
    if (record == null || _saving) return null;
    setState(() => _saving = true);
    final scope = EditScope(context);
    Future<PullRequest?> run() async =>
        action(await scope.container.read(pullWriterProvider(record).future));
    final saved = _pull.branch == null
        ? await changeContent(scope, record, widget.session, 'pulls', run)
        : await changeOnBranch(scope, run);
    if (!mounted) return saved;
    setState(() {
      _saving = false;
      if (saved != null) {
        _pull = saved;
        _draft.clear();
        _replyTo = null;
        _replyToTitle = null;
      }
    });
    if (saved != null) {
      _showBody();
      _reload();
    }
    return saved;
  }

  Future<void> _send() async {
    final text = _draft.text.trim();
    if (text.isEmpty) return;
    await _write((w) => w.addReply(_pull, text, line: _replyTo));
  }

  Future<void> _verdict(String kind, PullView view) async {
    await _write(
      (w) => w.addVerdict(
        _pull,
        kind,
        text: _draft.text.trim(),
        commit: view.comparison.head,
      ),
    );
  }

  Future<void> _state(String action, PullView view) async {
    switch (action) {
      case 'close':
        await _write((w) => w.setStatus(_pull, 'closed'));
      case 'reopen':
        await _write((w) => w.setStatus(_pull, 'open'));
      case 'merged':
        await _write((w) => w.markMerged(_pull, view.comparison.target!));
    }
  }

  /// Whether the target has every commit of the source: then the merge was
  /// made, and it can be marked so (D10).
  static bool _mergedElsewhere(PullView view) =>
      view.comparison.head != null &&
      view.comparison.target != null &&
      view.comparison.ahead == 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _host.setTheme(dark: Theme.of(context).brightness == Brightness.dark);
  }

  void _reload() => setState(() {
    _view = widget.pulls.view(_pull);
    _committers = null;
  });

  Future<void> _fetch(PullView view) async {
    final record = widget.session.record;
    final host = record == null
        ? ''
        : parseRemote(record.url)?.host ?? record.url;
    final names = view.missing.join(' and ');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Fetch $names?'),
        content: Text(
          'This phone has only the branches it works on. Comparing ${view.pull.source} with '
          '${view.pull.target} needs $names from $host: the newest $defaultDepth commits, '
          'over the network the phone is on now, mobile data too. Every sync keeps fetching only '
          'what it did.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Fetch'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _work(() => widget.pulls.fetchBranches(view, depth: defaultDepth));
  }

  Future<void> _older() async {
    final record = widget.session.record;
    if (record == null) return;
    await _work(() async {
      final work = await ref.read(workProvider(record).future);
      await work.sync.fetchOlder(more: 200);
    });
  }

  Future<void> _work(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      await widget.session.load();
      _reload();
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text("Couldn't fetch: $error")));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pull = _pull;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(pull.id),
          actions: [
            if (_writable)
              FutureBuilder(
                future: _view,
                builder: (context, snapshot) {
                  final view = snapshot.data;
                  if (view == null) return const SizedBox.shrink();
                  return PopupMenuButton<String>(
                    tooltip: 'More',
                    onSelected: (action) => _state(action, view),
                    itemBuilder: (_) => [
                      if (_pull.status == 'open' || _pull.status == 'draft')
                        const PopupMenuItem(
                          value: 'close',
                          child: Text('Close'),
                        ),
                      if (_pull.status == 'closed')
                        const PopupMenuItem(
                          value: 'reopen',
                          child: Text('Reopen'),
                        ),
                      if (_pull.status != 'merged')
                        PopupMenuItem(
                          value: 'merged',
                          enabled: _mergedElsewhere(view),
                          child: Text(
                            _mergedElsewhere(view)
                                ? 'Mark merged'
                                : 'Mark merged (once ${_pull.target} has every commit)',
                          ),
                        ),
                    ],
                  );
                },
              ),
          ],
          bottom: TabBar(
            tabs: [
              const Tab(text: 'Conversation'),
              FutureBuilder(
                future: _view,
                builder: (_, s) => Tab(
                  text: s.data == null
                      ? 'Files'
                      : 'Files ${s.data!.comparison.files.length}',
                ),
              ),
            ],
          ),
        ),
        body: FutureBuilder(
          future: _view,
          builder: (context, snapshot) {
            final view = snapshot.data;
            if (view == null) {
              return snapshot.hasError
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text("Couldn't compare: ${snapshot.error}"),
                    )
                  : const Center(child: CircularProgressIndicator());
            }
            _committers ??= widget.pulls.committers(view);
            return Column(
              children: [
                Expanded(
                  child: TabBarView(
                    children: [
                      _conversation(context, view),
                      _files(context, view),
                    ],
                  ),
                ),
                if (_writable) _composer(context, view),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _conversation(BuildContext context, PullView view) {
    final theme = Theme.of(context);
    final pull = view.pull;
    final c = view.comparison;
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(text, style: theme.textTheme.titleMedium),
    );
    return ListView(
      key: const ValueKey('conversation'),
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(
            pull.title.isEmpty ? pull.id : pull.title,
            style: theme.textTheme.headlineSmall,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            [
              pull.status[0].toUpperCase() + pull.status.substring(1),
              '${pull.author.isEmpty ? 'Someone' : pull.author} wants to merge ${pull.source} into ${pull.target}',
              if (c.head != null && c.target != null)
                '${c.ahead} ahead, ${c.behind} behind',
              if (pull.branch != null)
                'its file is on ${pull.branch}, where replies are committed',
            ].join(' · '),
          ),
        ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.all(16),
            child: LinearProgressIndicator(),
          ),
        if (view.missing.isNotEmpty && !_busy)
          Card(
            margin: const EdgeInsets.all(16),
            child: ListTile(
              leading: const Icon(Icons.cloud_download_outlined),
              title: Text(
                'This phone doesn\'t have ${view.missing.join(' or ')} yet',
              ),
              subtitle: const Text(
                'Without them, approvals and conflicts can\'t be worked out.',
              ),
              trailing: widget.pulls.git == null
                  ? null
                  : FilledButton(
                      onPressed: () => _fetch(view),
                      child: const Text('Fetch'),
                    ),
            ),
          ),
        if (view.shallow && !_busy)
          Card(
            margin: const EdgeInsets.all(16),
            child: ListTile(
              leading: const Icon(Icons.history),
              title: const Text(
                'Where the branches meet is older than this clone\'s history',
              ),
              trailing: widget.session.record == null
                  ? null
                  : OutlinedButton(
                      onPressed: _older,
                      child: const Text('Fetch older'),
                    ),
            ),
          ),
        heading('Ready to merge?'),
        for (final gate in view.gates)
          ListTile(
            dense: true,
            leading: Icon(
              switch (gate.state) {
                'passed' => Icons.check_circle,
                'failed' => Icons.cancel,
                _ => Icons.help_outline,
              },
              color: switch (gate.state) {
                'passed' => Colors.green,
                'failed' => theme.colorScheme.error,
                _ => theme.colorScheme.outline,
              },
              semanticLabel: gate.state,
            ),
            title: Text(gate.text),
          ),
        if (view.approvals.reviewers.isNotEmpty ||
            view.approvals.waitingFor.isNotEmpty)
          heading('Reviewers'),
        for (final state in view.approvals.reviewers)
          _reviewer(context, view, state),
        for (final person in view.approvals.waitingFor)
          ListTile(
            dense: true,
            leading: const Icon(Icons.hourglass_empty),
            title: Text(person),
            subtitle: const Text('Waiting for a verdict'),
          ),
        if (view.tasks.isNotEmpty) heading('Tasks'),
        for (final task in view.tasks)
          ListTile(
            dense: true,
            leading: const Icon(Icons.task_alt),
            title: Text(task.title),
            subtitle: Text('${task.id} · ${task.status}'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    TaskViewScreen(session: widget.session, task: task),
              ),
            ),
          ),
        if (view.body.topics.isNotEmpty) heading('Review'),
        for (final topic in view.body.topics) ...[
          ListTile(
            dense: true,
            leading: const Icon(Icons.forum_outlined),
            title: Text(topic.title),
            subtitle: Text(
              topic.outcome != null
                  ? 'Outcome: ${topic.outcome}'
                  : topic.replies.isEmpty
                  ? 'No remarks on the topic as a whole'
                  : '${topic.replies.last.author}: ${topic.replies.last.text}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: _writable ? _replyButton(topic.line, topic.title) : null,
          ),
          for (final location in topic.locations)
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.only(left: 56, right: 16),
              title: Text(
                location.lines == null
                    ? location.path
                    : '${location.path} · ${location.lines!.from == location.lines!.to ? 'line ${location.lines!.from}' : 'lines ${location.lines!.from}–${location.lines!.to}'}',
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              ),
              subtitle: location.replies.isEmpty
                  ? (location.suggestion != null
                        ? const Text('Suggests a change.')
                        : null)
                  : Text(
                      '${location.replies.last.author}: ${location.replies.last.text}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
              trailing: _writable
                  ? _replyButton(
                      location.line,
                      '${topic.title}, ${location.path}',
                    )
                  : null,
            ),
        ],
        if (view.body.unreadable.isNotEmpty) ...[
          heading('Lines that can\'t be read'),
          for (final line in view.body.unreadable)
            ListTile(
              dense: true,
              leading: Icon(
                Icons.warning_amber,
                color: theme.colorScheme.error,
              ),
              title: Text(
                line,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
            ),
        ],
        const Divider(height: 32),
        SizedBox(
          height: _height,
          child: KitView(host: _host),
        ),
      ],
    );
  }

  Widget _reviewer(BuildContext context, PullView view, ReviewerState state) {
    final verdict = state.reply.verdict!;
    final at = verdict.revision == null
        ? ''
        : ' at ${_short(verdict.revision)}';
    final how = switch ((verdict.kind, state.approval)) {
      ('approved', 'effective') => 'Approved the change to merge$at',
      ('approved', 'stale') => 'Approved$at, but the code changed since',
      ('approved', _) => 'Approved a revision this repository doesn\'t have$at',
      ('requested changes', _) => 'Requested changes$at',
      _ => 'Withdrew the approval',
    };
    final theme = Theme.of(context);
    return FutureBuilder(
      future: _committers,
      builder: (context, snapshot) {
        final committers = snapshot.data;
        final record = verdictRecord(
          state.reply.author,
          known: committers != null && committers.containsKey(state.reply.line),
          committer: committers?[state.reply.line],
        );
        return ListTile(
          dense: true,
          leading: Icon(
            switch ((verdict.kind, state.approval)) {
              ('approved', 'effective') => Icons.check_circle,
              ('approved', _) => Icons.check_circle_outline,
              ('requested changes', _) => Icons.cancel,
              _ => Icons.remove_circle_outline,
            },
            color: verdict.kind == 'requested changes'
                ? theme.colorScheme.error
                : state.approval == 'effective'
                ? Colors.green
                : null,
          ),
          title: Text(state.person),
          subtitle: Text('$how. ${state.reply.date}\n$record'),
          isThreeLine: true,
        );
      },
    );
  }

  Future<bool> _commentOn(LineComment c) async {
    final saved = await _write(
      (w) => w.commentOn(
        _pull,
        path: c.path,
        lines: c.lines,
        revision: c.revision,
        title: c.title,
        topic: c.topic,
        comment: c.comment,
        suggestion: c.suggestion,
        todo: c.todo.isEmpty ? null : c.todo,
      ),
    );
    return saved != null;
  }

  Widget _replyButton(int line, String title) => IconButton(
    tooltip: 'Reply in $title',
    icon: const Icon(Icons.reply),
    onPressed: () => setState(() {
      _replyTo = line;
      _replyToTitle = title;
    }),
  );

  /// The reply box above the keyboard: a reply where it was asked for, or a
  /// verdict with the text typed so far. The button names the branch the
  /// commit goes onto when that isn't where pull requests live.
  Widget _composer(BuildContext context, PullView view) {
    final theme = Theme.of(context);
    final onBranch = _pull.branch;
    final head = view.comparison.head;
    return Material(
      elevation: 3,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_replyToTitle != null)
                InputChip(
                  label: Text(
                    'In $_replyToTitle',
                    overflow: TextOverflow.ellipsis,
                  ),
                  onDeleted: () => setState(() {
                    _replyTo = null;
                    _replyToTitle = null;
                  }),
                ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _draft,
                      minLines: 1,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        hintText: onBranch == null
                            ? 'Reply'
                            : 'Reply on $onBranch',
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  if (_saving)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else ...[
                    PopupMenuButton<String>(
                      tooltip: 'Verdict',
                      icon: const Icon(Icons.how_to_vote_outlined),
                      onSelected: (kind) => _verdict(kind, view),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'approved',
                          enabled: head != null,
                          child: Text(
                            head == null
                                ? 'Approve (fetch the branches first)'
                                : 'Approve at ${_short(head)}',
                          ),
                        ),
                        PopupMenuItem(
                          value: 'requested changes',
                          enabled: head != null,
                          child: Text(
                            head == null
                                ? 'Request changes (fetch the branches first)'
                                : 'Request changes at ${_short(head)}',
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'withdrew approval',
                          child: Text('Withdraw approval'),
                        ),
                        const PopupMenuItem(
                          value: 'requested review',
                          child: Text('Request review'),
                        ),
                      ],
                    ),
                    IconButton(
                      tooltip: onBranch == null ? 'Send' : 'Send on $onBranch',
                      icon: Icon(Icons.send, color: theme.colorScheme.primary),
                      onPressed: _send,
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _files(BuildContext context, PullView view) {
    final c = view.comparison;
    if (c.head == null || c.target == null || c.base == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Text(
          'The files show once both branches, and where they meet, are on this phone: see the conversation.',
        ),
      );
    }
    if (c.files.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Text('No file changes.'),
      );
    }
    final threads = <String, int>{};
    for (final topic in view.body.topics) {
      for (final location in topic.locations) {
        threads[location.path] = (threads[location.path] ?? 0) + 1;
      }
    }
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      children: [
        for (final file in c.files)
          ListTile(
            leading: CircleAvatar(
              radius: 14,
              backgroundColor: switch (file.status) {
                'A' => Colors.green.withValues(alpha: 0.2),
                'D' => scheme.errorContainer,
                _ => scheme.secondaryContainer,
              },
              child: Text(file.status, style: const TextStyle(fontSize: 12)),
            ),
            title: Text(file.path.substring(file.path.lastIndexOf('/') + 1)),
            subtitle: Text(
              file.oldPath == null
                  ? file.path
                  : '${file.oldPath} → ${file.path}',
            ),
            trailing: threads[file.path] == null
                ? null
                : Chip(
                    avatar: const Icon(Icons.chat_bubble_outline, size: 16),
                    label: Text('${threads[file.path]}'),
                    visualDensity: VisualDensity.compact,
                  ),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => PullFileScreen(
                  pulls: widget.pulls,
                  view: view,
                  file: file,
                  onComment: _writable ? _commentOn : null,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The threads of [view]'s review on [file], as desktop's Files tab places
/// them: under the last line of their range, titled by their topic, with
/// their latest reply; marked outdated when written at another commit.
List<({int line, String title, String text, bool outdated})> notesOf(
  PullView view,
  PullFile file,
) {
  final head = view.comparison.head;
  return [
    for (final topic in view.body.topics)
      for (final location in topic.locations)
        if (location.path == file.path && location.lines != null)
          () {
            final outdated =
                head != null &&
                location.revision != null &&
                !head.startsWith(location.revision!);
            final reply = location.replies.lastOrNull;
            var text = reply != null
                ? '${reply.author}: ${reply.text.replaceAll(RegExp(r'\s+'), ' ')}'
                : location.suggestion != null
                ? 'Suggests a change.'
                : '';
            if (text.length > 200) text = '${text.substring(0, 199)}…';
            return (
              line: location.lines!.to,
              title: '${topic.title}${outdated ? ' (outdated)' : ''}',
              text: text,
              outdated: outdated,
            );
          }(),
  ];
}
