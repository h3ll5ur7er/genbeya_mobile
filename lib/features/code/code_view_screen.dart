import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../access/kit/kit_host.dart';
import '../../engines/references.dart';
import '../../managers/repository_model.dart' show decodeText, fileHash;
import '../../managers/repository_session.dart';
import '../kit/kit_view.dart';
import '../repository/share_menu.dart';
import 'highlighting.dart';

/// What a file is, as the viewer shows it.
sealed class _Shown {
  const _Shown();
}

class _Text extends _Shown {
  const _Text(this.text, this.lines);
  final String text;
  final List<TextSpan> lines;
}

class _Image extends _Shown {
  const _Image(this.bytes);
  final Uint8List bytes;
}

class _Unshown extends _Shown {
  const _Unshown(this.reason);
  final String reason;
}

const _imageExtensions = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'};

/// A file of the repository ([[Experience#code]], [[GM-17]]): highlighted,
/// with line numbers to tap for a range of lines and **Copy reference**,
/// find, and wrapping. [lines], from a reference, are selected and
/// scrolled to; with [revision] the file is shown as it is there,
/// read-only. Markdown can switch to its rendered preview; images show as
/// images. [actions] add what the screen opening it offers (edit, rename).
class CodeViewScreen extends StatefulWidget {
  const CodeViewScreen({
    super.key,
    required this.session,
    required this.path,
    this.lines,
    this.revision,
    this.actions = const [],
  });

  final RepositorySession session;
  final String path;
  final LineRange? lines;
  final String? revision;
  final List<Widget> actions;

  @override
  State<CodeViewScreen> createState() => _CodeViewScreenState();
}

class _CodeViewScreenState extends State<CodeViewScreen> {
  _Shown? _shown;
  LineRange? _selected;
  var _wrap = false;
  var _rendered = false;
  KitHost? _preview;

  final _scroll = ItemScrollController();
  final _find = TextEditingController();
  var _finding = false;
  List<int> _matches = const [];
  var _match = 0;

  String get _name => widget.path.substring(widget.path.lastIndexOf('/') + 1);
  String get _extension {
    final dot = _name.lastIndexOf('.');
    return dot < 0 ? '' : _name.substring(dot + 1).toLowerCase();
  }

  bool get _markdown => const {'md', 'markdown'}.contains(_extension);

