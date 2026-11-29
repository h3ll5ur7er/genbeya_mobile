import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:genbeya_mobile/engines/attached_images.dart';
import 'package:genbeya_mobile/engines/image_engine.dart';
import 'package:image/image.dart' as img;

/// A camera photo: [width]×[height], rotated by its EXIF orientation 6
/// (shown turned 90°), with a GPS position and the camera's make.
Uint8List cameraPhoto(int width, int height) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(200, 80, 40));
  image.exif.imageIfd['Make'] = img.IfdValueAscii('PhoneMaker');
  image.exif.imageIfd.orientation = 6;
  image.exif.gpsIfd['GPSLatitude'] = img.IfdValueRational.list([
    img.Rational(47, 1),
    img.Rational(22, 1),
    img.Rational(0, 1),
  ]);
  return img.encodeJpg(image, quality: 95);
}

void main() {
  test('a camera photo: turned upright, 1600 on the long side, JPEG, nothing about the camera or the place', () {
    final original = cameraPhoto(4000, 3000);
    expect(metadataIn(original), contains('EXIF data'));
    final photo = prepareImage(original, camera: true);
    expect(photo.extension, 'jpg');
    expect(photo.photo, isTrue);
    // Orientation 6: the 4000×3000 sensor image stands 3000×4000.
    expect((photo.width, photo.height), (1200, 1600));
    expect(metadataIn(photo.bytes), isEmpty);
    final read = img.decodeJpg(photo.bytes)!;
    expect(read.exif.isEmpty, isTrue);
    expect((read.width, read.height), (1200, 1600));
  });

  test('a screenshot: PNG, up to 2560, text chunks dropped; a small one keeps its size', () {
    final shot = img.Image(width: 3000, height: 1000)
      ..textData = {'Comment': 'from my laptop'};
    final png = img.encodePng(shot);
    expect(metadataIn(png), ['text (tEXt)']);
    final prepared = prepareImage(png);
    expect(prepared.extension, 'png');
    expect(prepared.photo, isFalse);
    expect((prepared.width, prepared.height), (2560, 853));
    expect(metadataIn(prepared.bytes), isEmpty);
    final small = prepareImage(
      img.encodePng(img.Image(width: 300, height: 200)),
    );
    expect((small.width, small.height), (300, 200));
  });

  test('SVG, HEIC and what is no image are refused, with the reason', () {
    Uint8List text(String s) => Uint8List.fromList(s.codeUnits);
    expect(
      () =>
          prepareImage(text('<svg xmlns="http://www.w3.org/2000/svg"></svg>')),
      throwsA(
        isA<ImageException>().having(
          (e) => e.message,
          'message',
          contains('scripts'),
        ),
      ),
    );
    final heic = Uint8List.fromList([
      0,
      0,
      0,
      24,
      ...'ftypheic'.codeUnits,
      0,
      0,
      0,
      0,
    ]);
    expect(imageKind(heic), 'heic');
    expect(() => prepareImage(heic), throwsA(isA<ImageException>()));
    expect(() => prepareImage(text('hello')), throwsA(isA<ImageException>()));
  });

  test('names: date and slug from the alt text, numbered when taken; linked relative to the page', () {
    expect(
      imageSlug('Whiteboard: Q1 plan (draft)!'),
      'whiteboard-q1-plan-draft',
    );
    expect(imageSlug('  '), 'photo');
    expect(imageSlug('Ünïcode'), 'n-code');
    expect(imageSlug('x' * 70).length, 60);
    final taken = {
      'docs/images/2026-11-29-board.jpg',
      'docs/images/2026-11-29-board-2.jpg',
    };
    expect(
      imagePath('docs/images', '2026-11-29', 'Board', 'jpg', taken.contains),
      'docs/images/2026-11-29-board-3.jpg',
    );
    expect(pageImageFolder('docs'), 'docs/images');
    expect(
      pageImageReference(
        'docs/Meetings/Planning.md',
        'docs/images/2026-11-29-board.jpg',
        'Board [v2]',
      ),
      '![Board v2](../images/2026-11-29-board.jpg)',
    );
    expect(formatBytes(312 * 1024), '312 KB');
    expect(formatBytes(1468006), '1.4 MB');
  });
}
