import 'package:flutter_test/flutter_test.dart';
import 'package:genbeya_mobile/engines/line_origins.dart';
import 'package:genbeya_mobile/engines/pull_engine.dart';
import 'package:genbeya_mobile/engines/pull_requests.dart';

/// What the conformance cases don't cover: the wording of a verdict's
/// record, and a round trip through the edits ([[GM-19]]).
void main() {
  test(
    'a verdict is recorded, then checked against who committed its line',
    () {
      expect(
        verdictRecord('Alex', known: false),
        'Recorded in the file, not verified.',
      );
      expect(
        verdictRecord('Alex', known: true),
        'Recorded in the file, not committed yet.',
      );
      expect(
        verdictRecord('Alex', known: true, committer: ' alex '),
        'Recorded in the file, not verified.',
      );
      expect(
        verdictRecord('Alex', known: true, committer: 'Sam'),
        'Recorded for Alex, but committed by Sam.',
      );
    },
  );

  test('a new pull request, a topic on a range, a reply and an approval read back as written', () {
    final engine = PullEngine();
    final input = engine.validate({
      'title': 'Verify tokens',
      'status': 'open',
      'source': 'feature/GM-19',
      'target': 'main',
      'reviewers': ['alex'],
      'body': 'Implements [[GM-19]].',
    });
    final file = engine.serializeNew(
      engine.nextId('PR', ['PR-1', 'PR-6']),
      input,
      'sam',
    );
    expect(file, startsWith('---\nid: PR-7\n'));
    final pull = engine.parse('pulls/PR-7.md', file, 'h');
    const sam = (author: 'Sam', date: '2026-12-02 10:00+01:00', verdict: null);
    var body = addTopic(
      pull.body,
      'Await the verifier',
      (
        reference: 'lib/auth.dart#L3-L4@${'a' * 40}',
        suggestion: '-a\n+b',
        reply: null,
        todo: 'Await it',
      ),
      (
        author: sam.author,
        date: sam.date,
        text: 'Needs await.',
        verdict: sam.verdict,
      ),
    );
    final range = parsePullBody(body).topics.single.locations.single;
    expect(range.path, 'lib/auth.dart');
    expect(range.lines, (from: 3, to: 4));
    expect(range.suggestion, '-a\n+b');
    body = addReplyAt(body, range.line, (
      author: 'Alex',
      date: '2026-12-02 11:00+01:00',
      text: 'Agreed.',
      verdict: null,
    ));
    body = setTodo(body, parsePullBody(body).todos.single.line, true);
    body = addDiscussionReply(body, (
      author: 'Alex',
      date: '2026-12-02 12:00+01:00',
      text: 'Ship it.',
      verdict: (kind: 'approved', revision: 'b' * 40),
    ));
    final read = parsePullBody(body);
    expect(read.unreadable, isEmpty);
    expect(openItems(read).todos, isEmpty);
    final approvals = approvalsOf(read.replies, pull.reviewers, {
      'b' * 40: 'change',
    }, 'change');
    expect(approvals.effective, 1);
    expect(approvals.waitingFor, isEmpty);
    expect(
      gatesOf(
        approvals: approvals,
        required: 1,
        openTodos: 0,
        conflicts: false,
        uncommitted: null,
        target: 'main',
      ).every((g) => g.state == 'passed'),
      isTrue,
    );
  });
}
