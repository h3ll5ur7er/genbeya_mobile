/// What the fragment of a file reference names (`[[path#L10-L20@v1.0]]`):
/// lines, and a revision it is pinned to, as Genbeya's `references.ts`
/// reads and writes them ([[GM-17]]).
library;

/// Lines of a file, counted from 1.
typedef LineRange = ({int from, int to});

/// Lines and a revision; either can be absent.
typedef FileFragment = ({LineRange? lines, String? revision});

final _lines = RegExp(r'^L(\d+)(?:-L?(\d+))?$', caseSensitive: false);

/// A revision as a reference names it: a commit ID, a tag, a branch, or
/// `HEAD~2`; never like an option, and without `:`, `..` or `@`.
final _revision = RegExp(r'^(?!.*\.\.)[A-Za-z0-9_][A-Za-z0-9._/~^-]{0,199}$');

/// `L10`, `L10-L20` or `L10-20`, in either order; null for anything else.
LineRange? parseLines(String? fragment) {
  final match = fragment == null ? null : _lines.firstMatch(fragment);
  if (match == null) return null;
  final a = int.tryParse(match[1]!) ?? 0;
  final b = int.tryParse(match[2] ?? match[1]!) ?? 0;
  return a > 0 && b > 0 ? (from: a < b ? a : b, to: a < b ? b : a) : null;
}

bool isRevision(String? value) => value != null && _revision.hasMatch(value);

/// `L10-L20`, `L10-L20@<revision>` or `@<revision>`; a revision that is not
/// one is left out.
FileFragment parseFileFragment(String? fragment) {
  final at = fragment?.indexOf('@') ?? -1;
  final revision = at < 0 ? null : fragment!.substring(at + 1);
  return (
    lines: parseLines(at < 0 ? fragment : fragment!.substring(0, at)),
    revision: isRevision(revision) ? revision : null,
  );
}

/// The fragment written back: `L10-L20`, with `@<revision>` when pinned;
/// empty for a whole file as it is now.
String fileFragment(FileFragment fragment) =>
    (fragment.lines == null
        ? ''
        : 'L${fragment.lines!.from}-L${fragment.lines!.to}') +
    (fragment.revision == null ? '' : '@${fragment.revision}');

/// The reference to [lines] of [path], as **Copy reference** puts it on the
/// clipboard: `[[src/app.ts#L10-L20]]`.
String lineReference(String path, LineRange lines, {String? revision}) =>
    '[[$path#${fileFragment((lines: lines, revision: revision))}]]';
