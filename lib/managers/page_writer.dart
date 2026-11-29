/// Changing wiki pages from the phone ([[Call chains#c6-edit-a-page]],
/// [[GM-16]]): ticking their checkboxes, saving the editor's text, and new
/// pages. Commits are named as desktop names them: `Edit <path>` for a
/// save, `Create page <title>` for a new page.
library;

import 'dart:typed_data';

import '../access/kit/kit_host.dart';
import '../engines/checkbox_engine.dart';
import '../engines/repository_path.dart';
import '../engines/wiki_engine.dart';
import 'content_writer.dart';
import 'repository_model.dart';
import 'repository_session.dart';
import 'task_writer.dart';

class PageWriter {
  PageWriter({required this.session, required this.writer});

  final RepositorySession session;
  final ContentWriter writer;

  /// Saves [text] as the page at [path], which the editor opened at
  /// [baseHash], with the [images] added meanwhile (by path) that it still
  /// links to, in one commit; the page as saved. Throws [ChangedMeanwhileException] when
  /// it changed since.
  Future<KitPage> save(
    String path,
    String baseHash,
    String text, {
    Map<String, Uint8List> images = const {},
  }) async {
    final original = await session.readText(path);
    if (fileHash(original) != baseHash) {
      throw const ChangedMeanwhileException(
        'This page changed meanwhile. Your text is kept as a draft: open the page again to compare.',
      );
    }
    // Images go along only while the text still shows them.
    final shown = {
      for (final e in images.entries)
        if (text.contains(relativeLinkPath(path, e.key))) e.key: e.value,
    };
    if (text != original || shown.isNotEmpty) {
      await writer.write(
        session.state!,
        {path: text},
        'Edit $path',
        binary: shown,
      );
      await session.load();
    }
    return session.page(path);
  }

  /// Creates the page a typed [name] names (`Guide/Setup` below the wiki
  /// folder), with its title as the heading, as desktop's New page does.
  /// Throws [PageNameException] for a name desktop refuses or a page that
  /// exists.
  Future<KitPage> create(String name) async {
    final state = session.state!;
    final root = state.settings.wikiRoot;
    final problem = name.trim().isEmpty
        ? 'Give the page a name.'
        : pageNameProblem(name);
    if (problem != null) throw PageNameException(problem);
    final path = pagePath(root, name);
    final wiki = WikiEngine();
    if (!wiki.isPage(path, wikiRoot: root)) {
      throw PageNameException('Pages are Markdown files inside $root/.');
    }
    if (wikiPages(state.wiki).contains(path)) {
      throw PageNameException('${pageName(path, root)} exists already.');
    }
    await writer.write(state, {
      path: wiki.newPage(path),
    }, 'Create page ${wiki.titleOf(path)}');
    await session.load();
    return session.page(path);
  }

  /// [page] with the checkbox ticked whose task list item starts at
  /// [offset] in the rendered page; null when no item starts there. Throws
  /// [ChangedMeanwhileException] when the page changed since it was shown.
  Future<KitPage?> toggle(KitPage page, int offset) async {
    final original = await session.readText(page.path);
    if (fileHash(original) != page.hash) {
      throw const ChangedMeanwhileException(
        'This page changed meanwhile. Open it again to see the latest version.',
      );
    }
    final content = togglePageCheckbox(original, offset);
    if (content == null) return null;
    await writer.write(session.state!, {
      page.path: content,
    }, 'Edit ${page.path}');
    await session.load();
    return session.page(page.path);
  }
}

/// A page name New page refuses, with the reason to show.
class PageNameException implements Exception {
  const PageNameException(this.message);
  final String message;
  @override
  String toString() => message;
}
