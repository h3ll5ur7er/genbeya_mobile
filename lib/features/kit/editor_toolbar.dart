import 'package:material_ui/material_ui.dart';

/// The row above the keyboard of the kit editor: formatting, references, mentions.
class EditorToolbar extends StatelessWidget {
  const EditorToolbar({
    super.key,
    required this.onCommand,
    this.onPhoto,
    this.markdown = true,
  });

  /// Whether the text is Markdown: then the formatting buttons and pickers
  /// show; for code only undo, redo and find.

  /// `bold`, `italic`, `heading`, `list`, `checkbox`, `link`, `undo`, `redo`,
  /// or `insert:<text>`.
  final void Function(String command) onCommand;

  /// Adds a photo, where the editor's text can have one (pages).
  final VoidCallback? onPhoto;
  final bool markdown;

  @override
  Widget build(BuildContext context) {
    Widget button(String label, String command, {String? tooltip}) =>
        TextButton(
          onPressed: () => onCommand(command),
          child: Text(label, semanticsLabel: tooltip ?? label),
        );
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            if (markdown) ...[
              button('H', 'heading', tooltip: 'Heading'),
              button('B', 'bold', tooltip: 'Bold'),
              button('I', 'italic', tooltip: 'Italic'),
              button('•', 'list', tooltip: 'List'),
              button('☐', 'checkbox', tooltip: 'Checkbox'),
              button('🔗', 'link', tooltip: 'Link'),
              button('[[', 'insert:[[', tooltip: 'Reference'),
              button('@', 'insert:@', tooltip: 'Mention'),
              button('//', 'insert://', tooltip: 'Date'),
            ],
            if (onPhoto != null)
              IconButton(
                tooltip: 'Photo',
                onPressed: onPhoto,
                icon: const Icon(Icons.add_a_photo_outlined, size: 20),
              ),
            button('↶', 'undo', tooltip: 'Undo'),
            button('↷', 'redo', tooltip: 'Redo'),
            IconButton(
              tooltip: 'Find and replace',
              onPressed: () => onCommand('find'),
              icon: const Icon(Icons.find_replace, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}
