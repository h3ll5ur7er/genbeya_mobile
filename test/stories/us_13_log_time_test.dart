// US-13 · Log the time at the end of the day
// ([[User stories#us-13-log-the-time-at-the-end-of-the-day]]), and the
// board's part of US-7 · Check where a milestone stands: the lock on
// blocked tasks, the mark on critical ones, a task's planning ([[GM-18]]).
import 'package:flutter_test/flutter_test.dart';
import 'package:genbeya_mobile/features/tasks/task_card.dart';
import 'package:genbeya_mobile/managers/task_views.dart' show today;
import 'package:material_ui/material_ui.dart';

import 'support/story.dart';

const _settings = '''name: Demo
taskPrefix: DM
fields:
  - name: estimate
    type: effort
  - name: remaining
    type: effort
  - name: depends_on
    type: text
people:
  - handle: ada
    name: Ada Lovelace
''';

void main() {
  withoutWebViews();

  Story story({String settings = _settings, bool logged = true}) => Story(
    code: {
      '.genbeya.yml': settings,
      'docs/Home.md': '# Home\n',
      'tasks/DM-1.md': storyTask(
        'DM-1',
        'Build the login',
        'in-progress',
        fields: 'estimate: 16h\nremaining: 6h\n',
        body: !logged ? '' : 'The form.\n\n## Time log\n\n- 2026-12-21 — Sam Rivera — 4h — The layout\n\n## Comments\n\n### Sam Rivera — 2026-12-21 18:00\n\nStarted.\n',
      ),
      'tasks/DM-2.md': storyTask(
        'DM-2',
        'Ship the release',
        'todo',
        fields: 'estimate: 1d\ndepends_on: [DM-1]\n',
      ),
      'tasks/DM-3.md': storyTask(
        'DM-3',
        'Write the notes',
        'todo',
        fields: 'estimate: 2h\n',
      ),
    },
  );

  Future<void> openTask(WidgetTester tester, Story s, String title) async {
    await tester.pumpWidget(s.app);
    await Story.settle(tester);
    await Story.tab(tester, 'Tasks');
    await tester.tap(find.text(title));
    await Story.settle(tester);
  }

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await Story.settle(tester);
  }

  testWidgets(
    'logging time adds one line and the remaining effort, in one commit',
    (tester) async {
      final s = story();
      await s.setUp(tester);
      final before = s.file('tasks/DM-1.md');
      await openTask(tester, s, 'Build the login');

      // The five numbers: 4h logged, 6h left, so 10h against a 16h budget.
      await scrollTo(tester, find.text('Log time'));
      expect(find.text('16h'), findsOneWidget);
      expect(find.text('4h'), findsOneWidget);
      expect(find.text('6h'), findsOneWidget);
      expect(find.text('10h'), findsOneWidget);
      expect(find.text('−6h'), findsOneWidget);
      expect(find.text('Blocks'), findsOneWidget);

      await tester.tap(find.text('Log time'));
      await Story.settle(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Time spent'),
        '2.5x',
      );
      await tester.pump();
      expect(
        find.text('Write the time spent as hours or days, such as 2h or 0.5d.'),
        findsOneWidget,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Time spent'),
        '2.5h',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'What for'),
        'Validation',
      );
      await tester.pump();
      // What was left minus the time spent, unless something else is written.
      expect(find.textContaining('Left empty: 3.5h'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Log'));
      await s.committed(tester, 'Update DM-1: Build the login');

      expect(s.git.messages, ['Update DM-1: Build the login']);
      final day = today();
      expect(
        s.file('tasks/DM-1.md'),
        before
            .replaceFirst('remaining: 6h', 'remaining: 3.5h')
            .replaceFirst(
              '— The layout\n',
              '— The layout\n- $day — Ada Lovelace — 2.5h — Validation\n',
            ),
      );
    },
  );

  testWidgets('the board marks blocked and critical tasks', (tester) async {
    final s = story();
    await s.setUp(tester);
    await tester.pumpWidget(s.app);
    await Story.settle(tester);
    await Story.tab(tester, 'Tasks');

    Finder on(String title, String mark) => find.descendant(
      of: find.ancestor(of: find.text(title), matching: find.byType(TaskCard)),
      matching: find.byKey(ValueKey(mark)),
    );
    // DM-2 waits for DM-1, which isn't done: both are on the critical path.
    expect(on('Ship the release', 'blocked'), findsOneWidget);
    expect(on('Build the login', 'blocked'), findsNothing);
    expect(on('Build the login', 'critical'), findsOneWidget);
    expect(on('Ship the release', 'critical'), findsOneWidget);
    // A lone task is trivially critical, so it isn't marked.
    expect(on('Write the notes', 'critical'), findsNothing);
  });

  testWidgets('a blocked task says by what, and opens it', (tester) async {
    final s = story();
    await s.setUp(tester);
    await openTask(tester, s, 'Ship the release');

    await scrollTo(tester, find.text('Blocked by'));
    expect(find.textContaining('On the critical path:'), findsOneWidget);
    await tester.tap(find.text('DM-1 · in-progress'));
    await Story.settle(tester);
    expect(find.text('Build the login'), findsWidgets);
  });

  testWidgets("a project that doesn't plan shows no planning and no Log time", (
    tester,
  ) async {
    // No planning field, and nobody has logged time yet.
    final s = story(settings: 'name: Demo\ntaskPrefix: DM\n', logged: false);
    await s.setUp(tester);
    await openTask(tester, s, 'Write the notes');

    expect(find.text('Log time'), findsNothing);
    expect(find.text('Planning'), findsNothing);
  });
}
