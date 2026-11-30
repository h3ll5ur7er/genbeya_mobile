// US-18 · Fix one line of a file ([[User stories#us-18-fix-one-line-of-a-file]]).
import 'package:flutter_test/flutter_test.dart';
import 'package:genbeya_mobile/features/code/code_view_screen.dart';
import 'package:material_ui/material_ui.dart';

import 'support/story.dart';

const config = '{\n  "timeout": 30,\n  "retries": 3\n}\n';

Story story({bool commitsChosen = true}) => Story(
  commitsChosen: commitsChosen,
  code: {
    '.genbeya.yml': storySettings,
    'config/app.json': config,
    'README.md': '# Demo\n',
  },
);

Future<void> openConfig(WidgetTester tester, Story s) async {
  await tester.pumpWidget(s.app);
  await Story.settle(tester);
  await Story.tab(tester, 'Code');
  await tester.tap(find.text('config'));
  await Story.settle(tester);
  await tester.tap(find.text('app.json'));
  await Story.until(
    tester,
    () => find.byKey(const ValueKey('line-1')).evaluate().isNotEmpty,
    what: 'the file',
  );
}

Finder inCode(Finder finder) =>
    find.descendant(of: find.byType(CodeViewScreen), matching: finder);

void main() {
  withoutWebViews();

  testWidgets(
    'Edit, fix the value, Save: one commit, and the viewer shows it',
    (tester) async {
      final s = story();
      await s.setUp(tester);
      await openConfig(tester, s);
      await tester.tap(inCode(find.byTooltip('Edit')));
      await Story.settle(tester);
      final kit = FakeKit(tester)..ready();
      expect(kit.host.editing!.text, config);
      // Undo, find and replace are in the toolbar; formatting isn't, for code.
      expect(find.byTooltip('Find and replace'), findsOneWidget);
      expect(find.byTooltip('Bold'), findsNothing);

      kit.save(config.replaceFirst('30', '60'));
      await s.committed(tester, 'Edit config/app.json');
      expect(s.file('config/app.json'), config.replaceFirst('30', '60'));
      await Story.until(
        tester,
        () => find.text('Save').evaluate().isEmpty,
        what: 'the editor to close',
      );
      await Story.until(
        tester,
        () => find.textContaining('60').evaluate().isNotEmpty,
        what: 'the viewer to show the saved file',
      );
    },
  );

  testWidgets('the first edit of code asks where the commits go', (
    tester,
  ) async {
    final s = story(commitsChosen: false);
    await s.setUp(tester);
    await openConfig(tester, s);
    await tester.tap(inCode(find.byTooltip('Edit')));
    await Story.settle(tester);
    FakeKit(tester)
      ..ready()
      ..save(config.replaceFirst('3\n', '5\n'));
    await Story.settle(tester);
    expect(find.text('Where should your edits go?'), findsOneWidget);
    expect(find.textContaining('Files are part of the code'), findsOneWidget);
    await tester.tap(find.text('Commit to main'));
    await s.committed(tester, 'Edit config/app.json');
  });

  testWidgets('a new file, a rename and a deletion, each a commit', (
    tester,
  ) async {
    final s = story();
    await s.setUp(tester);
    await tester.pumpWidget(s.app);
    await Story.settle(tester);
    await Story.tab(tester, 'Code');
    await tester.tap(find.text('config'));
    await Story.settle(tester);

    await tester.tap(find.byTooltip('New file'));
    await Story.settle(tester);
    expect(find.widgetWithText(TextField, 'config/'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'config/ci.yml');
    await tester.tap(find.text('Create'));
    await s.committed(tester, 'Create config/ci.yml');
    expect(s.file('config/ci.yml'), '');

    // It opened; rename it.
    await tester.tap(inCode(find.byTooltip('More')));
    await Story.settle(tester);
    await tester.tap(find.text('Rename…'));
    await Story.settle(tester);
    await tester.enterText(find.byType(TextField).last, 'config/build.yml');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await s.committed(tester, 'Rename config/ci.yml to config/build.yml');
    final head = s.repo.commits[s.repo.refs['HEAD']]!;
    expect(head.containsKey('config/ci.yml'), isFalse);
    expect(head.containsKey('config/build.yml'), isTrue);

    await tester.tap(inCode(find.byTooltip('More')));
    await Story.settle(tester);
    await tester.tap(find.text('Delete…'));
    await Story.settle(tester);
    await tester.tap(find.text('Delete'));
    await s.committed(tester, 'Delete config/build.yml');
    expect(
      s.repo.commits[s.repo.refs['HEAD']]!.containsKey('config/build.yml'),
      isFalse,
    );
    expect(s.git.messages, [
      'Create config/ci.yml',
      'Rename config/ci.yml to config/build.yml',
      'Delete config/build.yml',
    ]);
  });
}
