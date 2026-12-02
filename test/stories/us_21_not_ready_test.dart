// US-21 · See why a pull request isn't ready ([[User stories#us-21-see-why-a-pull-request-isnt-ready]]),
// with the parts of US-19 and US-20 that reading a pull request covers.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:genbeya_mobile/access/git/git_objects.dart';
import 'package:material_ui/material_ui.dart';

import 'support/story.dart';

final a = 'a' * 40;
final b = 'b' * 40;
final head = 'c' * 40;

String pullFile() =>
    '''---
id: PR-7
title: Verify tokens
status: open
author: sam
source: feature/DM-1-verify
target: main
reviewers: [alex, frank, kim]
---

Implements [[DM-1]].

- [ ] Update the changelog

## Review

### Await the verifier

#### [[src/auth.ts#L2-L3@$a]]

**Alex — 2026-11-28 09:00+01:00:** Await it here.

- [ ] Await the verifier

## Discussion

**Alex — 2026-11-28 10:00+01:00 — requested changes at `$a`:** See the review.

**Frank — 2026-11-29 10:00+01:00 — approved `$b`:** Fine by me.

**Zoe — 2026-11-29 11:00+01:00 — approved `$a`:** Looked earlier.
''';

Story story() => Story(
  code: {
    '.genbeya.yml': '$storySettings\nrequiredApprovals: 2\n',
    'tasks/DM-1.md': storyTask('DM-1', 'Verify tokens', 'review'),
    'pulls/PR-7.md': pullFile(),
    'src/auth.ts': 'a\nb\nc\n',
  },
);

/// The clone has both branches; the comparison is what the core finds.
void branches(Story s, {bool feature = true}) {
  s.repo.commit(head, {...s.code, 'src/auth.ts': 'a\nawait b\nc\n'});
  s.repo.tips.addAll([
    (name: 'main', commit: 'c0', remote: false),
    if (feature)
      (name: 'origin/feature/DM-1-verify', commit: head, remote: true),
  ]);
  s.repo.comparisons['origin/feature/DM-1-verify..main'] = (
    head: head,
    target: 'c0',
    base: 'c0',
    ahead: 2,
    behind: 0,
    files: const [(status: 'M', path: 'src/auth.ts', oldPath: null)],
    change: 'change-now',
    revisions: [
      (revision: a, commit: a, change: 'change-before'),
      (revision: b, commit: b, change: 'change-now'),
    ],
    conflicts: false,
  );
  s.repo.diffs['src/auth.ts'] = (
    binary: false,
    hunks: const [
      (
        header: '@@ -1,3 +1,3 @@',
        lines: [
          (origin: ' ', oldLine: 1, newLine: 1, text: 'a'),
          (origin: '-', oldLine: 2, newLine: null, text: 'b'),
          (origin: '+', oldLine: null, newLine: 2, text: 'await b'),
          (origin: ' ', oldLine: 3, newLine: 3, text: 'c'),
        ],
      ),
    ],
  );
  // Frank's approval was committed by Sam.
  final text = pullFile();
  final before = text.replaceFirst(RegExp(r'\*\*Frank.*\n'), '');
  Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));
  s.repo.histories['pulls/PR-7.md'] = [
    FileRevision(
      commit: 'p2',
      author: 'Sam',
      time: 0,
      subject: 'Edit pulls/PR-7.md',
      path: 'pulls/PR-7.md',
      oldPath: 'pulls/PR-7.md',
      before: bytes(before),
      after: bytes(text),
    ),
    FileRevision(
      commit: 'p1',
      author: 'Alex',
      time: 0,
      subject: 'Create PR-7',
      path: 'pulls/PR-7.md',
      oldPath: null,
      before: null,
      after: bytes(before),
    ),
  ];
}

Future<void> openPull(WidgetTester tester, Story s) async {
  await tester.pumpWidget(s.app);
  await Story.settle(tester);
  await Story.until(
    tester,
    () => find.text('Pulls').evaluate().isNotEmpty,
    what: 'the Pulls tab, once a pull request file is there',
  );
  await Story.tab(tester, 'Pulls');
  expect(find.text('Verify tokens'), findsOneWidget);
  expect(find.text('Open 1'), findsOneWidget);
  await tester.tap(find.text('Verify tokens'));
  await Story.until(
    tester,
    () => find.text('Ready to merge?').evaluate().isNotEmpty,
    what: 'the conversation',
  );
}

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
        scrollable: find.byType(Scrollable).last,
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
        scrollable: find.byType(Scrollable).last,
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
