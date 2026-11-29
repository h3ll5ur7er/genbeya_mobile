/// Unsaved editor text, kept outside the repository ([[Call chains#c6-edit-a-page]],
/// [[GM-16]]): the kit sends a draft when typing pauses, and it is kept by
/// path with the hash of the version it was written on. Reopening the page
/// gives it back when that version is still the page's; when the page
/// changed meanwhile it is offered next to the new text, never written
/// over it.
library;

import '../access/storage/json_store.dart';

typedef Draft = ({String path, String baseHash, String text, DateTime at});

class Drafts {
  Drafts(this.store, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final JsonStore store;
  final DateTime Function() _now;

  Future<void> _queue = Future.value();

  Future<Map<String, Draft>> _all() async {
    final json = await store.read();
    if (json is! Map<String, Object?>) return {};
    final drafts = <String, Draft>{};
    for (final e in json.entries) {
      if (e.value case {
        'baseHash': final String baseHash,
        'text': final String text,
        'at': final String at,
      }) {
        drafts[e.key] = (
          path: e.key,
          baseHash: baseHash,
          text: text,
          at: DateTime.tryParse(at) ?? DateTime(1970),
        );
      }
    }
    return drafts;
  }

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _change(void Function(Map<String, Draft> drafts) change) =>
      _serial(() async {
        final drafts = await _all();
        change(drafts);
        await store.write({
          for (final d in drafts.values)
            d.path: {
              'baseHash': d.baseHash,
              'text': d.text,
              'at': d.at.toUtc().toIso8601String(),
            },
        });
      });

  /// The draft of [path], if there is one.
  Future<Draft?> of(String path) => _serial(() async => (await _all())[path]);

  /// Keeps [text] as the draft of [path], written on the version [baseHash].
  Future<void> keep(String path, String baseHash, String text) => _change(
    (drafts) =>
        drafts[path] = (path: path, baseHash: baseHash, text: text, at: _now()),
  );

  /// Forgets the draft of [path]: saved, or discarded.
  Future<void> drop(String path) => _change((drafts) => drafts.remove(path));
}
