import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../access/images/image_picking.dart';
import '../../engines/attached_images.dart';
import '../../engines/image_engine.dart';
import '../../managers/repository_session.dart';
import '../../managers/task_views.dart' show today;

/// Where photos come from; tests give their own.
final imagePickingProvider = Provider<ImagePicking>(
  (ref) => DeviceImagePicking(),
);

/// A photo ready to go into a page: its path in the wiki's images folder,
/// its bytes and the Markdown that shows it.
typedef AddedPhoto = ({String path, Uint8List bytes, String reference});

/// **Photo** ([[Experience#wiki]], US-28): takes a picture or picks one,
/// prepares it ([prepareImage]: upright, shrunk, no metadata), shows its
/// size and asks for its alt text. The photo for [page], named so as not
/// to take a name in the wiki or in [pending]; null when cancelled.
Future<AddedPhoto?> addPhoto(
  BuildContext context,
  WidgetRef ref, {
  required RepositorySession session,
  required String page,
  required Set<String> pending,
}) async {
  final camera = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Take a photo'),
            onTap: () => Navigator.pop(context, true),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose an image'),
            onTap: () => Navigator.pop(context, false),
          ),
        ],
      ),
    ),
  );
  if (camera == null || !context.mounted) return null;
  final messenger = ScaffoldMessenger.of(context);
  final PickedImage? picked;
  try {
    picked = await ref.read(imagePickingProvider).pick(camera: camera);
  } on Object catch (error) {
    messenger.showSnackBar(
      SnackBar(content: Text("Couldn't get the image: $error")),
    );
    return null;
  }
  if (picked == null || !context.mounted) return null;

  final PreparedImage image;
  try {
    image = await _preparing(
      context,
      Isolate.run(() => prepareImage(picked!.bytes, camera: picked.camera)),
    );
  } on ImageException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(error.message)));
    return null;
  }
  if (!context.mounted) return null;

  final alt = await showDialog<String>(
    context: context,
    builder: (_) => _PhotoDialog(image: image),
  );
  if (alt == null) return null;
  final state = session.state!;
  final folder = pageImageFolder(state.settings.wikiRoot);
  final existing = {
    for (final file in await session.git.listFiles(
      state.place.commitOf('wiki'),
    ))
      file.path,
  };
  final path = imagePath(
    folder,
    today(),
    alt,
    image.extension,
    (path) => existing.contains(path) || pending.contains(path),
    fallback: image.photo ? 'photo' : 'screenshot',
  );
  return (
    path: path,
    bytes: image.bytes,
    reference: pageImageReference(page, path, alt),
  );
}

/// [work], with a dialog saying so while it runs.
Future<T> _preparing<T>(BuildContext context, Future<T> work) async {
  final navigator = Navigator.of(context);
  var shown = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            SizedBox(width: 16),
            Expanded(
              child: Text(
                'Shrinking the image and removing where and how it was taken…',
              ),
            ),
          ],
        ),
      ),
    ),
  ).whenComplete(() => shown = false);
  try {
    return await work;
  } finally {
    if (shown) navigator.pop();
  }
}

class _PhotoDialog extends StatefulWidget {
  const _PhotoDialog({required this.image});

  final PreparedImage image;

  @override
  State<_PhotoDialog> createState() => _PhotoDialogState();
}

class _PhotoDialogState extends State<_PhotoDialog> {
  late final _alt =
      TextEditingController(text: widget.image.photo ? 'Photo' : 'Screenshot')
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.image.photo ? 5 : 10,
        );

  @override
  void dispose() {
    _alt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.image;
    return AlertDialog(
      title: const Text('Add the photo'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 200),
              child: Center(
                child: Image.memory(image.bytes, fit: BoxFit.contain),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '${image.width} × ${image.height} · ${formatBytes(image.bytes.length)} · '
              '${image.extension.toUpperCase()}, without location or camera data',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            Text(
              'Once committed it stays in the repository\'s history for good.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _alt,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'What it shows',
                helperText: 'The alt text, and the file\'s name.',
              ),
              onSubmitted: (_) => Navigator.pop(context, _alt.text.trim()),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _alt.text.trim()),
          child: const Text('Add'),
        ),
      ],
    );
  }
}
