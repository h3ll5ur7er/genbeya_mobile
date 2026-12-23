/// The body of a pull request file ([[GM-19]], Genbeya's
/// `utilities/pull-requests.ts`): the description, `## Review` with one
/// `###` topic per issue and `####` code ranges (pinned references) under
/// it, and `## Discussion` with replies and verdicts. Everything here
/// reads or rewrites the text; what follows from it (which approvals
/// count, what is ready) is worked out, never written into the file.
library;

import 'references.dart';

// Replies and verdicts.

/// `requested review`, `approved`, `requested changes`, `withdrew approval`.
typedef Verdict = ({String kind, String? revision});

/// `**Alex — 2026-10-23 12:41+02:00:** text`, or with a verdict before the colon.
typedef PullReply = ({
  String author,
  String date,
  Verdict? verdict,
  String text,
  int line,
});

typedef PullTodo = ({String text, bool done, int line});

/// A code range a topic is about: `#### [[src/auth.ts#L42-L48@<commit>]]`.
typedef PullLocation = ({
  String reference,
  String path,
  LineRange? lines,
  String? revision,
  String? suggestion,
  List<PullReply> replies,
  List<PullTodo> todos,
  int line,
  int end,
});

typedef PullTopic = ({
  String title,
  String? outcome,
  List<PullReply> replies,
  List<PullTodo> todos,
  List<PullLocation> locations,
  int line,
  int end,
});

typedef PullBody = ({
  String description,
  List<PullTopic> topics,
  List<PullReply> discussion,
  List<PullTodo> todos,
  List<PullReply> replies,
  List<String> unreadable,
});

final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})');
final _review = RegExp(r'^##\s+Review\s*$', caseSensitive: false);
final _discussion = RegExp(r'^##\s+Discussion\s*$', caseSensitive: false);
final _section = RegExp(r'^#{1,2}\s');
final _topic = RegExp(r'^###\s+(.+?)\s*#*\s*$');
final _location = RegExp(r'^####\s+\[\[([^\]\n]+)\]\]\s*$');
final _outcome = RegExp(r'^\*\*Outcome:\*\*\s*(.*)$');
final _todo = RegExp(r'^\s*[-*+]\s+\[([ xX])\]\s+(.*)$');
const _commit = '`?([0-9a-f]{7,64})`?';
final _reply = RegExp(
  r'^\*\*(\S.*?) [—–-] (\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}(?::\d{2})?(?:Z|[+-]\d{2}:?\d{2})?)(?: [—–-] ([^*]+?))?:\*\*\s*(.*)$',
);
final _replyLike = RegExp(r'^\*\*[^*\n]+ [—–-] [^*\n]*:\*\*');
final _verdicts = <(RegExp, String)>[
  (RegExp(r'^requested review$', caseSensitive: false), 'requested review'),
  (RegExp('^approved $_commit\$', caseSensitive: false), 'approved'),
  (
    RegExp('^requested changes at $_commit\$', caseSensitive: false),
    'requested changes',
  ),
  (RegExp(r'^withdrew approval$', caseSensitive: false), 'withdrew approval'),
];

/// Whether each line is inside a fenced code block, fences included.
List<bool> _fencedLines(List<String> lines) {
  String? open;
  return [
    for (final line in lines)
      () {
        final fence = _fence.firstMatch(line)?[1];
        if (fence == null) return open != null;
        if (open == null) {
          open = fence;
        } else if (fence[0] == open![0] && fence.length >= open!.length) {
          open = null;
        }
        return true;
      }(),
  ];
}

/// The verdict a reply's heading names; null for none, and `(kind: '')`
/// for text that names none.
Verdict? _verdictOf(String? text, {required void Function() unknown}) {
  if (text == null) return null;
  for (final (pattern, kind) in _verdicts) {
    final match = pattern.firstMatch(text.trim());
    if (match != null) {
      return (
        kind: kind,
        revision: match.groupCount > 0 ? match[1]?.toLowerCase() : null,
      );
    }
  }
  unknown();
  return null;
}

bool _isBlank(String line) => line.trim().isEmpty;

int _findIndex(
  List<String> lines,
  bool Function(String line, int i) test, [
  int from = 0,
]) {
  for (var i = from; i < lines.length; i++) {
    if (test(lines[i], i)) return i;
  }
  return -1;
}

