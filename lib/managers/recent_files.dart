/// The files of a clone opened lately, newest first, so the Code tab can
/// start with them ([[GM-17]]). Kept in the app's storage.
library;

import '../access/storage/json_store.dart';

const recentLimit = 10;

class RecentFiles {
  RecentFiles(this.store);

  final JsonStore store;
  Future<void> _queue = Future.value();

  Future<List<String>> list() async {
    final json = await store.read();
    return json is List
        ? [
            for (final p in json)
              if (p is String) p,
          ]
        : [];
  }

  /// [path] opened now.
  Future<void> opened(String path) => _change((paths) {
    paths
      ..remove(path)
      ..insert(0, path);
  });

  /// [path] gone (deleted) or moved to [to].
  Future<void> moved(String path, String? to) => _change((paths) {
    final at = paths.indexOf(path);
    if (at < 0) return;
    if (to == null) {
      paths.removeAt(at);
    } else {
      paths[at] = to;
    }
  });

  Future<void> _change(void Function(List<String> paths) change) {
    final result = _queue.then((_) async {
      final paths = await list();
      change(paths);
      await store.write(paths.take(recentLimit).toList());
    });
    _queue = result.then((_) {}, onError: (Object _) {});
    return result;
  }
}
