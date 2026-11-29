// US-15 · Fix a typo while reading ([[User stories#us-15-fix-a-typo-while-reading]]).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/story.dart';

const guide = '# Guide\n\nThe app runs on teh phone.\n';

Story story() => Story(
  code: {
    '.genbeya.yml': storySettings,
    'docs/Home.md': '# Home\n\nSee [[Guide]].\n',
    'docs/Guide.md': guide,
  },
);

Future<FakeKit> openGuide(WidgetTester tester, Story s) async {
  await tester.pumpWidget(s.app);
  await Story.settle(tester);
  await Story.tab(tester, 'Wiki');
  FakeKit(tester)
    ..ready()
    ..follow({'kind': 'file', 'path': 'docs/Guide.md'});
  await Story.settle(tester);
  await tester.tap(find.byTooltip('Edit'));
  await Story.settle(tester);
  return FakeKit(tester)..ready();
}

void main() {
  withoutWebViews();

  testWidgets(
    'Edit opens the Markdown; Save makes one commit and shows the page',
    (tester) async {
      final s = story();
      await s.setUp(tester);
      final kit = await openGuide(tester, s);
      expect(kit.host.editing!.path, 'docs/Guide.md');
      expect(kit.host.editing!.text, guide);

      kit.save(guide.replaceFirst('teh', 'the'));
      await s.committed(tester, 'Edit docs/Guide.md');
      expect(
        s.file('docs/Guide.md'),
        '# Guide\n\nThe app runs on the phone.\n',
      );
      expect(s.git.messages.where((m) => m.startsWith('Edit')), hasLength(1));
      // Back on the page.
      await Story.until(
        tester,
        () => find.text('Save').evaluate().isEmpty,
        what: 'the editor to close',
      );
      expect(find.byTooltip('Edit'), findsOneWidget);
    },
  );

  testWidgets('Cancel asks before throwing edits away', (tester) async {
    final s = story();
    await s.setUp(tester);
    final kit = await openGuide(tester, s);
    kit.editorState(dirty: true);
    await Story.settle(tester);

    await tester.pageBack();
    await Story.settle(tester);
    expect(find.text('Discard your changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await Story.settle(tester);
    expect(find.text('Save'), findsOneWidget);

    await tester.pageBack();
    await Story.settle(tester);
    await tester.tap(find.text('Discard'));
    await Story.settle(tester);
    expect(find.text('Save'), findsNothing);
    expect(s.git.messages, isEmpty);
  });

  testWidgets(
    'unsaved text survives leaving the app, and comes back on the page it was written on',
    (tester) async {
      final s = story();
      await s.setUp(tester);
      var kit = await openGuide(tester, s);
      final typed = guide.replaceFirst('teh', 'the');
      kit
        ..editorState(dirty: true)
        ..draft(typed);
      await Story.until(
        tester,
        () => File('${s.root.path}/drafts/demo.json').existsSync(),
        what: 'the draft to be kept',
      );

      // The app is gone (killed in the background) and opened again.
      await tester.pumpWidget(const SizedBox());
      await Story.settle(tester);
      kit = await openGuide(tester, s);
      await Story.until(
        tester,
        () => kit.host.editing?.text == typed,
        what: 'the draft back in the editor',
      );
      expect(find.textContaining('unsaved text from'), findsOneWidget);
      // Given back, it counts as unsaved: Save is on, and saving clears it.
      kit.save(typed);
      await s.committed(tester, 'Edit docs/Guide.md');
      expect(s.file('docs/Guide.md'), typed);
      await Story.until(
        tester,
        () =>
            !File('${s.root.path}/drafts/demo.json')
                .readAsStringSync()
                .contains('Guide'),
        what: 'the draft to go once saved',
      );
    },
  );

  testWidgets(
    'a draft on a version the page left behind is offered beside it, not written over it',
    (tester) async {
      final s = story();
      await s.setUp(tester);
      var kit = await openGuide(tester, s);
      kit
        ..editorState(dirty: true)
        ..draft('# Guide\n\nMy version.\n');
      await Story.until(
        tester,
        () => File('${s.root.path}/drafts/demo.json').existsSync(),
        what: 'the draft to be kept',
      );
      await tester.pumpWidget(const SizedBox());
      await Story.settle(tester);

      // Meanwhile the page changed: a teammate's edit came in with a sync.
      await tester.runAsync(() async {
        await s.writer.write(s.session.state!, {
          'docs/Guide.md': '# Guide\n\nTheir version.\n',
        }, 'Edit docs/Guide.md');
        await s.session.load();
      });
      kit = await openGuide(tester, s);
      expect(kit.host.editing!.text, '# Guide\n\nTheir version.\n');
      expect(
        find.textContaining('written on an older version'),
        findsOneWidget,
      );
      await tester.tap(find.text('Show it'));
      await Story.settle(tester);
      expect(find.text('# Guide\n\nMy version.\n'), findsOneWidget);
      await tester.tap(find.text('Discard it'));
      await Story.settle(tester);
      expect(find.textContaining('written on an older version'), findsNothing);
    },
  );
}