/// Reads the body of a pull request file.
PullBody parsePullBody(String body) {
  final lines = [
    for (final line in body.split('\n'))
      line.endsWith('\r') ? line.substring(0, line.length - 1) : line,
  ];
  final fenced = _fencedLines(lines);
  int heading(RegExp pattern) =>
      _findIndex(lines, (line, i) => !fenced[i] && pattern.hasMatch(line));
  final review = heading(_review);
  final discussion = heading(_discussion);
  final ends = [review, discussion].where((index) => index >= 0).toList();
  final descriptionEnd = ends.isEmpty
      ? lines.length
      : ends.reduce((a, b) => a < b ? a : b);
  int sectionEnd(int start) {
    final next = _findIndex(
      lines,
      (line, i) => i > start && !fenced[i] && _section.hasMatch(line),
    );
    return next < 0 ? lines.length : next;
  }

  final replies = <PullReply>[];
  final todos = <PullTodo>[];
  final unreadable = <String>[];

  /// Replies and to-dos of lines [from] to [to]; outside the description,
  /// what looks like a reply but isn't is flagged.
  ({List<PullReply> replies, List<PullTodo> todos}) read(
    int from,
    int to, {
    bool flag = true,
  }) {
    final found = (replies: <PullReply>[], todos: <PullTodo>[]);
    for (var i = from; i < to; i++) {
      if (fenced[i]) continue;
      final line = lines[i];
      final todo = _todo.firstMatch(line);
      if (todo != null) {
        found.todos.add((text: todo[2]!.trim(), done: todo[1] != ' ', line: i));
        continue;
      }
      final match = _reply.firstMatch(line);
      var named = true;
      final verdict = match == null
          ? null
          : _verdictOf(match[3], unknown: () => named = false);
      if (match == null || !named) {
        if (flag && _replyLike.hasMatch(line)) unreadable.add(line.trim());
        continue;
      }
      // A reply is one paragraph: it runs to the next blank line.
      final text = [match[4]!];
      while (i + 1 < to &&
          !fenced[i + 1] &&
          !_isBlank(lines[i + 1]) &&
          !_replyLike.hasMatch(lines[i + 1]) &&
          !_todo.hasMatch(lines[i + 1])) {
        text.add(lines[++i]);
      }
      found.replies.add((
        author: match[1]!.trim(),
        date: match[2]!,
        verdict: verdict,
        text: text.join('\n').trim(),
        line: i - text.length + 1,
      ));
    }
    replies.addAll(found.replies);
    todos.addAll(found.todos);
    return found;
  }

  read(0, descriptionEnd, flag: false);
  final topics = <PullTopic>[];
  if (review >= 0) {
    final end = sectionEnd(review);
    final starts = <int>[
      for (var i = review + 1; i < end; i++)
        if (!fenced[i] && _topic.hasMatch(lines[i])) i,
    ];
    read(review + 1, starts.isEmpty ? end : starts.first);
    for (var index = 0; index < starts.length; index++) {
      final start = starts[index];
      final topicEnd = index + 1 < starts.length ? starts[index + 1] : end;
      final locationStarts = <int>[
        for (var i = start + 1; i < topicEnd; i++)
          if (!fenced[i] && lines[i].startsWith('#### ')) i,
      ];
      final ownEnd = locationStarts.isEmpty ? topicEnd : locationStarts.first;
      final own = read(start + 1, ownEnd);
      final locations = <PullLocation>[];
      for (var n = 0; n < locationStarts.length; n++) {
        final at = locationStarts[n];
        final locationEnd = n + 1 < locationStarts.length
            ? locationStarts[n + 1]
            : topicEnd;
        final found = read(at + 1, locationEnd);
        final match = _location.firstMatch(lines[at]);
        if (match == null) {
          unreadable.add(lines[at].trim());
          continue;
        }
        final reference = match[1]!.split('|').first.trim();
        final hash = reference.indexOf('#');
        final fragment = parseFileFragment(
          hash < 0 ? null : reference.substring(hash + 1),
        );
        locations.add((
          reference: reference,
          path: hash < 0 ? reference : reference.substring(0, hash),
          lines: fragment.lines,
          revision: fragment.revision,
          suggestion: _suggestionOf(lines, at + 1, locationEnd),
          replies: found.replies,
          todos: found.todos,
          line: at,
          end: locationEnd,
        ));
      }
      final outcome = lines
          .sublist(start + 1, ownEnd)
          .where(_outcome.hasMatch)
          .firstOrNull;
      topics.add((
        title: _topic.firstMatch(lines[start])![1]!,
        outcome: outcome == null
            ? null
            : _outcome.firstMatch(outcome)![1]!.trim(),
        replies: own.replies,
        todos: own.todos,
        locations: locations,
        line: start,
        end: topicEnd,
      ));
    }
  }
  final discussed = discussion >= 0
      ? read(discussion + 1, sectionEnd(discussion)).replies
      : <PullReply>[];
  return (
    description: lines.sublist(0, descriptionEnd).join('\n').trim(),
    topics: topics,
    discussion: discussed,
    todos: _byLine(todos, (t) => t.line),
    replies: _byLine(replies, (r) => r.line),
    unreadable: unreadable,
  );
}