  @override
  void initState() {
    super.initState();
    _selected = widget.lines;
    _wrap = _markdown || _extension == 'txt';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dark = Theme.of(context).brightness == Brightness.dark;
    _preview?.setTheme(dark: dark);
    _load(dark);
  }

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  Future<void> _load(bool dark) async {
    final shown = await _read(dark);
    if (!mounted) return;
    setState(() => _shown = shown);
    final lines = widget.lines;
    if (lines != null && shown is _Text) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.isAttached) {
          _scroll.jumpTo(
            index: (lines.from - 1).clamp(0, shown.lines.length - 1),
          );
        }
      });
    }
  }

  Future<_Shown> _read(bool dark) async {
    final session = widget.session;
    try {
      if (widget.revision case final revision?) {
        final text = await session.kitFiles().fileAt(widget.path, revision);
        return _Text(
          text,
          highlightLines(text, languageOf(widget.path), dark: dark),
        );
      }
      final file = session.state!.codeFiles
          .where((f) => f.path == widget.path)
          .firstOrNull;
      if (file != null && file.link) {
        return const _Unshown(
          'This is a symbolic link; the app doesn\'t follow those.',
        );
      }
      if (_imageExtensions.contains(_extension)) {
        return _Image(await session.readBytes(widget.path, kitImageLimit));
      }
      if (file != null && file.size > kitTextLimit) {
        return const _Unshown(
          'This file is larger than 2 MB, too large to show here.',
        );
      }
      final bytes = await session.readBytes(widget.path, kitTextLimit);
      final String text;
      try {
        text = decodeText(bytes, widget.path);
      } on FormatException {
        return _Unshown('${widget.path} is a binary file.');
      }
      return _Text(
        text,
        highlightLines(text, languageOf(widget.path), dark: dark),
      );
    } on KitReadException catch (error) {
      return _Unshown(error.message);
    } on Object catch (error) {
      return _Unshown("Couldn't read ${widget.path}: $error");
    }
  }

  /// A tap on line [line]'s number: a line alone, or the other end of a
  /// range that started with one line.
  void _tapLine(int line) {
    setState(() {
      final selected = _selected;
      if (selected == null || selected.from != selected.to) {
        _selected = (from: line, to: line);
      } else if (selected.from == line) {
        _selected = null;
      } else {
        _selected = line < selected.from
            ? (from: line, to: selected.from)
            : (from: selected.from, to: line);
      }
    });
  }

  void _copyReference() {
    final lines = _selected!;
    final reference = lineReference(
      widget.path,
      lines,
      revision: widget.revision,
    );
    Clipboard.setData(ClipboardData(text: reference));
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Copied $reference')));
  }

  void _search(String query) {
    final shown = _shown;
    if (shown is! _Text) return;
    final lower = query.toLowerCase();
    final lines = shown.text.split('\n');
    setState(() {
      _matches = query.isEmpty
          ? const []
          : [
              for (var i = 0; i < lines.length; i++)
                if (lines[i].toLowerCase().contains(lower)) i,
            ];
      _match = 0;
    });
    if (_matches.isNotEmpty) _scroll.jumpTo(index: _matches.first);
  }

  void _step(int by) {
    if (_matches.isEmpty) return;
    setState(() => _match = (_match + by) % _matches.length);
    _scroll.jumpTo(index: _matches[_match]);
  }

  void _toggleRendered() {
    final shown = _shown;
    if (shown is! _Text) return;
    final preview = _preview ??= KitHost(files: widget.session.kitFiles())
      ..updateContext(widget.session.kitContext())
      ..setTheme(dark: Theme.of(context).brightness == Brightness.dark);
    preview.show(
      KitMarkdown(
        // Content areas only, in the kit's protocol; with checkboxes off it
        // tags nothing.
        area: 'wiki',
        path: widget.path,
        source: shown.text,
        hash: fileHash(shown.text),
        checkboxes: false,
      ),
    );
    setState(() => _rendered = !_rendered);
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: _finding
            ? TextField(
                controller: _find,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: 'Find in $_name',
                  border: InputBorder.none,
                ),
                onChanged: _search,
                onSubmitted: (_) => _step(1),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_name),
                  Text(
                    widget.revision == null
                        ? widget.path
                        : '${widget.path} at ${widget.revision}, read-only',
                    style: theme.textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
        actions: [
          if (_finding) ...[
            Center(
              child: Text(
                _matches.isEmpty ? '0' : '${_match + 1}/${_matches.length}',
              ),
            ),
            IconButton(
              tooltip: 'Previous',
              icon: const Icon(Icons.keyboard_arrow_up),
              onPressed: () => _step(-1),
            ),
            IconButton(
              tooltip: 'Next',
              icon: const Icon(Icons.keyboard_arrow_down),
              onPressed: () => _step(1),
            ),
            IconButton(
              tooltip: 'Close find',
              icon: const Icon(Icons.close),
              onPressed: () => setState(() {
                _finding = false;
                _find.clear();
                _matches = const [];
              }),
            ),
          ] else if (shown is _Text) ...[
            IconButton(
              tooltip: 'Find',
              icon: const Icon(Icons.search),
              onPressed: () => setState(() => _finding = true),
            ),
            if (_markdown)
              IconButton(
                tooltip: _rendered ? 'Show the source' : 'Show it rendered',
                icon: Icon(_rendered ? Icons.code : Icons.visibility_outlined),
                onPressed: _toggleRendered,
              ),
            IconButton(
              tooltip: _wrap ? 'Don\'t wrap lines' : 'Wrap lines',
              icon: Icon(_wrap ? Icons.wrap_text : Icons.notes),
              isSelected: _wrap,
              onPressed: () => setState(() => _wrap = !_wrap),
            ),
          ],
          if (!_finding) ...[
            ...widget.actions,
            ShareMenu(
              session: widget.session,
              item: (kind: 'file', value: widget.path),
              path: widget.path,
            ),
          ],
        ],
      ),
      body: switch (shown) {
        null => const Center(child: CircularProgressIndicator()),
        _Unshown(:final reason) => Padding(
          padding: const EdgeInsets.all(24),
          child: Text(reason),
        ),
        _Image(:final bytes) => InteractiveViewer(
          maxScale: 8,
          child: Center(child: Image.memory(bytes)),
        ),
        _Text() when _rendered && _preview != null => KitView(host: _preview!),
        final _Text text => _lines(context, text),
      },
      bottomNavigationBar: _selected == null || shown is! _Text
          ? null
          : SafeArea(
              child: Material(
                color: theme.colorScheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Clear the selection',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => _selected = null),
                      ),
                      Expanded(
                        child: Text(
                          _selected!.from == _selected!.to
                              ? 'Line ${_selected!.from}'
                              : 'Lines ${_selected!.from}–${_selected!.to}',
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: _copyReference,
                        icon: const Icon(Icons.link, size: 18),
                        label: const Text('Copy reference'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _lines(BuildContext context, _Text text) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final style = TextStyle(
      fontFamily: 'monospace',
      fontSize: 13,
      height: 1.4,
      color: scheme.onSurface,
    );
    final digits = '${text.lines.length}'.length;
    final gutter = 12.0 + digits * 8.5;
    final longest = text.text
        .split('\n')
        .fold<int>(
          0,
          (longest, line) => line.length > longest ? line.length : longest,
        );
    final selected = _selected;
    final matches = _matches.toSet();
    Widget line(int index) {
      final number = index + 1;
      final inRange =
          selected != null && number >= selected.from && number <= selected.to;
      final code = Text.rich(text.lines[index], style: style, softWrap: _wrap);
      return Container(
        color: inRange
            ? scheme.primaryContainer
            : matches.contains(index)
            ? scheme.tertiaryContainer.withValues(alpha: 0.6)
            : null,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              key: ValueKey('line-$number'),
              onTap: () => _tapLine(number),
              child: SizedBox(
                width: gutter,
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    '$number',
                    textAlign: TextAlign.right,
                    semanticsLabel: 'Line $number',
                    style: style.copyWith(
                      color: inRange ? scheme.primary : scheme.outline,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: GestureDetector(
                onLongPress: () => _tapLine(number),
                child: code,
              ),
            ),
          ],
        ),
      );
    }

    final list = ScrollablePositionedList.builder(
      itemScrollController: _scroll,
      itemCount: text.lines.length,
      padding: const EdgeInsets.only(bottom: 24, top: 4),
      itemBuilder: (_, index) => line(index),
    );
    if (_wrap) return list;
    // Unwrapped, the lines scroll sideways together.
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = gutter + 16 + longest * 8.0;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width > constraints.maxWidth ? width : constraints.maxWidth,
            height: constraints.maxHeight,
            child: list,
          ),
        );
      },
    );
  }
}
