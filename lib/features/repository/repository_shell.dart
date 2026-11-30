import '../code/files_screen.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../contracts/clones.dart';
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
  var _tab = 0;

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
      data: (session) => Scaffold(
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
                index: _tab,
                children: [
                  TodayScreen(
                    session: session,
                    record: widget.record,
                    active: _tab == 0,
                  ),
                  WikiScreen(session: session, record: widget.record),
                  TasksScreen(session: session, record: widget.record),
                  FilesScreen(session: session, record: widget.record),
                  RepositoryScreen(record: widget.record),
                ],
              ),
            ),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (tab) => setState(() => _tab = tab),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.wb_sunny_outlined),
              label: 'Today',
            ),
            NavigationDestination(
              icon: Icon(Icons.menu_book_outlined),
              label: 'Wiki',
            ),
            NavigationDestination(
              icon: Icon(Icons.view_kanban_outlined),
              label: 'Tasks',
            ),
            NavigationDestination(icon: Icon(Icons.code), label: 'Code'),
            NavigationDestination(
              icon: Icon(Icons.info_outline),
              label: 'About',
            ),
          ],
        ),
      ),
    );
  }
}
