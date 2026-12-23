import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genbeya_mobile/access/git/git_remote.dart';
import 'package:genbeya_mobile/access/native/native_git_objects.dart';
import 'package:genbeya_mobile/access/native/native_git_writer.dart';
import 'package:genbeya_mobile/access/native/transfers.dart';
import 'package:genbeya_mobile/access/storage/json_store.dart';
import 'package:genbeya_mobile/engines/pull_engine.dart';
import 'package:genbeya_mobile/engines/pull_requests.dart';
import 'package:genbeya_mobile/managers/content_writer.dart';
import 'package:genbeya_mobile/managers/pull_writer.dart';
import 'package:genbeya_mobile/managers/pulls.dart';
import 'package:genbeya_mobile/managers/repository_session.dart';
import 'package:genbeya_mobile/managers/sync_manager.dart';
import 'package:genbeya_mobile/src/rust/api/git.dart' as core;
import 'package:genbeya_mobile/src/rust/frb_generated.dart';
import 'package:genbeya_mobile/src/rust/git.dart' as core;

/// Reviewing through the Rust core ([[GM-21]], D9): pull requests in the
/// checkout live on their source branch, which the phone doesn't check
/// out. A verdict is committed onto that branch and the next sync pushes
/// it there, over a teammate's commit made meanwhile.
const library = 'native/genbeya_core/target/release/libgenbeya_core.so';

String git(String dir, List<String> args) {
  final result = Process.runSync('git', args, workingDirectory: dir);
  if (result.exitCode != 0) throw StateError('git $args: ${result.stderr}');
  return (result.stdout as String).trim();
}

const pullFile = '''---
id: PR-1
title: Verify tokens
status: open
author: desk
source: feature
target: main
reviewers: [Alice]
---

Implements the verifier.

- [ ] Update the changelog
''';

