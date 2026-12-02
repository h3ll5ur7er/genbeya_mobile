import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../contracts/clones.dart';
import '../../managers/repository_session.dart';
import '../code/files_screen.dart';
import '../pulls/pulls_screen.dart';
import '../repositories/repository_screen.dart';
import '../tasks/tasks_screen.dart';
import 'rescue_banner.dart';
import 'session_provider.dart';
import 'today_screen.dart';
import 'wiki_screen.dart';

/// Inside a repository: a bottom bar of its parts ([[Experience#navigation]]).
/// It opens on Today; pull requests and code join as they arrive.
class RepositoryShell extends ConsumerStatefulWidget {
  const RepositoryShell({super.key, required this.record});

  final CloneRecord record;

  @override
  ConsumerState<RepositoryShell> createState() => _RepositoryShellState();
}

class _RepositoryShellState extends ConsumerState<RepositoryShell> {
  /// The tab shown, by name, so it stays when Pulls joins.
  var _tab = 'Today';

  /// Whether the repository has a pull request file: then Pulls shows.
  var _hasPulls = false;
  RepositorySession? _watched;
  StreamSubscription<Object>? _changes;

  @override
  void dispose() {
    _changes?.cancel();
    super.dispose();
  }

  /// Looks for pull requests once per session, and after every change.
  void _watch(RepositorySession session) {
    if (identical(session, _watched)) return;
    _watched = session;
    _changes?.cancel();
    _changes = session.changes.listen((_) => _lookForPulls(session));
    _lookForPulls(session);
  }

  Future<void> _lookForPulls(RepositorySession session) async {
    try {
      final pulls = await (await pullsOf(ref, session)).list();
      if (mounted && pulls.isNotEmpty != _hasPulls) {
        setState(() => _hasPulls = pulls.isNotEmpty);
      }
    } on Object {
      // Without a readable pull request, the tab stays away.
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider(widget.record));
    return session.when(
      loading: () => Scaffold(
        appBar: AppBar(title: Text(widget.record.name)),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => Scaffold(
        appBar: AppBar(title: Text(widget.record.name)),
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Text("Couldn't read the repository: $error"),
        ),
      ),
      data: (session) {
        _watch(session);
        final tabs = <(String, IconData, Widget)>[
          (
            'Today',
            Icons.wb_sunny_outlined,
            TodayScreen(
              session: session,
              record: widget.record,
              active: _tab == 'Today',
            ),
          ),
          (
            'Wiki',
            Icons.menu_book_outlined,
            WikiScreen(session: session, record: widget.record),
          ),
          (
            'Tasks',
            Icons.view_kanban_outlined,
            TasksScreen(session: session, record: widget.record),
          ),
          if (_hasPulls)
            (
              'Pulls',
              Icons.call_split,
              PullsScreen(session: session, record: widget.record),
            ),
          (
            'Code',
            Icons.code,
            FilesScreen(session: session, record: widget.record),
          ),
          (
            'About',
            Icons.info_outline,
            RepositoryScreen(record: widget.record),
          ),
        ];
        final index = tabs.indexWhere((t) => t.$1 == _tab);
        return Scaffold(
          body: Column(
            children: [
              // Rescued edits, above every tab, until they're dealt with.
              SafeArea(
                bottom: false,
                child: RescueBanner(record: widget.record, session: session),
              ),
              Expanded(
                // A new session (another identity, say) starts every tab afresh.
                child: IndexedStack(
                  key: ObjectKey(session),
                  index: index < 0 ? 0 : index,
                  children: [
                    for (final (name, _, screen) in tabs)
                      KeyedSubtree(key: ValueKey(name), child: screen),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: index < 0 ? 0 : index,
            // Six parts fit a phone's width with the selected one named.
            labelBehavior: tabs.length > 5
                ? NavigationDestinationLabelBehavior.onlyShowSelected
                : NavigationDestinationLabelBehavior.alwaysShow,
            onDestinationSelected: (i) => setState(() => _tab = tabs[i].$1),
            destinations: [
              for (final (name, icon, _) in tabs)
                NavigationDestination(icon: Icon(icon), label: name),
            ],
          ),
        );
      },
    );
  }
}
