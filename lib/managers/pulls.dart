/// Pull requests on the phone ([[GM-20]], [[Call chains#c8-review-a-pull-request]]):
/// the list, read where pull requests live and, when they live in the
/// checkout, on the branches this clone has (read-only, as on desktop);
/// the conversation, from the file and a comparison of its branches; one
/// file's diff at a time; and who committed each verdict.
library;

import 'dart:convert';

import '../access/git/git_objects.dart';
import '../access/git/git_remote.dart';
import '../access/git/git_writer.dart';
import '../contracts/model.dart';
import '../engines/content_layout.dart';
import '../engines/line_origins.dart';
import '../engines/pull_engine.dart';
import '../engines/pull_requests.dart';
import 'repository_model.dart';
import 'repository_session.dart';

/// A pull request as the list shows it.
typedef PullItem = ({PullRequest pull, PullBody body, int openTodos});

/// A pull request file that couldn't be read, with the reason.
typedef PullProblem = ({String path, String? branch, String message});

/// What the conversation shows.
typedef PullView = ({
  PullRequest pull,
  PullBody body,
  PullComparison comparison,
  Approvals approvals,
  List<PullGate> gates,
  List<Task> tasks,

  /// The branches this clone doesn't have yet, to fetch.
  List<String> missing,

  /// Whether the branches are here but their history doesn't reach where
  /// they meet: older history is needed.
  bool shallow,
});

/// The revision a branch is compared at: a local branch of that name,
/// else the remote's.
String? branchRef(List<BranchTip> tips, String branch) {
  if (tips.any((t) => !t.remote && t.name == branch)) return branch;
  if (tips.any((t) => t.remote && t.name == 'origin/$branch')) {
    return 'origin/$branch';
  }
  return null;
}

class PullsManager {
  PullsManager({
    required this.session,
    required this.git,
    required this.access,
  });

  final RepositorySession session;

  /// For fetching branches; null in demos and read-only sessions.
  final GitWriter? git;
  final Future<RemoteAccess> Function()? access;

  final _engine = PullEngine();

  GitObjects get _objects => session.git;
  RepositoryState get _state => session.state!;

  /// Problems met by the last [list].
  List<PullProblem> problems = const [];

  /// Every pull request: where they live, and when that is the checkout,
  /// those whose files are only on this clone's branches.
  Future<List<PullItem>> list() async {
    final state = _state;
    final root = state.settings.pullRoot;
    final found = <PullProblem>[];
    Future<List<PullRequest>> readAt(String commit, String? branch) async {
      final files = [
        for (final file in await _objects.listFiles(commit))
          if (_engine.isPullFile(file.path, root) && !file.link) file,
      ];
      final bytes = await _objects.readBlobs([
        for (final f in files) f.blob,
      ], textLimit);
      final pulls = <PullRequest>[];
      for (final (i, file) in files.indexed) {
        final content = bytes[i];
        if (content == null) {
          found.add((
            path: file.path,
            branch: branch,
            message: '${file.path} is larger than 2 MB.',
          ));
          continue;
        }
        try {
          final text = utf8.decode(content, allowMalformed: true);
          final pull = _engine.parse(file.path, text, fileHash(text));
          pulls.add(branch == null ? pull : pull.onBranch(branch));
        } on Exception catch (error) {
          found.add((path: file.path, branch: branch, message: '$error'));
        }
      }
      return pulls;
    }

    final present = await readAt(state.place.commitOf('pulls'), null);
    final onBranches = <PullRequest>[];
    final onContentBranch =
        state.place.branch != null &&
        state.place.areas['pulls'] == StorageMode.branch;
    if (!onContentBranch) {
      final seen = <String>{state.place.head};
      for (final tip in await _objects.branchTips()) {
        final name = tip.remote
            ? tip.name.substring(tip.name.indexOf('/') + 1)
            : tip.name;
        if (name == state.place.branch || !seen.add(tip.commit)) continue;
        try {
          onBranches.addAll(await readAt(tip.commit, name));
        } on Object catch (error) {
          found.add((
            path: root,
            branch: name,
            message: "Couldn't read the branch: $error",
          ));
        }
      }
    }
    problems = found;
    return [
      for (final pull in _engine.withBranches(present, onBranches))
        if (parsePullBody(pull.body) case final body)
          (pull: pull, body: body, openTodos: openItems(body).todos.length),
    ];
  }