void main() {
  final built = File(library).existsSync();
  final skip = built ? null : 'build the Git core first (native/genbeya_core)';
  late Directory tmp;
  late String remote;
  late String desk;
  late String phone;
  const signer = (name: 'Alice', email: 'alice@example.com');

  setUpAll(() async {
    if (built) {
      await RustLib.init(externalLibrary: ExternalLibrary.open(library));
    }
  });

  setUp(() async {
    if (!built) return;
    tmp = Directory.systemTemp.createTempSync('review');
    remote = '${tmp.path}/remote.git';
    desk = '${tmp.path}/desk';
    phone = '${tmp.path}/phone';
    git(tmp.path, ['init', '--bare', '-q', '-b', 'main', remote]);
    git(tmp.path, ['clone', '-q', remote, desk]);
    git(desk, ['config', 'user.name', 'Desk']);
    git(desk, ['config', 'user.email', 'desk@example.com']);
    File('$desk/app.ts').writeAsStringSync('export const a = 1;\n');
    git(desk, ['add', '-A']);
    git(desk, ['commit', '-q', '-m', 'Seed']);
    git(desk, ['push', '-q', 'origin', 'main']);
    git(desk, ['switch', '-q', '-c', 'feature']);
    File('$desk/app.ts').writeAsStringSync('export const a = 2;\n');
    Directory('$desk/pulls').createSync();
    File('$desk/pulls/PR-1.md').writeAsStringSync(pullFile);
    git(desk, ['add', '-A']);
    git(desk, ['commit', '-q', '-m', 'Open PR-1: Verify tokens']);
    git(desk, ['push', '-q', 'origin', 'feature']);
    git(desk, ['switch', '-q', 'main']);
    await runTransfer(
      core.cloneRepository(
        url: 'file://$remote',
        dir: phone,
        branch: 'main',
        extraBranches: const [],
        remote: const core.RemoteOptions(
          auth: core.Auth.none(),
          trustedHostKeys: [],
        ),
        operationId: BigInt.from(21),
      ),
    );
  });

  tearDown(() {
    if (built) tmp.deleteSync(recursive: true);
  });

  test('D9: a verdict goes onto the source branch without switching, and sync pushes it there', () async {
    final gitWriter = NativeGitWriter(phone);
    final session = RepositorySession(
      NativeGitObjects(phone),
      folderName: 'phone',
      author: 'Alice',
    );
    await session.load();
    final writer = ContentWriter(
      dir: phone,
      git: gitWriter,
      journal: JsonStore(File('${tmp.path}/journal.json')),
      signer: () async => signer,
    );
    final pulls = PullsManager(
      session: session,
      git: gitWriter,
      access: () async => const RemoteAccess.none(),
    );
    final sync = SyncManager(
      git: gitWriter,
      objects: NativeGitObjects(phone),
      writer: writer,
      access: () async => const RemoteAccess.none(),
      signer: () async => signer,
      handle: () => 'alice',
    );

    // The phone has main only; the pull request's file is on feature.
    expect(await pulls.list(), isEmpty);
    await gitWriter.fetchBranches(['feature'], null, const RemoteAccess.none());
    final listed = await pulls.list();
    expect(listed.single.pull.branch, 'feature');
    final view = await pulls.view(listed.single.pull);
    expect(view.missing, isEmpty);
    expect(view.comparison.ahead, 1);

    final writes = PullWriter(
      session: session,
      writer: writer,
      now: () => DateTime(2026, 12, 23, 10, 30),
    );
    final head = view.comparison.head!;
    final saved = await writes.addVerdict(
      view.pull,
      'approved',
      text: 'Ship it.',
      commit: head,
    );
    expect(saved.branch, 'feature');
    // Not checked out, and nothing in the working tree changed.
    expect(git(phone, ['rev-parse', '--abbrev-ref', 'HEAD']), 'main');
    expect(git(phone, ['status', '--porcelain']), isEmpty);
    expect(
      git(phone, ['log', '-1', '--format=%s', 'feature']),
      'Update PR-1: Verify tokens',
    );
    expect(
      git(phone, ['rev-parse', 'feature@{upstream}']),
      git(phone, ['rev-parse', 'origin/feature']),
    );

    // Meanwhile the author pushes more code to feature.
    git(desk, ['switch', '-q', 'feature']);
    git(desk, ['pull', '-q', 'origin', 'feature']);
    File('$desk/app.ts').writeAsStringSync('export const a = 3;\n');
    git(desk, ['commit', '-q', '-am', 'Address the review']);
    git(desk, ['push', '-q', 'origin', 'feature']);

    await session.load();
    final report = await sync.sync(session.state!);
    expect(report.pushed['feature'], 1);
    expect(report.rescued, isEmpty);
    final onRemote = git(tmp.path, [
      '--git-dir',
      remote,
      'show',
      'feature:pulls/PR-1.md',
    ]);
    expect(onRemote, contains('**Alice — 2026-12-23 10:30'));
    expect(onRemote, contains('— approved `$head`:** Ship it.'));
    expect(
      git(tmp.path, ['--git-dir', remote, 'show', 'feature:app.ts']),
      'export const a = 3;',
    );
    expect(
      git(tmp.path, [
        '--git-dir',
        remote,
        'log',
        '--format=%s',
        '-2',
        'feature',
      ]).split('\n'),
      ['Update PR-1: Verify tokens', 'Address the review'],
    );
    // main is as it was.
    expect(
      git(tmp.path, ['--git-dir', remote, 'log', '--format=%s', 'main']),
      'Seed',
    );

    // Read back: the approval is stale now, the code changed after it.
    final again = await pulls.view((await pulls.list()).single.pull);
    final approval = again.approvals.reviewers.single;
    expect(approval.person, 'Alice');
    expect(approval.approval, 'stale');
    expect(
      parsePullBody(again.pull.body).replies.single.verdict?.kind,
      'approved',
    );
  }, skip: skip);

  test('a branch the remote lacks takes no replies', () async {
    final gitWriter = NativeGitWriter(phone);
    final session = RepositorySession(
      NativeGitObjects(phone),
      folderName: 'phone',
      author: 'Alice',
    );
    await session.load();
    final writer = ContentWriter(
      dir: phone,
      git: gitWriter,
      journal: JsonStore(File('${tmp.path}/journal.json')),
      signer: () async => signer,
    );
    await gitWriter.fetchBranches(['feature'], null, const RemoteAccess.none());
    final pull = (await PullsManager(
      session: session,
      git: null,
      access: null,
    ).list()).single.pull;
    // The phone has its own copy of the branch; the remote's is gone.
    git(phone, ['branch', 'feature', 'origin/feature']);
    git(phone, ['update-ref', '-d', 'refs/remotes/origin/feature']);
    final writes = PullWriter(session: session, writer: writer);
    await expectLater(
      writes.addReply(pull, 'Hello'),
      throwsA(
        isA<PullException>().having(
          (e) => e.message,
          'message',
          contains("feature isn't on the remote"),
        ),
      ),
    );
    expect(
      git(phone, ['log', '-1', '--format=%s', 'feature']),
      'Open PR-1: Verify tokens',
    );
  }, skip: skip);
}
