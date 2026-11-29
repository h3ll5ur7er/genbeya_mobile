// US-16 · Take meeting notes ([[User stories#us-16-take-meeting-notes]]).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/story.dart';

Story story() => Story(
  code: {
    '.genbeya.yml': storySettings,
    'docs/Home.md': '# Home\n\nSee [[Meetings]] and [[Retro notes]].\n',
    'docs/Meetings.md': '# Meetings\n',
    'tasks/DM-1.md': storyTask('DM-1', 'Write the plan', 'todo'),
  },
);

Future<void> wiki(WidgetTester tester, Story s) async {
  await tester.pumpWidget(s.app);
  await Story.settle(tester);
  await Story.tab(tester, 'Wiki');
  FakeKit(tester).ready();
}

void main() {
  withoutWebViews();

  testWidgets(
    'a new page: its name as typed, refused names explained, then notes saved',
    (tester) async {
      final s = story();
      await s.setUp(tester);
      await wiki(tester, s);
      FakeKit(tester).follow({'kind': 'file', 'path': 'docs/Meetings.md'});
      await Story.settle(tester);

      await tester.tap(find.byTooltip('More'));
      await Story.settle(tester);
      await tester.tap(find.text('New subpage'));
      await Story.settle(tester);
      // The name starts below the current page, as on desktop.
      expect(find.widgetWithText(TextField, 'Meetings/'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Meetings/../x');
      await Story.settle(tester);
      expect(
        find.text('Use letters, digits, spaces, dashes and / for nesting.'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), 'Meetings');
      await Story.settle(tester);
      expect(find.text('Meetings exists already.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Meetings/Planning');
      await Story.settle(tester);
      await tester.tap(find.text('Create'));
      await s.committed(tester, 'Create page Planning');
      expect(s.file('docs/Meetings/Planning.md'), '# Planning\n\n');

      // The new page is shown; its notes go in with the editor.
      await tester.tap(find.byTooltip('Edit'));
      await Story.settle(tester);
      final kit = FakeKit(tester)..ready();
      expect(kit.host.editing!.path, 'docs/Meetings/Planning.md');
      const notes =
          '# Planning\n\n- [ ] @ada sends the plan [[DM-1]] 2026-12-01\n';
      kit.save(notes);
      await s.committed(tester, 'Edit docs/Meetings/Planning.md');
      expect(s.file('docs/Meetings/Planning.md'), notes);

      // The item reaches the Today of the person it mentions: here, me.
      await Story.until(
        tester,
        () => find.text('Save').evaluate().isEmpty,
        what: 'the editor to close',
      );
      await Story.settle(tester); // The page's route slides back.
      await Story.tab(tester, 'Today');
      expect(find.textContaining('sends the plan'), findsWidgets);
    },
  );

  testWidgets('a red reference offers the page, named after it', (
    tester,
  ) async {
    final s = story();
    await s.setUp(tester);
    await wiki(tester, s);
    FakeKit(tester).follow({'kind': 'missing', 'title': 'Retro notes'});
    await Story.settle(tester);
    expect(find.text('New page'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Retro notes'), findsOneWidget);
    await tester.tap(find.text('Create'));
    await s.committed(tester, 'Create page Retro notes');
    expect(s.file('docs/Retro notes.md'), '# Retro notes\n\n');
  });
}
