/// Small edits to any file of the checkout ([[Experience#code]], [[GM-17]]):
/// a save, a new file, a rename, a deletion, each one commit. Desktop
/// leaves code edits for the user to commit; on the phone there is no
/// working tree to come back to, so each is committed at once, named as
/// desktop names its saves and deletions: `Edit <path>`, `Delete <path>`,
/// and `Create <path>`, `Rename <from> to <to>`.
library;

import '../engines/content_layout.dart';
import '../engines/repository_path.dart';
import 'content_writer.dart';
import 'repository_model.dart';
import 'repository_session.dart';
import 'task_writer.dart' show ChangedMeanwhileException;

/// Why a file operation can't be done, to show.
class FileException implements Exception {
  const FileException(this.message);
  final String message;
  @override
  String toString() => message;
}

class FileWriter {
  FileWriter({required this.session, required this.writer});

  final RepositorySession session;
  final ContentWriter writer;

  RepositoryState get _state => session.state!;

  /// Whether [path] is a file of the checkout now.
  bool exists(String path) => _state.codeFiles.any((f) => f.path == path);

  /// Refuses a path that isn't one, and one whose area is kept on the
  /// content branch: those are edited where they live, in Wiki or Tasks.
  String _checked(String path) {
    try {
      validateRepositoryPath(path, false);
    } on FormatException catch (error) {
      throw FileException(error.message);
    }
    final settings = _state.settings;
    final area = contentAreaOf(
      path,
      wikiRoot: settings.wikiRoot,
      taskRoot: settings.taskRoot,
      pullRoot: settings.pullRoot,
    );
    if (area != null &&
        _state.place.branch != null &&
        _state.place.areas[area] == StorageMode.branch) {
      throw FileException(
        '$path belongs to the ${area == 'wiki' ? 'wiki' : area}, kept on the content branch: edit it from there.',
      );
    }
    return path;
  }

  /// Saves [text] as [path], which the editor opened at [baseHash].
  Future<void> save(String path, String baseHash, String text) async {
    _checked(path);
    final original = await session.readText(path);
    if (fileHash(original) != baseHash) {
      throw const ChangedMeanwhileException(
        'This file changed meanwhile. Open it again to see the latest version.',
      );
    }
    if (text == original) return;
    await writer.write(_state, {path: text}, 'Edit $path');
    await session.load();
  }

  /// Creates [path] with [text], in a commit of its own.
  Future<void> create(String path, {String text = ''}) async {
    _checked(path);
    if (exists(path)) throw FileException('$path exists already.');
    final folder = '$path/';
    if (_state.codeFiles.any((f) => f.path.startsWith(folder))) {
      throw FileException('$path is a folder.');
    }
    await writer.write(_state, {path: text}, 'Create $path');
    await session.load();
  }

  /// Moves [from] to [to], its content as it is.
  Future<void> rename(String from, String to) async {
    _checked(from);
    _checked(to);
    if (from == to) return;
    if (exists(to)) throw FileException('$to exists already.');
    final bytes = await session.git.readFileAt(
      _state.place.head,
      from,
      1 << 30,
    );
    if (bytes == null) throw FileException('$from is not there.');
    await writer.write(
      _state,
      {from: null},
      'Rename $from to $to',
      binary: {to: bytes},
    );
    await session.load();
  }

  /// Deletes [path].
  Future<void> delete(String path) async {
    _checked(path);
    if (!exists(path)) throw FileException('$path is not there.');
    await writer.write(_state, {path: null}, 'Delete $path');
    await session.load();
  }
}
