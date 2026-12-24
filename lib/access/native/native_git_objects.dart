import 'dart:typed_data';

import '../../src/rust/api/git.dart' as core;
import '../../src/rust/git.dart' as core;
import '../git/git_objects.dart';

/// [GitObjects] of a clone, through the Rust core.
class NativeGitObjects implements GitObjects {
  NativeGitObjects(this.dir);

  /// The clone's folder.
  final String dir;

  @override
  Future<String?> resolveCommit(String revision) =>
      core.resolveCommit(dir: dir, revision: revision);

  @override
  Future<String> changeId(String base, String head, {String? exclude}) =>
      core.changeId(dir: dir, base: base, head: head, exclude: exclude);

  @override
  Future<String?> mergeBase(String a, String b) =>
      core.mergeBase(dir: dir, a: a, b: b);

  @override
  Future<List<FolderCommit>> folderHistory(
    String start,
    String folder,
    int limit,
  ) async => [
    for (final c in await core.folderHistory(
      dir: dir,
      start: start,
      folder: folder,
      limit: limit,
    ))
      (
        hash: c.hash,
        author: c.author,
        date: c.date,
        subject: c.subject,
        files: [for (final f in c.files) (path: f.path, content: f.content)],
      ),
  ];

  @override
  Future<String?> commitDate(String revision) =>
      core.commitDate(dir: dir, revision: revision);

  @override
  Future<List<BranchTip>> branchTips({int max = 50}) async => [
    for (final tip in await core.branchTips(dir: dir, max: max))
      (name: tip.name, commit: tip.commit, remote: tip.remote),
  ];

  @override
  Future<PullComparison> compareBranches(
    String source,
    String target,
    List<String> revisions, {
    String? exclude,
  }) async {
    final c = await core.compareBranches(
      dir: dir,
      source: source,
      target: target,
      revisions: revisions,
      exclude: exclude,
    );
    return (
      head: c.head,
      target: c.target,
      base: c.base,
      ahead: c.ahead,
      behind: c.behind,
      files: [
        for (final f in c.files)
          (status: f.status, path: f.path, oldPath: f.oldPath),
      ],
      change: c.change,
      revisions: [
        for (final r in c.revisions)
          (revision: r.revision, commit: r.commit, change: r.change),
      ],
      conflicts: c.conflicts,
    );
  }

  @override
  Future<FileDiff> fileDiff(
    String base,
    String head,
    String path, {
    String? oldPath,
  }) async {
    final d = await core.fileDiff(
      dir: dir,
      base: base,
      head: head,
      path: path,
      oldPath: oldPath,
    );
    return (
      binary: d.binary,
      hunks: [
        for (final h in d.hunks)
          (
            header: h.header,
            lines: [
              for (final l in h.lines)
                (
                  origin: l.origin,
                  oldLine: l.oldLine,
                  newLine: l.newLine,
                  text: l.text,
                ),
            ],
          ),
      ],
    );
  }

  @override
  Future<List<GitFile>> listFiles(String commit) async => [
    for (final file in await core.listFiles(dir: dir, commit: commit))
      GitFile(
        path: file.path,
        blob: file.blob,
        size: file.size.toInt(),
        link: file.link,
      ),
  ];

  @override
  Future<List<Uint8List?>> readBlobs(List<String> blobs, int maxBytes) =>
      core.readBlobs(dir: dir, blobs: blobs, maxBytes: BigInt.from(maxBytes));

  @override
  Future<Uint8List?> readFileAt(String commit, String path, int maxBytes) =>
      core.readFileAt(
        dir: dir,
        commit: commit,
        path: path,
        maxBytes: BigInt.from(maxBytes),
      );

  @override
  Future<List<String>> changedPaths(String from, String to) =>
      core.changedPaths(dir: dir, from: from, to: to);

  @override
  Future<List<({String name, String email, int commits})>> commitAuthors(
    int limit,
  ) async => [
    for (final author in await core.commitAuthors(dir: dir, limit: limit))
      (name: author.name, email: author.email, commits: author.commits),
  ];

  @override
  Future<({List<FileRevision> revisions, bool truncated})> fileHistory(
    String start,
    String path, {
    required int limit,
    required int maxBytes,
  }) async {
    final history = await core.fileHistory(
      dir: dir,
      start: start,
      path: path,
      limit: limit,
      maxBytes: BigInt.from(maxBytes),
    );
    return (
      revisions: [
        for (final r in history.revisions)
          FileRevision(
            commit: r.commit,
            author: r.author,
            time: r.time.toInt(),
            subject: r.subject,
            path: r.path,
            oldPath: r.oldPath,
            before: r.before,
            after: r.after,
          ),
      ],
      truncated: history.truncated,
    );
  }

  core.GrepQuery _query(
    String text,
    bool caseSensitive,
    bool regex,
    bool wholeWord,
  ) => core.GrepQuery(
    text: text,
    caseSensitive: caseSensitive,
    regex: regex,
    wholeWord: wholeWord,
  );

  @override
  Future<List<String>> grepFiles(
    String commit,
    String text, {
    required bool caseSensitive,
    required bool regex,
    required bool wholeWord,
  }) => core.grepFiles(
    dir: dir,
    commit: commit,
    query: _query(text, caseSensitive, regex, wholeWord),
  );

  @override
  Future<Map<String, List<GrepLine>>> grepLines(
    String commit,
    List<String> paths,
    String text, {
    required bool caseSensitive,
    required bool regex,
    required bool wholeWord,
    required int maxMatches,
  }) async => {
    for (final file in await core.grepLines(
      dir: dir,
      commit: commit,
      paths: paths,
      query: _query(text, caseSensitive, regex, wholeWord),
      maxMatches: maxMatches,
    ))
      file.path: [
        for (final line in file.lines)
          (
            line: line.line,
            text: line.text,
            ranges: [for (final r in line.ranges) (start: r.start, end: r.end)],
            isMatch: line.isMatch,
          ),
      ],
  };

  @override
  Future<String?> configValue(String key) =>
      core.configValue(dir: dir, key: key);
}
