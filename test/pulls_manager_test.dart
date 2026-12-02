import 'package:flutter_test/flutter_test.dart';
import 'package:genbeya_mobile/managers/pulls.dart';
import 'package:genbeya_mobile/managers/repository_session.dart';

import 'support/fake_git.dart';

String pull(String id, {String source = 'feature', String status = 'open'}) =>
    '---\nid: $id\ntitle: $id title\nstatus: $status\nsource: $source\ntarget: main\n---\n\n- [ ] one\n- [x] two\n';

void main() {
  test('in the checkout: the files here, then those only on branches, read-only, from the source branch', () async {
    final git = FakeGit()
      ..refs['HEAD'] = 'c1'
      ..commit('c1', {
        'pulls/PR-1.md': pull('PR-1'),
        'pulls/notes/x.md': 'not one',
      })
      ..commit('f1', {
        'pulls/PR-2.md': pull('PR-2'),
        'pulls/PR-1.md': pull('PR-1', status: 'merged'),
      })
      ..commit('f2', {'pulls/PR-2.md': pull('PR-2', status: 'draft')})
      ..commit('x1', {});
    git.tips.addAll([
      (name: 'main', commit: 'c1', remote: false),
      (name: 'origin/other', commit: 'f1', remote: true),
      (name: 'origin/feature', commit: 'f2', remote: true),
      (name: 'origin/broken', commit: 'missing', remote: true),
    ]);
    final session = RepositorySession(git, folderName: 'demo');
    await session.load();
    final pulls = PullsManager(session: session, git: null, access: null);
    final items = await pulls.list();
    expect(
      [for (final i in items) (i.pull.id, i.pull.status, i.pull.branch)],
      [
        ('PR-1', 'open', null),
        // PR-2's source is feature, which has it: that copy wins.
        ('PR-2', 'draft', 'feature'),
      ],
    );
    expect(items.first.openTodos, 1);
    expect(pulls.problems.single.branch, 'broken');
  });

  test('on the content branch: those there, and no branch is read', () async {
    final git = FakeGit()
      ..refs['HEAD'] = 'c1'
      ..commit('c1', {'src/a.ts': 'x'})
      ..commit('k1', {
        '.genbeya-content': '[areas]\n\tpulls = branch\n',
        'pulls/PR-5.md': pull('PR-5'),
      })
      ..refs['refs/remotes/origin/genbeya'] = 'k1'
      ..commit('f1', {'pulls/PR-6.md': pull('PR-6')});
    git.tips.add((name: 'origin/feature', commit: 'f1', remote: true));
    final session = RepositorySession(git, folderName: 'demo');
    await session.load();
    final items = await PullsManager(
      session: session,
      git: null,
      access: null,
    ).list();
    expect([for (final i in items) i.pull.id], ['PR-5']);
  });

  test(
    'a branch is compared where the phone has it: local first, else the remote',
    () {
      final tips = [
        (name: 'main', commit: 'a', remote: false),
        (name: 'origin/main', commit: 'b', remote: true),
        (name: 'origin/feature', commit: 'c', remote: true),
      ];
      expect(branchRef(tips, 'main'), 'main');
      expect(branchRef(tips, 'feature'), 'origin/feature');
      expect(branchRef(tips, 'gone'), isNull);
    },
  );
}