  /// Comparisons by the commits and revisions they were made at: commits
  /// never change, so neither does what they compare to.
  final _compared = <String, PullComparison>{};

  /// The conversation of [pull].
  Future<PullView> view(PullRequest pull) async {
    final state = _state;
    final settings = state.settings;
    final body = parsePullBody(pull.body);
    final tips = await _objects.branchTips(max: 500);
    final source = branchRef(tips, pull.source);
    final target = branchRef(tips, pull.target);
    final revisions = verdictRevisions(body.replies);
    PullComparison comparison;
    if (source == null || target == null) {
      comparison = (
        head: null,
        target: null,
        base: null,
        ahead: 0,
        behind: 0,
        files: const <PullFile>[],
        change: null,
        revisions: [
          for (final r in revisions) (revision: r, commit: null, change: null),
        ],
        conflicts: null,
      );
    } else {
      final key = [
        tips.firstWhere((t) => t.name == source).commit,
        tips.firstWhere((t) => t.name == target).commit,
        ...revisions,
      ].join(' ');
      comparison = _compared[key] ??= await _objects.compareBranches(
        source,
        target,
        revisions,
        exclude: settings.pullRoot,
      );
    }
    final approvals = approvalsOf(body.replies, pull.reviewers, {
      for (final r in comparison.revisions) r.revision: r.change,
    }, comparison.change);
    final gates = gatesOf(
      approvals: approvals,
      required: settings.requiredApprovals,
      openTodos: openItems(body).todos.length,
      todosBlock: settings.todosBlockMerge,
      conflicts: comparison.conflicts,
      // The phone commits every edit at once: nothing is left uncommitted.
      uncommitted: null,
      target: pull.target,
    );
    final ids = taskIdsOf((
      source: pull.source,
      title: pull.title,
      body: pull.body,
    ), settings.taskPrefix);
    return (
      pull: pull,
      body: body,
      comparison: comparison,
      approvals: approvals,
      gates: gates,
      tasks: [
        for (final id in ids)
          ?state.tasks.where((t) => t.id.toUpperCase() == id).firstOrNull,
      ],
      missing: [
        if (source == null) pull.source,
        if (target == null && pull.target != pull.source) pull.target,
      ],
      shallow:
          comparison.head != null &&
          comparison.target != null &&
          comparison.base == null,
    );
  }

  /// Fetches the branches [view] misses, the clone's depth deep.
  Future<void> fetchBranches(PullView view, {required int depth}) async {
    final git = this.git;
    final access = this.access;
    if (git == null || access == null || view.missing.isEmpty) return;
    await git.fetchBranches(view.missing, depth, await access());
  }

  /// One file's diff in [view]'s comparison.
  Future<FileDiff> diff(PullView view, PullFile file) => _objects.fileDiff(
    view.comparison.base!,
    view.comparison.head!,
    file.path,
    oldPath: file.oldPath,
  );

  /// Who committed each verdict's line, by its line in the body: absent
  /// when the history doesn't tell, null while not committed.
  Future<Map<int, String?>> committers(PullView view) async {
    final pull = view.pull;
    final verdicts = [
      for (final r in view.body.replies)
        if (r.verdict != null) r,
    ];
    if (verdicts.isEmpty) return {};
    final tips = await _objects.branchTips(max: 500);
    final start = pull.branch == null
        ? _state.place.commitOf('pulls')
        : tips
              .where((t) => t.name == branchRef(tips, pull.branch!))
              .firstOrNull
              ?.commit;
    if (start == null) return {};
    final history = await _objects.fileHistory(
      start,
      pull.path,
      limit: 100,
      maxBytes: textLimit,
    );
    String? text(List<int>? bytes) =>
        bytes == null ? null : utf8.decode(bytes, allowMalformed: true);
    final lines = pull.body.split('\n');
    final authors = lineAuthors(
      [
        for (final r in history.revisions)
          (author: r.author, before: text(r.before), after: text(r.after)),
      ],
      [for (final r in verdicts) lines[r.line]],
    );
    return {for (final (i, r) in verdicts.indexed) r.line: authors[i]};
  }
}
