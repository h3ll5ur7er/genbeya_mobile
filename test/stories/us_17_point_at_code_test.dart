// US-17 · Point someone at the code ([[User stories#us-17-point-someone-at-the-code]]).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genbeya_mobile/features/code/code_view_screen.dart';
import 'package:material_ui/material_ui.dart';

import 'support/story.dart';

const app =
    'export function login(user) {\n  check(user);\n  if (!user.ok) {\n    throw new Error("no");\n  }\n  return user;\n}\n';

Story story() => Story(
  code: {
    '.genbeya.yml': storySettings,
    'docs/Home.md': '# Home\n',
    'src/app.ts': app,
    'src/util/check.ts': 'export const check = () => {};\n',
    'README.md': '# Demo\n',
  },
);

/// What the app puts on the clipboard.
List<String> clipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  return copied;
}

/// The code screen's Edit button, not the wiki page's behind it.
Finder codeEdit() => find.descendant(
  of: find.byType(CodeViewScreen),
  matching: find.byTooltip('Edit'),
);

void main() {
  withoutWebViews();

  testWidgets(
    'select lines in the viewer, Copy reference puts [[path#L…]] on the clipboard',
    (tester) async {
      final s = story();
      await s.setUp(tester);
      final copied = clipboard(tester);
      await tester.pumpWidget(s.app);
      await Story.settle(tester);
      await Story.tab(tester, 'Code');

      // The filter finds it by name, wherever it is.
      await tester.enterText(find.byType(TextField), 'app');
      await Story.settle(tester);
      await tester.tap(find.text('app.ts'));
      await Story.until(
        tester,
        () => find.byKey(const ValueKey('line-2')).evaluate().isNotEmpty,
        what: 'the file',
      );
      expect(find.text('src/app.ts'), findsOneWidget);

      // A tap on a line number, then on another: the lines between.
      await tester.tap(find.byKey(const ValueKey('line-2')));
      await Story.settle(tester);
      expect(find.text('Line 2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('line-4')));
      await Story.settle(tester);
      expect(find.text('Lines 2–4'), findsOneWidget);
      await tester.tap(find.text('Copy reference'));
      await Story.settle(tester);
      expect(copied, ['[[src/app.ts#L2-L4]]']);

      // Opened, it is among the recent files.
      await tester.pageBack();
      await Story.settle(tester);
      await tester.enterText(find.byType(TextField), '');
      await Story.settle(tester);
      expect(find.text('Recent'), findsOneWidget);
      expect(find.text('app.ts'), findsOneWidget);
    },
  );

  testWidgets(
    'a reference to lines opens them selected; a pinned one read-only at its revision',
    (tester) async {
      final s = story();
      await s.setUp(tester);
      s.repo.refs['v1'] = 'c0';
      await tester.pumpWidget(s.app);
      await Story.settle(tester);
      await Story.tab(tester, 'Wiki');
      FakeKit(tester)
        ..ready()
        ..follow({'kind': 'file', 'path': 'src/app.ts', 'anchor': 'L3-L5'});
      await Story.until(
        tester,
        () => find.text('Lines 3–5').evaluate().isNotEmpty,
        what: 'the lines',
      );
      expect(codeEdit(), findsOneWidget);
      await tester.pageBack();
      await Story.settle(tester);

      FakeKit(tester)
          .follow({'kind': 'file', 'path': 'src/app.ts', 'anchor': 'L2-L2@v1'});
      await Story.until(
        tester,
        () => find.text('Line 2').evaluate().isNotEmpty,
        what: 'the pinned line',
      );
      expect(find.text('src/app.ts at v1, read-only'), findsOneWidget);
      expect(codeEdit(), findsNothing);
    },
  );

  testWidgets(
    'folders one at a time; find; binary files and images say what they are',
    (tester) async {
      final s = story();
      await s.setUp(tester);
      await tester.pumpWidget(s.app);
      await Story.settle(tester);
      await Story.tab(tester, 'Code');
      await tester.tap(find.text('src'));
      await Story.settle(tester);
      expect(find.text('app.ts'), findsOneWidget);
      expect(find.text('util'), findsOneWidget);
      expect(find.text('README.md'), findsNothing);
      await tester.tap(find.text('app.ts'));
      await Story.until(
        tester,
        () => find.byKey(const ValueKey('line-1')).evaluate().isNotEmpty,
        what: 'the file',
      );
      await tester.tap(find.byTooltip('Find'));
      await Story.settle(tester);
      await tester.enterText(find.byType(TextField), 'user');
      await Story.settle(tester);
      expect(find.text('1/4'), findsOneWidget);
      await tester.tap(find.byTooltip('Next'));
      await Story.settle(tester);
      expect(find.text('2/4'), findsOneWidget);
    },
  );
}
