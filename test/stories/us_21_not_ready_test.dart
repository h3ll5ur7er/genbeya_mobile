// US-21 · See why a pull request isn't ready ([[User stories#us-21-see-why-a-pull-request-isnt-ready]]),
// with the parts of US-19 and US-20 that reading a pull request covers.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/pull_story.dart';
import 'support/story.dart';

void main() {
  withoutWebViews();

  testWidgets(
    'Ready to merge? lists each condition; each reviewer their latest verdict, and who committed it',
    (tester) async {
      final s = story();
      await s.setUp(tester);
      branches(s);
      await openPull(tester, s);

      expect(find.textContaining('2 ahead, 0 behind'), findsOneWidget);
      expect(
        find.text('1 of 2 approvals (1 stale: code changed since)'),
        findsOneWidget,
      );
      expect(find.text('Changes requested by Alex'), findsOneWidget);
      expect(find.text('2 open to-dos'), findsOneWidget);
      expect(find.text('Merges into main cleanly'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Waiting for a verdict'),
        200,
        scrollable: conversation(),
      );
      expect(
        find.textContaining('Approved the change to merge at bbbbbbb'),
        findsOneWidget,
      );
      expect(find.textContaining('but the code changed since'), findsOneWidget);
      expect(
        find.textContaining('Requested changes at aaaaaaa'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Recorded for Frank, but committed by Sam.'),
        findsOneWidget,
      );
      expect(find.text('kim'), findsOneWidget);

      // The task it names opens.
      await tester.scrollUntilVisible(
        find.text('DM-1 · review'),
        200,
        scrollable: conversation(),
      );
      expect(find.text('DM-1 · review'), findsOneWidget);
    },
  );

  testWidgets(
    "a file's diff shows the review's thread under its line, outdated when written at another commit",
    (tester) async {
      final s = story();
      await s.setUp(tester);
      branches(s);
      await openPull(tester, s);
      await tester.tap(find.text('Files 1'));
      await Story.settle(tester);
      expect(find.text('src/auth.ts'), findsOneWidget);
      await tester.tap(find.text('auth.ts'));
      await Story.until(
        tester,
        () => find.text('await b').evaluate().isNotEmpty,
        what: 'the diff',
      );
      expect(find.text('Await the verifier (outdated)'), findsOneWidget);
      expect(find.text('Alex: Await it here.'), findsOneWidget);
    },
  );

  testWidgets('a branch the phone lacks is fetched when asked, not before', (
    tester,
  ) async {
    final s = story();
    await s.setUp(tester);
    branches(s, feature: false);
    s.git.onFetchBranches = (fetched) => s.repo.tips.add((
      name: 'origin/feature/DM-1-verify',
      commit: head,
      remote: true,
    ));
    await openPull(tester, s);
    expect(
      find.textContaining("doesn't have feature/DM-1-verify yet"),
      findsOneWidget,
    );
    expect(s.git.fetchedBranches, isEmpty);
    await tester.tap(find.text('Fetch'));
    await Story.settle(tester);
    expect(find.textContaining('mobile data too'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Fetch').last);
    await Story.until(
      tester,
      () => s.git.fetchedBranches.isNotEmpty,
      what: 'the fetch',
    );
    expect(s.git.fetchedBranches, [
      ['feature/DM-1-verify'],
    ]);
    await Story.until(
      tester,
      () => find.text('Merges into main cleanly').evaluate().isNotEmpty,
      what: 'the comparison after fetching',
    );
    expect(find.textContaining("doesn't have"), findsNothing);
  });
}
