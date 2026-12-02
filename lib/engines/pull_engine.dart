/// Pull request files ([[GM-19]], Genbeya's `engines/pull-engine.ts`): one
/// Markdown file per pull request, `pulls/PR-7.md`, its frontmatter naming
/// the branches, the people and the state, its body the description, the
/// review and the discussion (`pull_requests.dart`). Updates rewrite the
/// fields in place, so fields other tools added survive, and keep the
/// file's line endings.
library;

import '../contracts/model.dart';
import 'js.dart';
import 'repository_path.dart';
import 'task_engine.dart' show compose, splitFrontmatter;
import 'text_style.dart';
import 'yaml/yaml_document.dart';

const _limits = (
  title: 300,
  branch: 250,
  reviewers: 30,
  reviewer: 120,
  body: 1024 * 1024,
);
final _commitId = RegExp(r'^[0-9a-f]{40}(?:[0-9a-f]{24})?$');

List<String> _list(Object? value) => value is List
    ? [for (final v in value) jsString(v)]
    : value is String
    ? value.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList()
    : <String>[];

/// Why a pull request input is refused, to show.
class PullException implements Exception {
  const PullException(this.message);
  final String message;
  @override
  String toString() => message;
}

class PullEngine {
  /// Markdown files directly in the pull request folder.
  bool isPullFile(String path, String pullRoot) =>
      within(path, pullRoot) &&
      !path.substring(pullRoot.length + 1).contains('/') &&
      path.toLowerCase().endsWith('.md');

  String pathOf(String pullRoot, String id) => '$pullRoot/$id.md';

  PullRequest parse(String path, String content, String hash) {
    final front = splitFrontmatter(content);
    final data = front.data;
    String text(String key) =>
        data[key] == null ? '' : jsString(data[key]).trim();
    final status = text('status');
    final merge = text('merge_commit');
    if (text('id').isEmpty) {
      throw const PullException('A pull request needs an id.');
    }
    return PullRequest(
      id: text('id'),
      path: path,
      title: text('title'),
      status: pullStatuses.contains(status) ? status : 'open',
      author: text('author'),
      source: text('source'),
      target: text('target'),
      reviewers: _list(data['reviewers']),
      mergeCommit: _commitId.hasMatch(merge) ? merge : null,
      body: front.body.replaceFirst(RegExp(r'^\r?\n'), ''),
      hash: hash,
    );
  }

  /// Checks and normalises client input, as `validate` does.
  PullInput validate(Map<String, Object?> input) {
    String line(Object? field, String label, int max, {bool required = true}) {
      final text = field is String
          ? field.replaceAll(RegExp(r'\s+'), ' ').trim()
          : '';
      if ((required && text.isEmpty) || text.length > max) {
        throw PullException('$label is required (up to $max characters).');
      }
      return text;
    }

    if (!pullStatuses.contains(input['status'])) {
      throw const PullException('Invalid pull request state.');
    }
    final reviewers = input['reviewers'];
    if (reviewers is! List || reviewers.length > _limits.reviewers) {
      throw const PullException('Invalid reviewers.');
    }
    final body = input['body'];
    if (body is! String || body.length > _limits.body) {
      throw const PullException('Invalid description.');
    }
    String branch(Object? field, String label) {
      final name = line(field, label, _limits.branch);
      if (name.startsWith('-') ||
          RegExp(r'\s|\.\.|[~^:?*[\\]').hasMatch(name)) {
        throw PullException('$label is not a branch name.');
      }
      return name;
    }

    final hasMerge = input.containsKey('mergeCommit');
    final merge = input['mergeCommit'];
    if (hasMerge &&
        merge != null &&
        !(merge is String && _commitId.hasMatch(merge))) {
      throw const PullException('Invalid merge commit.');
    }
    return PullInput(
      title: line(input['title'], 'A title', _limits.title),
      status: input['status']! as String,
      source: branch(input['source'], 'The source branch'),
      target: branch(input['target'], 'The target branch'),
      reviewers: {
        for (final reviewer in reviewers)
          line(reviewer, 'A reviewer', _limits.reviewer),
      }.toList(),
      body: body,
      setsMergeCommit: hasMerge,
      mergeCommit: merge as String?,
    );
  }

  /// A new pull request file, by [author].
  String serializeNew(String id, PullInput input, String author) {
    final map = YMap([
      for (final (key, value) in <(String, Object?)>[
        ('id', id),
        ('title', input.title),
        ('status', input.status),
        ('author', author),
        ('source', input.source),
        ('target', input.target),
        ('reviewers', [...input.reviewers]),
      ])
        YPair(YScalar(key), createNode(value)),
    ]);
    return applyTextStyle(
      compose(YDocument(map).toString(), input.body),
      lfStyle,
    );
  }

  /// [original] with the fields and body of [input]; other fields stay as
  /// written.
  String serializeUpdate(String original, PullInput input) {
    final front = splitFrontmatter(original);
    final document = front.document;
    final data = front.data;
    final contents = document.contents;
    final YMap map;
    if (contents is YMap) {
      map = contents;
    } else {
      document.contents = map = YMap([]);
    }
    void set(String key, Object? value) {
      if (jsJson(data[key]) != jsJson(value)) map.set(key, value);
    }

    set('title', input.title);
    set('status', input.status);
    set('source', input.source);
    set('target', input.target);
    set('reviewers', [...input.reviewers]);
    if (input.setsMergeCommit) {
      if (input.mergeCommit == null) {
        map.delete('merge_commit');
      } else {
        set('merge_commit', input.mergeCommit);
      }
    }
    return applyTextStyle(
      compose(document.toString(), input.body),
      textStyleOf(original),
    );
  }

  /// The pull requests where they live, with those whose files are only on
  /// other branches ([onBranches], newest branch first): a pull request on
  /// several branches is read from its source branch where that has it.
  List<PullRequest> withBranches(
    List<PullRequest> present,
    List<PullRequest> onBranches,
  ) {
    final ids = {for (final pull in present) pull.id.toUpperCase()};
    final chosen = <String, PullRequest>{};
    for (final pull in onBranches) {
      final id = pull.id.toUpperCase();
      if (ids.contains(id)) continue;
      final other = chosen[id];
      if (other == null ||
          (pull.branch == pull.source && other.branch != other.source)) {
        chosen[id] = pull;
      }
    }
    int number(String id) =>
        int.tryParse(RegExp(r'(\d+)$').firstMatch(id)?[1] ?? '') ?? 0;
    final all = [...present, ...chosen.values];
    return _stableSorted(all, (a, b) => number(a.id) - number(b.id));
  }

  /// The next free ID, after the highest of [ids] with the prefix.
  String nextId(
    String prefix,
    Iterable<String> ids, [
    bool Function(String id)? taken,
  ]) {
    final pattern = RegExp(
      '^${RegExp.escape(prefix)}-(\\d+)\$',
      caseSensitive: false,
    );
    var highest = 0;
    for (final id in ids) {
      final n = int.tryParse(pattern.firstMatch(id)?[1] ?? '') ?? 0;
      if (n > highest) highest = n;
    }
    String id;
    do {
      id = '$prefix-${++highest}';
    } while (taken?.call(id) ?? false);
    return id;
  }
}

List<T> _stableSorted<T>(List<T> list, int Function(T a, T b) compare) {
  final indexed = list.indexed.toList()
    ..sort((a, b) {
      final c = compare(a.$2, b.$2);
      return c != 0 ? c : a.$1 - b.$1;
    });
  return [for (final (_, item) in indexed) item];
}
