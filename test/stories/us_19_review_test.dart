// US-19 · Review an agent's pull request on the go, and US-20 · Approve once
// my remarks are addressed ([[User stories#us-19-review-an-agents-pull-request-on-the-go]],
// [[User stories#us-20-approve-once-my-remarks-are-addressed]]).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/pull_story.dart';
import 'support/story.dart';

/// The pull request file as the clone has it now.
String pr(Story s) => s.file('pulls/PR-7.md');

Future<void> verdict(WidgetTester tester, String item) async {
  await tester.tap(find.byTooltip('Verdict'));
  await Story.settle(tester);
  await tester.tap(find.textContaining(item).last);
}

void main() {
  withoutWebViews();

  testWidgets(
    'tap line numbers, start a topic with a comment, a suggestion and a to-do; then request changes at the source\'s commit',
    (tester) async {
      final s = story();
      await s.setUp(tester);
      branches(s);
      await openPull(tester, s);
      await tester.tap(find.text('Files 1'));
      await Story.settle(tester);
      await tester.tap(find.text('auth.ts'));
      await Story.until(
        tester,
        () => find.text('await b').evaluate().isNotEmpty,
        what: 'the diff',
      );

      // The added line: a line of the source, at its head.
      await tester.tap(find.byKey(const ValueKey('new-2')));
      await Story.settle(tester);
      expect(find.text('Line 2'), findsOneWidget);
      await tester.tap(find.text('Comment'));
      await Story.settle(tester);
      expect(find.text('Comment on src/auth.ts#L2'), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<int?>));
      await Story.settle(tester);
      await tester.tap(find.text('New topic').last);
      await Story.settle(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Topic title'),
        'Name it',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Comment'),
        'Say what it awaits.',
      );
      await tester.tap(find.text('Suggest a change'));
      await Story.settle(tester);
      expect(
        find.widgetWithText(TextField, 'await b'),
        findsOneWidget,
        reason: 'the lines, to edit',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'await b'),
        'await verifier',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'To-do'),
        'Rename b',
      );
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Comment'),
        ),
      );
      await saved(tester, s, 1);

      final file = pr(s);
      expect(
        file,
        contains(
          '### Name it\n\n#### [[src/auth.ts#L2@$head]]\n\n```diff\n-await b\n+await verifier\n```\n\n**Ada Lovelace — ',
        ),
      );
      expect(file, contains(':** Say what it awaits.\n\n- [ ] Rename b\n'));
      // The topic goes at the end of the review, before the discussion.
      expect(
        file.indexOf('### Name it'),
        lessThan(file.indexOf('## Discussion')),
      );

      // Back on the conversation: request changes, naming the source's commit.
      await Story.until(
        tester,
        () => find.text('Conversation').evaluate().isNotEmpty,
        what: 'the pull request',
      );
      await tester.tap(find.text('Conversation'));
      await Story.settle(tester);
      await Story.until(
        tester,
        () => find.text('Ready to merge?').evaluate().isNotEmpty,
        what: 'the conversation',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Reply'),
        'See the review.',
      );
      await verdict(tester, 'Request changes at ccccccc');
      await saved(tester, s, 2);
      expect(
        pr(s),
        contains('— requested changes at `$head`:** See the review.\n'),
      );
      expect(
        s.git.messages.where((m) => m.startsWith('Update PR-7')),
        hasLength(2),
      );
    },
  );

  testWidgets(
    'a reply in a topic goes after its remarks; a to-do ticks; an approval at the source\'s commit counts',
    (tester) async {
      final s = story();
      await s.setUp(tester);
      branches(s);
      await openPull(tester, s);

      await tester.scrollUntilVisible(
        find.byTooltip('Reply in Await the verifier'),
        200,
        scrollable: conversation(),
      );
      await tester.tap(find.byTooltip('Reply in Await the verifier'));
      await Story.settle(tester);
      expect(find.text('In Await the verifier'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Reply'),
        'Done in the latest commit.',
      );
      await tester.tap(find.byTooltip('Send'));
      await saved(tester, s, 1);
      final replied = pr(s);
      final topic = replied.indexOf('### Await the verifier');
      final reply = replied.indexOf('Done in the latest commit.');
      expect(reply, greaterThan(topic));
      expect(
        reply,
        lessThan(replied.indexOf('#### [[src/auth.ts')),
        reason: 'before its first code range',
      );

      // The rendered file's first to-do.
      FakeKit(tester)
        ..ready()
        ..tick(
          s.session.state!.tasks.isEmpty
              ? 0
              : 'Implements [[DM-1]].\n\n'.length,
        );
      await saved(tester, s, 2);
      expect(pr(s), contains('- [x] Update the changelog'));

      await Story.until(
        tester,
        () => find.byTooltip('Verdict').evaluate().isNotEmpty,
        what: 'the composer',
      );
      await verdict(tester, 'Approve at ccccccc');
      await saved(tester, s, 3);
      expect(pr(s), contains('— approved `$head`:**'));
      // Ready to merge? at the top counts it; the reviewers below show it.
      await tester.drag(conversation(), const Offset(0, 3000));
      await Story.until(
        tester,
        () => find
            .text('2 of 2 approvals (1 stale: code changed since)')
            .evaluate()
            .isNotEmpty,
        what: 'my approval counted',
      );
      await tester.scrollUntilVisible(
        find.textContaining('Approved the change to merge at ccccccc'),
        200,
        scrollable: conversation(),
      );
      expect(
        find.textContaining('Approved the change to merge at ccccccc'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Close and Reopen; Mark merged once the target has every commit of the source',
    (tester) async {
      final s = story();
      await s.setUp(tester);
      branches(s);
      // The source is merged: the target has all of it.
      final merged = s.repo.comparisons['origin/feature/DM-1-verify..main']!;
      s.repo.comparisons['origin/feature/DM-1-verify..main'] = (
        head: merged.head,
        target: 'd' * 40,
        base: merged.head,
        ahead: 0,
        behind: 3,
        files: merged.files,
        change: merged.change,
        revisions: merged.revisions,
        conflicts: false,
      );
      await openPull(tester, s);
      Future<void> menu(String item, int commit) async {
        await Story.until(
          tester,
          () => find.byTooltip('More').evaluate().isNotEmpty,
          what: 'the menu',
        );
        await tester.tap(find.byTooltip('More').last);
        await Story.settle(tester);
        await tester.tap(find.text(item));
        await saved(tester, s, commit);
      }

      await menu('Close', 1);
      expect(pr(s), contains('status: closed\n'));
      await menu('Reopen', 2);
      expect(pr(s), contains('status: open\n'));
      await menu('Mark merged', 3);
      expect(pr(s), contains('status: merged\n'));
      expect(pr(s), contains('merge_commit: ${'d' * 40}\n'));
    },
  );

  testWidgets(
    'a new pull request from a branch: its file goes onto the source branch, PR-8, as desktop opens one',
    (tester) async {
      final s = story();
      await s.setUp(tester);
      branches(s);
      await tester.pumpWidget(s.app);
      await Story.settle(tester);
      await Story.until(
        tester,
        () => find.text('Pulls').evaluate().isNotEmpty,
        what: 'the Pulls tab',
      );
      await Story.tab(tester, 'Pulls');
      await tester.tap(find.byTooltip('New pull request'));
      await Story.settle(tester);
      // From the other branch into main, as desktop proposes.
      expect(find.text('feature/DM-1-verify'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Title'),
        'Faster sync',
      );
      await tester.tap(find.widgetWithText(FilterChip, 'Sam Rivera'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Description'),
        'Implements [[DM-1]].',
      );
      await Story.settle(tester);
      await tester.tap(find.text('Open'));
      await Story.until(
        tester,
        () => s.git.messages.contains('Open PR-8: Faster sync'),
        what: 'the new pull request',
      );
      final onSource =
          s.repo.commits[s.repo.refs['refs/heads/feature/DM-1-verify']]!;
      final file = String.fromCharCodes(onSource['pulls/PR-8.md']!);
      expect(
        file,
        startsWith(
          '---\nid: PR-8\ntitle: Faster sync\nstatus: open\nauthor: Ada Lovelace\nsource: feature/DM-1-verify\ntarget: main\nreviewers:\n  - Sam Rivera\n---\n\nImplements [[DM-1]].\n',
        ),
      );
      // Not on the checked-out branch.
      expect(
        s.repo.commits[s.repo.refs['HEAD']]!.containsKey('pulls/PR-8.md'),
        isFalse,
      );
    },
  );
}
