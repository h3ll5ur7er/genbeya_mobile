import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

/// An image the user took or chose, as its file's bytes.
typedef PickedImage = ({Uint8List bytes, bool camera});

/// Where images come from: the camera or the photo library ([[GM-16]]).
abstract interface class ImagePicking {
  /// The image taken with the camera, or chosen; null when cancelled.
  Future<PickedImage?> pick({required bool camera});
}

/// The device's camera and photo library.
class DeviceImagePicking implements ImagePicking {
  final _picker = ImagePicker();

  @override
  Future<PickedImage?> pick({required bool camera}) async {
    final file = await _picker.pickImage(
      source: camera ? ImageSource.camera : ImageSource.gallery,
      // The app strips metadata itself; asking for less spares the
      // photo-library permission on iOS.
      requestFullMetadata: false,
    );
    if (file == null) return null;
    return (bytes: await file.readAsBytes(), camera: camera);
  }
}