List<T> _byLine<T>(List<T> list, int Function(T item) line) {
  final indexed = list.indexed.toList()
    ..sort((a, b) {
      final c = line(a.$2) - line(b.$2);
      return c != 0 ? c : a.$1 - b.$1;
    });
  return [for (final (_, item) in indexed) item];
}

/// The text of the first `diff` code block in lines [from] to [to].
String? _suggestionOf(List<String> lines, int from, int to) {
  final start = _findIndex(
    lines,
    (line, i) =>
        i >= from &&
        i < to &&
        RegExp(r'^ {0,3}(`{3,}|~{3,})\s*diff\s*$').hasMatch(line),
  );
  if (start < 0) return null;
  final fence = _fence.firstMatch(lines[start])![1]!;
  final end = _findIndex(
    lines,
    (line, i) =>
        i > start &&
        line.trim().startsWith(fence) &&
        line.trim().substring(fence.length).trim().isEmpty,
  );
  return lines.sublist(start + 1, end < 0 ? to : end).join('\n');
}

// Writing.

String _oneLine(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// A verdict as it is written in a reply's heading.
String verdictText(Verdict verdict) => switch (verdict.kind) {
  'approved' => 'approved `${verdict.revision}`',
  'requested changes' => 'requested changes at `${verdict.revision}`',
  final kind => kind,
};

typedef NewReply = ({
  String author,
  String date,
  String text,
  Verdict? verdict,
});

/// A reply as one paragraph: line breaks within it are kept, blank lines
/// folded, so the reply stays one paragraph.
String replyText(NewReply reply) {
  final lines = [
    for (final line in reply.text.split(RegExp(r'\r?\n')))
      if (line.trimRight().trim().isNotEmpty) line.trimRight(),
  ];
  final verdict = reply.verdict;
  final heading =
      '**${_oneLine(reply.author)} — ${reply.date}${verdict != null ? ' — ${verdictText(verdict)}' : ''}:**';
  return [
    lines.isNotEmpty ? '$heading ${lines.first.trim()}' : heading,
    ...lines.skip(1),
  ].join('\n');
}

typedef _Lines = ({List<String> lines, String newline});

_Lines _linesOf(String body) => (
  lines: [
    for (final line in body.split('\n'))
      line.endsWith('\r') ? line.substring(0, line.length - 1) : line,
  ],
  newline: body.contains('\r\n') ? '\r\n' : '\n',
);

/// The body with [block] inserted before line [at], set off by blank lines.
String _insertBlock(_Lines text, int at, String block) {
  final lines = text.lines;
  var end = at;
  while (end > 0 && _isBlank(lines[end - 1])) {
    end--;
  }
  var next = at;
  while (next < lines.length && _isBlank(lines[next])) {
    next++;
  }
  final before = lines.sublist(0, end);
  final after = lines.sublist(next);
  final joined = [
    ...before,
    if (before.isNotEmpty) '',
    ...block.split('\n'),
    if (after.isNotEmpty) ...['', ...after],
  ].join(text.newline);
  return after.isNotEmpty ? joined : '$joined${text.newline}';
}

/// Where a section starts and ends; start -1 when the body has none.
({int start, int end}) _sectionOf(List<String> lines, RegExp pattern) {
  final fenced = _fencedLines(lines);
  final start = _findIndex(
    lines,
    (line, i) => !fenced[i] && pattern.hasMatch(line),
  );
  if (start < 0) return (start: start, end: -1);
  final next = _findIndex(
    lines,
    (line, i) => i > start && !fenced[i] && _section.hasMatch(line),
  );
  return (start: start, end: next < 0 ? lines.length : next);
}

/// The body with a reply at the end of `## Discussion`, which is added at
/// the end when there is none.
String addDiscussionReply(String body, NewReply reply) {
  final text = _linesOf(body);
  final section = _sectionOf(text.lines, _discussion);
  if (section.start < 0) {
    return _insertBlock(
      text,
      text.lines.length,
      '## Discussion\n\n${replyText(reply)}',
    );
  }
  return _insertBlock(text, section.end, replyText(reply));
}

/// Why an edit can't be made: what it was about is gone.
class PullBodyException implements Exception {
  const PullBodyException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The body with a reply after the others of the topic or code range on
/// line [line]: before the topic's first code range, before the to-dos
/// that follow the replies.
String addReplyAt(String body, int line, NewReply reply) {
  final parsed = parsePullBody(body);
  final topic = parsed.topics.where((t) => t.line == line).firstOrNull;
  final location = topic != null
      ? null
      : parsed.topics
            .expand((t) => t.locations)
            .where((l) => l.line == line)
            .firstOrNull;
  if (topic == null && location == null) {
    throw const PullBodyException(
      'That topic or code range is no longer in the pull request.',
    );
  }
  final end = topic != null
      ? (topic.locations.firstOrNull?.line ?? topic.end)
      : location!.end;
  final replies = topic?.replies ?? location!.replies;
  final todos = topic?.todos ?? location!.todos;
  final last = replies.lastOrNull?.line ?? (topic?.line ?? location!.line);
  final todo = todos.where((t) => t.line > last).firstOrNull?.line;
  return _insertBlock(_linesOf(body), todo ?? end, replyText(reply));
}

typedef NewLocation = ({
  String reference,
  String? suggestion,
  NewReply? reply,
  String? todo,
});

String _locationBlock(NewLocation location) {
  final parts = ['#### [[${location.reference}]]'];
  final suggestion = location.suggestion;
  if (suggestion != null && suggestion.trim().isNotEmpty) {
    parts.add(
      [
        '```diff',
        suggestion.replaceFirst(RegExp(r'\s+$'), ''),
        '```',
      ].join('\n'),
    );
  }
  final reply = location.reply;
  if (reply != null && reply.text.trim().isNotEmpty) {
    parts.add(replyText(reply));
  }
  final todo = location.todo;
  if (todo != null && todo.trim().isNotEmpty) {
    parts.add('- [ ] ${_oneLine(todo)}');
  }
  return parts.join('\n\n');
}

/// The body with a new topic at the end of `## Review`, which is added
/// before `## Discussion`, or at the end, when there is none.
String addTopic(
  String body,
  String title,
  NewLocation? location, [
  NewReply? reply,
]) {
  final text = _linesOf(body);
  final parts = ['### ${_oneLine(title)}'];
  if (reply != null && reply.text.trim().isNotEmpty) {
    parts.add(replyText(reply));
  }
  if (location != null) parts.add(_locationBlock(location));
  final topic = parts.join('\n\n');
  final review = _sectionOf(text.lines, _review);
  if (review.start >= 0) return _insertBlock(text, review.end, topic);
  final discussion = _sectionOf(text.lines, _discussion);
  return _insertBlock(
    text,
    discussion.start >= 0 ? discussion.start : text.lines.length,
    '## Review\n\n$topic',
  );
}

/// The body with a code range added at the end of the topic on line [line].
String addLocation(String body, int line, NewLocation location) {
  final topic = parsePullBody(body).topics
      .where((t) => t.line == line)
      .firstOrNull;
  if (topic == null) {
    throw const PullBodyException(
      'That topic is no longer in the pull request.',
    );
  }
  return _insertBlock(_linesOf(body), topic.end, _locationBlock(location));
}

String _editTodo(String body, int line, String Function(PullTodo todo) edit) {
  final todo = parsePullBody(body).todos
      .where((t) => t.line == line)
      .firstOrNull;
  if (todo == null) {
    throw const PullBodyException(
      'That to-do is no longer in the pull request.',
    );
  }
  final text = _linesOf(body);
  final indent = RegExp(r'^\s*[-*+]\s+').firstMatch(text.lines[line])![0]!;
  text.lines[line] = '$indent${edit(todo)}';
  return text.lines.join(text.newline);
}

/// The body with the to-do on line [line] ticked or unticked.
String setTodo(String body, int line, bool done) =>
    _editTodo(body, line, (todo) => '[${done ? 'x' : ' '}] ${todo.text}');

/// Resolved: the change was made.
String resolveTodo(String body, int line) => setTodo(body, line, true);

/// Dismissed: not acted on, for [reason].
String dismissTodo(String body, int line, String reason) => _editTodo(
  body,
  line,
  (todo) => '[x] ~~${todo.text}~~ (dismissed: ${_oneLine(reason)})',
);

/// Promoted: turned into a task or a page, which [reference] names.
String promoteTodo(String body, int line, String reference) =>
    _editTodo(body, line, (todo) => '[x] ${todo.text} → [[$reference]]');

/// The topic on line [line] shortened to its outcome: its remarks, code
/// ranges and to-dos replaced by [outcome], its verdicts kept.
String shortenTopic(String body, int line, String outcome) {
  final topic = parsePullBody(body).topics
      .where((t) => t.line == line)
      .firstOrNull;
  if (topic == null) {
    throw const PullBodyException(
      'That topic is no longer in the pull request.',
    );
  }
  final text = _linesOf(body);
  final lines = text.lines;
  final verdicts = [
    ...topic.replies,
    ...topic.locations.expand((l) => l.replies),
  ].where((reply) => reply.verdict != null);
  String paragraph(int start) {
    var end = start + 1;
    while (end < topic.end && !_isBlank(lines[end])) {
      end++;
    }
    return lines.sublist(start, end).join('\n');
  }

  final block = [
    lines[topic.line],
    '**Outcome:** ${_oneLine(outcome)}',
    for (final reply in verdicts) paragraph(reply.line),
  ].join('\n\n');
  final after = lines.sublist(topic.end);
  return [
    ...lines.sublist(0, topic.line),
    ...block.split('\n'),
    if (after.isNotEmpty) ...['', ...after],
  ].join(text.newline);
}

// Open items, approvals and readiness.

/// What is still open: unticked to-dos, and topics without an outcome.
({List<PullTodo> todos, List<PullTopic> topics}) openItems(PullBody parsed) => (
  todos: [
    for (final todo in parsed.todos)
      if (!todo.done) todo,
  ],
  topics: [
    for (final topic in parsed.topics)
      if (topic.outcome == null) topic,
  ],
);

/// `effective`, `stale` or `unknown`.
typedef ReviewerState = ({String person, PullReply reply, String? approval});

typedef Approvals = ({
  List<ReviewerState> reviewers,
  int effective,
  int stale,
  List<String> changesRequested,
  List<String> waitingFor,
});

bool _samePerson(String a, String b) =>
    a.trim().toLowerCase() == b.trim().toLowerCase();

/// Which approvals still count: each person's latest verdict; an approval
/// is effective while the change it approved ([changes] maps a revision to
/// its change ID) is [current], stale once code changed; a request for
/// changes stays open until that person approves or withdraws.
Approvals approvalsOf(
  List<PullReply> replies,
  List<String> reviewers,
  Map<String, String?> changes,
  String? current,
) {
  final latest = <String, PullReply>{};
  for (final reply in replies) {
    final verdict = reply.verdict;
    if (verdict != null && verdict.kind != 'requested review') {
      // A JavaScript Map keeps a key's first place when it is set again.
      latest[reply.author.trim().toLowerCase()] = reply;
    }
  }
  final states = [
    for (final reply in latest.values)
      if (reply.verdict!.kind != 'approved')
        (person: reply.author, reply: reply, approval: null)
      else
        () {
          final change = _changeOf(changes, reply.verdict!.revision);
          final String approval = change == _unknown || current == null
              ? 'unknown'
              : change == current
              ? 'effective'
              : 'stale';
          return (
            person: reply.author,
            reply: reply,
            approval: approval as String?,
          );
        }(),
  ];
  return (
    reviewers: states,
    effective: states.where((s) => s.approval == 'effective').length,
    stale: states.where((s) => s.approval == 'stale').length,
    changesRequested: [
      for (final s in states)
        if (s.reply.verdict!.kind == 'requested changes') s.person,
    ],
    waitingFor: [
      for (final reviewer in reviewers)
        if (!states.any((s) => _samePerson(s.person, reviewer))) reviewer,
    ],
  );
}

const _unknown = Object();

/// The change ID of [revision], which may be abbreviated; [_unknown] when
/// it wasn't compared, null when it has none.
Object? _changeOf(Map<String, String?> changes, String? revision) {
  if (revision == null || revision.isEmpty) return _unknown;
  if (changes.containsKey(revision)) return changes[revision];
  for (final e in changes.entries) {
    if (e.key.startsWith(revision) || revision.startsWith(e.key)) {
      return e.value;
    }
  }
  return _unknown;
}

/// The revisions verdicts name, to compare with the change to merge.
List<String> verdictRevisions(List<PullReply> replies) =>
    {for (final reply in replies) ?reply.verdict?.revision}.toList();

/// Task IDs the pull request names: in its source branch, title and body.
List<String> taskIdsOf(
  ({String source, String title, String body}) pull,
  String prefix,
) {
  final pattern = RegExp(
    '\\b${RegExp.escape(prefix)}-\\d+\\b',
    caseSensitive: false,
  );
  return {
    for (final text in [pull.source, pull.title, pull.body])
      for (final match in pattern.allMatches(text)) match[0]!.toUpperCase(),
  }.toList();
}

/// One condition for merging: `passed`, `failed` or `unknown`.
typedef PullGate = ({String key, String state, String text});

String _plural(int count, String one, [String? many]) =>
    '$count ${count == 1 ? one : many ?? '${one}s'}';

/// What stands between a pull request and its merge, condition by condition.
List<PullGate> gatesOf({
  required Approvals approvals,
  required int required,
  required int openTodos,
  bool todosBlock = true,
  required bool? conflicts,
  required int? uncommitted,
  required String target,
}) {
  final stale = approvals.stale > 0
      ? ' (${approvals.stale} stale: code changed since)'
      : '';
  return [
    (
      key: 'approvals',
      state: approvals.effective >= required ? 'passed' : 'failed',
      text: required > 0
          ? '${approvals.effective} of ${_plural(required, 'approval')}$stale'
          : 'No approvals needed$stale',
    ),
    approvals.changesRequested.isNotEmpty
        ? (
            key: 'changes',
            state: 'failed',
            text:
                'Changes requested by ${approvals.changesRequested.join(', ')}',
          )
        : (key: 'changes', state: 'passed', text: 'No changes requested'),
    (
      key: 'todos',
      state: openTodos > 0 && todosBlock ? 'failed' : 'passed',
      text: openTodos == 0
          ? 'No open to-dos'
          : todosBlock
          ? _plural(openTodos, 'open to-do')
          : "${_plural(openTodos, 'open to-do')}, which don't block here",
    ),
    conflicts == null
        ? (
            key: 'conflicts',
            state: 'unknown',
            text: "Conflicts can't be checked (needs Git 2.38 or later, and both branches)",
          )
        : (
            key: 'conflicts',
            state: conflicts ? 'failed' : 'passed',
            text: conflicts
                ? 'Conflicts with $target'
                : 'Merges into $target cleanly',
          ),
    if (uncommitted != null)
      uncommitted > 0
          ? (
              key: 'uncommitted',
              state: 'failed',
              text:
                  '${_plural(uncommitted, 'uncommitted change')} in the checkout',
            )
          : (
              key: 'uncommitted',
              state: 'passed',
              text: 'No uncommitted changes',
            ),
  ];
}

/// The lines of [before] removed and those of [after] added, as a
/// suggestion's `diff` block holds them (desktop's `suggestionDiff`).
String suggestionDiff(String before, String after) {
  List<String> lines(String text) =>
      text.replaceFirst(RegExp(r'\n$'), '').split('\n');
  return [
    for (final line in lines(before)) '-$line',
    for (final line in lines(after)) '+$line',
  ].join('\n');
}
