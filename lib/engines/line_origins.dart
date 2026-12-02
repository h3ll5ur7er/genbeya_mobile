/// Who added each line of a file ([[GM-19]], Genbeya's
/// `engines/line-origins.ts`): the author of the oldest commit whose
/// version of the file has the line where the one before didn't. A
/// pull request verdict says who gave it; Git says who wrote it.
library;

typedef LineRevision = ({String author, String? before, String? after});

Set<String> _linesOf(String? text) => {
  for (final line in (text ?? '').split('\n'))
    (line.endsWith('\r') ? line.substring(0, line.length - 1) : line)
        .trimRight(),
};

/// For each of [lines], the author who added it in [revisions] (newest
/// first, as Git lists them); null when no commit has it yet.
List<String?> lineAuthors(List<LineRevision> revisions, List<String> lines) {
  final oldestFirst = [
    for (final revision in revisions.reversed)
      (
        author: revision.author,
        added: _linesOf(revision.after),
        had: _linesOf(revision.before),
      ),
  ];
  return [
    for (final line in lines)
      oldestFirst
          .where(
            (r) =>
                r.added.contains(line.trimRight()) &&
                !r.had.contains(line.trimRight()),
          )
          .firstOrNull
          ?.author,
  ];
}

/// How a verdict by [author] is recorded, as desktop's pull request page
/// says it: [committer] is who added its line (null when nobody committed
/// it yet), and absent when the history couldn't tell.
String verdictRecord(String author, {required bool known, String? committer}) {
  if (!known) return 'Recorded in the file, not verified.';
  if (committer == null) return 'Recorded in the file, not committed yet.';
  if (committer.trim().toLowerCase() == author.trim().toLowerCase()) {
    return 'Recorded in the file, not verified.';
  }
  return 'Recorded for $author, but committed by $committer.';
}
