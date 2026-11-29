/// Preparing an image before anything is written ([[Attached images#adding-an-image]],
/// [[GM-16]]): the camera's rotation applied to the pixels, photos shrunk
/// to 1600 pixels on the long side and screenshots to 2560, photos encoded
/// as JPEG at quality 82 and screenshots as PNG, every metadata block
/// dropped, and the result checked for any left. Pure Dart: run it off the
/// main isolate, it takes a moment for a 12-megapixel photo.
library;

import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// The largest image added, after preparing it.
const imageLimit = 5 * 1024 * 1024;

/// Photos are shrunk to this many pixels on the long side, screenshots to
/// [screenshotSide].
const photoSide = 1600;
const screenshotSide = 2560;

/// What a prepared image is.
typedef PreparedImage = ({
  Uint8List bytes,

  /// `jpg`, `png` or `gif`.
  String extension,
  int width,
  int height,

  /// A photo (from the camera, or a JPEG), else a screenshot.
  bool photo,
});

/// Why an image can't be added, to show.
class ImageException implements Exception {
  const ImageException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The kind of image [bytes] hold, by their first bytes: `jpg`, `png`,
/// `gif`, `webp`, `heic`, `svg`, or null.
String? imageKind(Uint8List bytes) {
  bool starts(List<int> magic, [int at = 0]) =>
      bytes.length >= at + magic.length &&
      [for (var i = 0; i < magic.length; i++) bytes[at + i]].join(',') ==
          magic.join(',');
  if (starts([0xff, 0xd8, 0xff])) return 'jpg';
  if (starts([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) return 'png';
  if (starts([0x47, 0x49, 0x46, 0x38])) return 'gif';
  if (starts([0x52, 0x49, 0x46, 0x46]) && starts([0x57, 0x45, 0x42, 0x50], 8)) {
    return 'webp';
  }
  if (starts([0x66, 0x74, 0x79, 0x70], 4)) {
    final brand = String.fromCharCodes(bytes.sublist(8, 12));
    if (const {
      'heic',
      'heix',
      'heim',
      'heis',
      'mif1',
      'msf1',
    }.contains(brand)) {
      return 'heic';
    }
  }
  final head = String.fromCharCodes(
    bytes.sublist(0, bytes.length < 256 ? bytes.length : 256),
  ).trimLeft().toLowerCase();
  if (head.startsWith('<svg') ||
      (head.startsWith('<?xml') && head.contains('<svg'))) {
    return 'svg';
  }
  return null;
}

/// Prepares [bytes] to be added. [camera] says it was just taken, which
/// makes it a photo whatever its type.
PreparedImage prepareImage(Uint8List bytes, {bool camera = false}) {
  final kind = imageKind(bytes);
  switch (kind) {
    case 'svg':
      throw const ImageException(
        "SVG images can't be added: they can carry scripts.",
      );
    case 'heic':
      throw const ImageException(
        "HEIC images can't be read here yet: choose it again from the photo library, which hands it over as JPEG.",
      );
    case null:
      throw const ImageException("This isn't an image the app can add.");
    case 'gif':
      // GIFs are kept as they are: re-encoding would lose their frames.
      final gif = img.decodeGif(bytes);
      if (gif == null) throw const ImageException("This GIF can't be read.");
      return _checked((
        bytes: bytes,
        extension: 'gif',
        width: gif.width,
        height: gif.height,
        photo: false,
      ));
  }
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const ImageException("This image can't be read.");
  final photo = camera || kind == 'jpg';
  var image = img.bakeOrientation(decoded);
  final side = photo ? photoSide : screenshotSide;
  if (image.width > side || image.height > side) {
    image = image.width >= image.height
        ? img.copyResize(
            image,
            width: side,
            interpolation: img.Interpolation.average,
          )
        : img.copyResize(
            image,
            height: side,
            interpolation: img.Interpolation.average,
          );
  }
  // Nothing of the original's metadata goes along: no EXIF (position,
  // camera), no text chunks, no colour profile.
  image.exif.clear();
  image.textData = null;
  image.iccProfile = null;
  final encoded = photo
      ? img.encodeJpg(image, quality: 82)
      : img.encodePng(image);
  return _checked((
    bytes: encoded,
    extension: photo ? 'jpg' : 'png',
    width: image.width,
    height: image.height,
    photo: photo,
  ));
}

PreparedImage _checked(PreparedImage image) {
  final left = metadataIn(image.bytes);
  if (left.isNotEmpty) {
    throw ImageException(
      'The image still has ${left.join(', ')} in it, so it was not added.',
    );
  }
  if (image.bytes.length > imageLimit) {
    throw ImageException(
      'The image is ${formatBytes(image.bytes.length)} even when shrunk; the limit is ${formatBytes(imageLimit)}.',
    );
  }
  return image;
}

/// The metadata blocks [bytes] hold: in a JPEG its APP1 to APP15 segments
/// (EXIF, XMP, IPTC, colour profiles) and comments; in a PNG its `eXIf`
/// and text chunks. GIFs are kept as they are and not looked into.
List<String> metadataIn(Uint8List bytes) => switch (imageKind(bytes)) {
  'jpg' => _jpegMetadata(bytes),
  'png' => _pngMetadata(bytes),
  _ => const [],
};

List<String> _jpegMetadata(Uint8List bytes) {
  final found = <String>[];
  var at = 2;
  while (at + 4 <= bytes.length) {
    if (bytes[at] != 0xff) break;
    final marker = bytes[at + 1];
    // Start of scan: the image data follows, no more segments.
    if (marker == 0xda) break;
    final length = (bytes[at + 2] << 8) | bytes[at + 3];
    if (marker >= 0xe1 && marker <= 0xef) {
      final name = String.fromCharCodes(
        bytes.sublist(at + 4, (at + 14).clamp(0, bytes.length)),
      );
      found.add(
        name.startsWith('Exif')
            ? 'EXIF data'
            : name.startsWith('http')
            ? 'XMP data'
            : name.startsWith('ICC')
            ? 'a colour profile'
            : marker == 0xed
            ? 'IPTC data'
            : 'an APP${marker - 0xe0} block',
      );
    } else if (marker == 0xfe) {
      found.add('a comment');
    }
    at += 2 + length;
  }
  return found;
}

List<String> _pngMetadata(Uint8List bytes) {
  final found = <String>[];
  var at = 8;
  while (at + 8 <= bytes.length) {
    final length =
        (bytes[at] << 24) |
        (bytes[at + 1] << 16) |
        (bytes[at + 2] << 8) |
        bytes[at + 3];
    final type = String.fromCharCodes(bytes.sublist(at + 4, at + 8));
    if (type == 'eXIf') found.add('EXIF data');
    if (const {'tEXt', 'zTXt', 'iTXt'}.contains(type)) {
      found.add('text ($type)');
    }
    if (type == 'IEND') break;
    at += 12 + length;
  }
  return found;
}

/// A size as people read it: `312 KB`, `1.4 MB`.
String formatBytes(int bytes) => bytes < 1024 * 1024
    ? '${(bytes / 1024).ceil()} KB'
    : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
