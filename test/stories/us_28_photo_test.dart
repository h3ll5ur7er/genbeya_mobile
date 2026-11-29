// US-28 · Add a photo of the whiteboard ([[User stories#us-28-add-a-photo-of-the-whiteboard]]).
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:genbeya_mobile/access/images/image_picking.dart';
import 'package:genbeya_mobile/engines/image_engine.dart';
import 'package:genbeya_mobile/features/wiki/add_photo.dart';
import 'package:genbeya_mobile/managers/task_views.dart' show today;
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'support/story.dart';

const notes = '# Planning\n\n- [ ] Decide the plan\n';

/// The camera: a 4000×3000 photo with the place and the camera in it.
class FakeCamera implements ImagePicking {
  var asked = 0;

  @override
  Future<PickedImage?> pick({required bool camera}) async {
    asked++;
    final image = img.Image(width: 4000, height: 3000);
    image.exif.imageIfd['Make'] = img.IfdValueAscii('PhoneMaker');
    image.exif.gpsIfd['GPSLatitude'] = img.IfdValueRational.list([
      img.Rational(47, 1),
      img.Rational(22, 1),
      img.Rational(0, 1),
    ]);
    return (bytes: img.encodeJpg(image), camera: camera);
  }
}

Future<(Story, FakeKit)> editNotes(WidgetTester tester) async {
  final s = Story(
    code: {
      '.genbeya.yml': storySettings,
      'docs/Home.md': '# Home\n',
      'docs/Meetings/Planning.md': notes,
    },
  );
  await s.setUp(tester);
  s.more.add(imagePickingProvider.overrideWithValue(FakeCamera()));
  await tester.pumpWidget(s.app);
  await Story.settle(tester);
  await Story.tab(tester, 'Wiki');
  FakeKit(tester)
    ..ready()
    ..follow({'kind': 'file', 'path': 'docs/Meetings/Planning.md'});
  await Story.settle(tester);
  await tester.tap(find.byTooltip('Edit'));
  await Story.settle(tester);
  return (s, FakeKit(tester)..ready());
}

Future<void> takePhoto(WidgetTester tester, String alt) async {
  await tester.tap(find.byTooltip('Photo'));
  await Story.settle(tester);
  await tester.tap(find.text('Take a photo'));
  await Story.until(
    tester,
    () => find.text('Add the photo').evaluate().isNotEmpty,
    what: 'the photo to be prepared',
  );
  await tester.enterText(find.byType(TextField).last, alt);
  await tester.tap(find.text('Add'));
  await Story.settle(tester);
}

void main() {
  withoutWebViews();

  testWidgets(
    'a photo: shrunk, without the place or the camera, its size shown, then in one commit with the page',
    (tester) async {
      final (s, kit) = await editNotes(tester);
      await tester.tap(find.byTooltip('Photo'));
      await Story.settle(tester);
      await tester.tap(find.text('Take a photo'));
      await Story.until(
        tester,
        () => find.text('Add the photo').evaluate().isNotEmpty,
        what: 'the photo to be prepared',
      );
      expect(find.textContaining('1600 × 1200'), findsOneWidget);
      expect(find.textContaining('KB'), findsOneWidget);
      expect(
        find.textContaining('without location or camera data'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byType(TextField).last,
        'Whiteboard: the plan',
      );
      await tester.tap(find.text('Add'));
      await Story.settle(tester);

      // The kit puts the reference where the cursor was; here, at the end.
      final image = 'docs/images/${today()}-whiteboard-the-plan.jpg';
      final reference =
          '![Whiteboard: the plan](../images/${today()}-whiteboard-the-plan.jpg)';
      kit.save('$notes\n$reference\n');
      await s.committed(tester, 'Edit docs/Meetings/Planning.md');
      expect(s.git.messages, ['Edit docs/Meetings/Planning.md']);
      final committed = s.repo.commits[s.repo.refs['HEAD']]!;
      expect(s.file('docs/Meetings/Planning.md'), contains(reference));
      final bytes = Uint8List.fromList(committed[image]!);
      expect(imageKind(bytes), 'jpg');
      expect(metadataIn(bytes), isEmpty);
      expect(img.decodeJpg(bytes)!.width, 1600);
    },
  );

  testWidgets('a photo whose reference was taken out again is not committed', (
    tester,
  ) async {
    final (s, kit) = await editNotes(tester);
    await takePhoto(tester, 'Board');
    kit.save('$notes\nNo photo after all.\n');
    await s.committed(tester, 'Edit docs/Meetings/Planning.md');
    final committed = s.repo.commits[s.repo.refs['HEAD']]!;
    expect(committed.keys.where((p) => p.contains('images/')), isEmpty);
  });

  testWidgets('the same name twice is numbered', (tester) async {
    final (s, kit) = await editNotes(tester);
    await takePhoto(tester, 'Board');
    await takePhoto(tester, 'Board');
    final day = today();
    kit.save(
      '$notes\n![Board](../images/$day-board.jpg)\n![Board](../images/$day-board-2.jpg)\n',
    );
    await s.committed(tester, 'Edit docs/Meetings/Planning.md');
    final committed = s.repo.commits[s.repo.refs['HEAD']]!;
    expect(committed.keys.where((p) => p.contains('images/')).toSet(), {
      'docs/images/$day-board.jpg',
      'docs/images/$day-board-2.jpg',
    });
  });
}
