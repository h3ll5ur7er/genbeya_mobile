/// What the repository model reads from Git: commits, their trees and blobs.
/// The native core implements it ([NativeGitObjects]); tests use a fake.
library;

import 'dart:typed_data';

/// A file of a commit's tree.
class GitFile {
  const GitFile({
    required this.path,
    required this.blob,
    required this.size,
    this.link = false,
  });

  final String path;

  /// The blob's ID: the same content always has the same ID.
  final String blob;
  final int size;

  /// A symbolic link, whose blob is its target.
  final bool link;
}

/// A commit that changed a file, with the file before and after.
class FileRevision {
  const FileRevision({
    required this.commit,
    required this.author,
    required this.time,
    required this.subject,
    required this.path,
    required this.oldPath,
    required this.before,
    required this.after,
  });

  final String commit;
  final String author;

  /// Seconds since 1970.
  final int time;
  final String subject;
  final String path;

  /// Null when this commit created the file.
  final String? oldPath;

  /// Null where there is none, or it was larger than the limit.
  final Uint8List? before;
  final Uint8List? after;
}

/// A line of a file found by search: a match with its ranges, or a line
/// next to one.
typedef GrepLine = ({
  int line,
  String text,
  List<({int start, int end})> ranges,
  bool isMatch,
});

/// A branch this clone has: local (`main`) or the remote's (`origin/main`).
typedef BranchTip = ({String name, String commit, bool remote});

/// A file a pull request changes: `A`, `M`, `D`, `R`, `C` or `T`.
typedef PullFile = ({String status, String path, String? oldPath});

/// A revision a verdict names: its commit here, and the change it holds.
typedef ComparedRevision = ({String revision, String? commit, String? change});

/// What merging a source into a target brings (desktop's `PullComparison`).
typedef PullComparison = ({
  String? head,
  String? target,
  String? base,
  int ahead,
  int behind,
  List<PullFile> files,
  String? change,
  List<ComparedRevision> revisions,
  bool? conflicts,
});

/// A commit that changed files below a folder: the files with their text
/// after it, null where it deleted one (desktop's `FolderCommit`).
typedef FolderCommit = ({
  String hash,
  String author,
  String date,
  String subject,
  List<({String path, String? content})> files,
});

/// A line of a diff: ` `, `+` or `-`, with its numbers on either side.
typedef DiffLine = ({String origin, int? oldLine, int? newLine, String text});

typedef DiffHunk = ({String header, List<DiffLine> lines});

typedef FileDiff = ({bool binary, List<DiffHunk> hunks});

abstract interface class GitObjects {
  /// The commit [revision] names, or null.
  Future<String?> resolveCommit(String revision);

  /// Every file of [commit]'s tree.
  Future<List<GitFile>> listFiles(String commit);

  /// Each blob's bytes, or null when it is larger than [maxBytes].
  Future<List<Uint8List?>> readBlobs(List<String> blobs, int maxBytes);

  /// [path] as committed in [commit], or null when it has no such file.
  Future<Uint8List?> readFileAt(String commit, String path, int maxBytes);

  /// The paths that differ between two commits.
  Future<List<String>> changedPaths(String from, String to);

  /// The change ID of [base]..[head], as Genbeya desktop computes it: the
  /// diff without what moves in a rebase, the pull request files directly
  /// in [exclude] left out ([[GM-19]]).
  Future<String> changeId(String base, String head, {String? exclude});

  /// The commit `git merge-base` names for [a] and [b], or null.
  Future<String?> mergeBase(String a, String b);

  /// The commits from [start] back that changed files below [folder],
  /// newest first, at most [limit], merges left out (desktop's
  /// `folderHistory`, for plans).
  Future<List<FolderCommit>> folderHistory(
    String start,
    String folder,
    int limit,
  );

  /// The author date of [revision], ISO 8601 with its offset; null when
  /// there is no such commit.
  Future<String?> commitDate(String revision);

  /// The local and remote-tracking branches, newest first, at most [max].
  Future<List<BranchTip>> branchTips({int max = 50});

  /// What merging [source] into [target] brings, and the changes the
  /// [revisions] verdicts name hold ([[GM-20]]).
  Future<PullComparison> compareBranches(
    String source,
    String target,
    List<String> revisions, {
    String? exclude,
  });

  /// One file's diff from [base] to [head] ([oldPath] before a rename).
  Future<FileDiff> fileDiff(
    String base,
    String head,
    String path, {
    String? oldPath,
  });

  /// A value of the repository's Git configuration.
  Future<String?> configValue(String key);

  /// The files of [commit] with a match, as `git grep -l` lists them.
  Future<List<String>> grepFiles(
    String commit,
    String text, {
    required bool caseSensitive,
    required bool regex,
    required bool wholeWord,
  });

  /// The matching lines of [paths] in [commit], with the lines around them.
  Future<Map<String, List<GrepLine>>> grepLines(
    String commit,
    List<String> paths,
    String text, {
    required bool caseSensitive,
    required bool regex,
    required bool wholeWord,
    required int maxMatches,
  });

  /// The newest [limit] commits from [start] that changed [path], following
  /// renames, without merges; `truncated` when a shallow clone ends first.
  Future<({List<FileRevision> revisions, bool truncated})> fileHistory(
    String start,
    String path, {
    required int limit,
    required int maxBytes,
  });

  /// The authors of HEAD's newest [limit] commits as .mailmap names them,
  /// with how many each wrote.
  Future<List<({String name, String email, int commits})>> commitAuthors(
    int limit,
  );
}
