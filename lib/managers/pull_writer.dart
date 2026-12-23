/// Review actions ([[GM-21]], desktop's `pull-actions.ts`): replies,
/// verdicts, comments on lines, ticked to-dos, and the state of a pull
/// request. Each is a save of the whole file over the version that was
/// shown, refused when it changed meanwhile, committed as desktop commits
/// `updatePull`: `Update ID: title`; a new pull request `Open ID: title`.
///
/// Where it is committed: where pull requests live, the content branch or
/// the checkout; a pull request whose file is only on its source branch,
/// onto that branch without switching to it, and only when the remote has
/// it (D9). The next sync pushes it, never forced.
library;

import 'dart:convert';

import '../contracts/model.dart';
import '../engines/checkbox_engine.dart';
import '../engines/content_layout.dart';
import '../engines/pull_engine.dart';
import '../engines/pull_requests.dart';
import '../engines/task_comments.dart' show timestampOf;
import '../engines/task_engine.dart';
import 'content_writer.dart';
import 'pulls.dart' show branchRef;
import 'repository_model.dart';
import 'repository_session.dart';
import 'task_writer.dart' show ChangedMeanwhileException;

class PullWriter {
  PullWriter({
    required this.session,
    required this.writer,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final RepositorySession session;
  final ContentWriter writer;
  final DateTime Function() _now;
  final _engine = PullEngine();
  final _tasks = TaskEngine();

  RepositoryState get _state => session.state!;

  /// The branch a write to [pull] is committed onto: null where pull
  /// requests live, else the branch its file was read from.
  String? branchOf(PullRequest pull) => pull.branch;

  /// The name replies are signed with: the clone's Git name, as task
  /// comments are signed.
  String author() {
    final name = _tasks.commentAuthor(session.author ?? '');
    if (name.isEmpty) {
      throw const PullException(
        "Set the name your commits and replies are signed with first, in the repository's About.",
      );
    }
    return name;
  }

  /// A reply by the user, written now.
  NewReply reply(String text, [Verdict? verdict]) => (
    author: author(),
    date: timestampOf(_now()),
    text: text,
    verdict: verdict,
  );

  Future<String?> _tipOf(String branch) async {
    final tips = await session.git.branchTips(max: 500);
    final ref = branchRef(tips, branch);
    return tips.where((t) => t.name == ref).firstOrNull?.commit;
  }

  Future<String> _current(PullRequest pull) async {
    final branch = pull.branch;
    if (branch == null) return session.readText(pull.path);
    final tip = await _tipOf(branch);
    final bytes = tip == null
        ? null
        : await session.git.readFileAt(tip, pull.path, textLimit);
    if (bytes == null) {
      throw ChangedMeanwhileException('${pull.id} is not on $branch any more.');
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// Saves [input] over the version of the file [pull] was read from; the
  /// pull request as saved.
  Future<PullRequest> save(PullRequest pull, PullInput input) async {
    final original = await _current(pull);
    if (fileHash(original) != pull.hash) {
      throw const ChangedMeanwhileException(
        'This pull request changed meanwhile. Open it again to see the latest version.',
      );
    }
    final valid = _engine.validate(input.toJson());
    final content = _engine.serializeUpdate(original, valid);
    final message = 'Update ${pull.id}: ${valid.title}';
    final branch = pull.branch;
    if (branch == null) {
      await writer.write(_state, {pull.path: content}, message);
    } else {
      final tips = await session.git.branchTips(max: 500);
      if (!tips.any((t) => t.remote && t.name == 'origin/$branch')) {
        throw PullException(
          "$branch isn't on the remote: replies go only onto branches it has.",
        );
      }
      await writer.writeOnto(branch, {pull.path: content}, message);
    }
    await session.load();
    final saved = _engine.parse(pull.path, content, fileHash(content));
    return branch == null ? saved : saved.onBranch(branch);
  }

  /// Saves the body [edit] makes of [pull]'s.
  Future<PullRequest> editBody(
    PullRequest pull,
    String Function(String body) edit,
  ) => save(pull, inputOf(pull, body: edit(pull.body)));

  /// [pull] with its fields changed.
  static PullInput inputOf(
    PullRequest pull, {
    String? body,
    String? status,
    bool setsMergeCommit = false,
    String? mergeCommit,
  }) => PullInput(
    title: pull.title,
    status: status ?? pull.status,
    source: pull.source,
    target: pull.target,
    reviewers: pull.reviewers,
    body: body ?? pull.body,
    setsMergeCommit: setsMergeCommit || pull.mergeCommit != null,
    mergeCommit: setsMergeCommit ? mergeCommit : pull.mergeCommit,
  );

  /// A reply at the end of the discussion, or in the topic or code range on
  /// [line].
  Future<PullRequest> addReply(PullRequest pull, String text, {int? line}) {
    final reply = this.reply(text);
    return editBody(
      pull,
      (body) => line == null
          ? addDiscussionReply(body, reply)
          : addReplyAt(body, line, reply),
    );
  }

  /// A verdict, with [text], at the end of the discussion: an approval or a
  /// request for changes names [commit], the commit the source is at.
  Future<PullRequest> addVerdict(
    PullRequest pull,
    String kind, {
    String text = '',
    String? commit,
  }) {
    if ((kind == 'approved' || kind == 'requested changes') && commit == null) {
      throw const PullException(
        "The source's commit isn't known yet: fetch the branches first.",
      );
    }
    final verdict = (
      kind: kind,
      revision: kind == 'approved' || kind == 'requested changes'
          ? commit
          : null,
    );
    return editBody(
      pull,
      (body) => addDiscussionReply(body, reply(text, verdict)),
    );
  }

  /// A comment on [lines] of [path]: a new topic named [title], or a code
  /// range added to the topic on [topic]; with an optional comment,
  /// suggestion and to-do. [revision] is the commit the lines are of.
  Future<PullRequest> commentOn(
    PullRequest pull, {
    required String path,
    required ({int from, int to}) lines,
    required String revision,
    String? title,
    int? topic,
    String comment = '',
    String? suggestion,
    String? todo,
  }) {
    final range = lines.from == lines.to
        ? 'L${lines.from}'
        : 'L${lines.from}-L${lines.to}';
    final location = (
      reference: '$path#$range@$revision',
      suggestion: suggestion,
      reply: comment.trim().isEmpty ? null : reply(comment.trim()),
      todo: todo,
    );
    return editBody(
      pull,
      (body) => topic == null
          ? addTopic(body, title ?? path, location)
          : addLocation(body, topic, location),
    );
  }

  /// The to-do at [offset] of the rendered body ticked or unticked, as
  /// desktop's `toggleCheckboxAt`; null when no item starts there.
  Future<PullRequest?> toggle(PullRequest pull, int offset) async {
    // The body is rendered as it is, without frontmatter to skip.
    final ticked = toggleDescriptionCheckbox(pull.body, offset);
    if (ticked == null) return null;
    return editBody(pull, (_) => ticked);
  }

  /// Closed or reopened.
  Future<PullRequest> setStatus(PullRequest pull, String status) =>
      save(pull, inputOf(pull, status: status));

  /// Marked merged at [targetCommit], once the target has every commit of
  /// the source (D10): the merge itself was made elsewhere.
  Future<PullRequest> markMerged(PullRequest pull, String targetCommit) => save(
    pull,
    inputOf(
      pull,
      status: 'merged',
      setsMergeCommit: true,
      mergeCommit: targetCommit,
    ),
  );

  /// A new pull request, the next ID, by the user, where pull requests
  /// live: committed as `Open <ID>: <title>`.
  Future<PullRequest> open(PullInput input, List<PullRequest> existing) async {
    final state = _state;
    final settings = state.settings;
    final valid = _engine.validate(input.toJson());
    final files = {
      for (final f in await session.git.listFiles(
        state.place.commitOf('pulls'),
      ))
        f.path,
    };
    final id = _engine.nextId(
      settings.pullPrefix,
      [for (final p in existing) p.id],
      (candidate) =>
          files.contains(_engine.pathOf(settings.pullRoot, candidate)),
    );
    final path = _engine.pathOf(settings.pullRoot, id);
    final content = _engine.serializeNew(id, valid, author());
    final message = 'Open $id: ${valid.title}';
    // In the checkout a pull request's file lives on its source branch, as
    // desktop's does; on the content branch it goes there.
    final inCheckout =
        state.place.branch == null ||
        state.place.areas['pulls'] != StorageMode.branch;
    final checkedOut = (await writer.git.head()).branch;
    if (inCheckout && valid.source != checkedOut) {
      final tips = await session.git.branchTips(max: 500);
      if (!tips.any((t) => t.remote && t.name == 'origin/${valid.source}')) {
        throw PullException(
          "${valid.source} isn't on the remote: a pull request's file goes onto its source branch, which it must have.",
        );
      }
      await writer.writeOnto(valid.source, {path: content}, message);
      await session.load();
      return _engine
          .parse(path, content, fileHash(content))
          .onBranch(valid.source);
    }
    await writer.write(state, {path: content}, message);
    await session.load();
    return _engine.parse(path, content, fileHash(content));
  }
}
