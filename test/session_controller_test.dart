import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/storage/project_repo.dart';
import 'package:chalkboard_mvp/ui/controllers/session_controller.dart';
import 'package:chalkboard_mvp/ui/studio_mode.dart';

import 'project_session_test.dart' show FakeRepo;

StartupInk _emptyInk() => const StartupInk(
      boards: [],
      boardRevisions: [],
      infinite: [],
      infiniteRevision: 0,
      page: 0,
      mode: StudioMode.paged,
    );

void main() {
  test('openRepo 挂起期间 dispose：完成后不再恢复、不持有 session', () async {
    final repo = FakeRepo();
    final gate = Completer<ProjectRepo>();
    final ctl = SessionController();
    var restored = 0;
    final f = ctl.start(
      openRepo: () => gate.future,
      onSaved: (_) {},
      snapshotInk: _emptyInk,
      onRestore: (_, __) => restored++,
      onError: (_) {},
    );
    ctl.dispose();
    gate.complete(repo);
    await f;
    expect(restored, 0);
    expect(ctl.session, isNull);
  });

  test('StartupInk：只切模式/翻板也算现场状态（无笔画也要保留）', () {
    const ink = StartupInk(
      boards: [],
      boardRevisions: [],
      infinite: [],
      infiniteRevision: 0,
      page: 2,
      mode: StudioMode.infinite,
      stateChanged: true,
    );
    expect(ink.hasInk, isFalse);
    expect(ink.hasLiveState, isTrue);
    expect(_emptyInk().hasLiveState, isFalse);
  });

  test('dispose 取消重试定时器：不再重复 openRepo', () async {
    var calls = 0;
    final ctl = SessionController(retryDelay: const Duration(milliseconds: 20));
    await ctl.start(
      openRepo: () async {
        calls++;
        throw StateError('down');
      },
      onSaved: (_) {},
      snapshotInk: _emptyInk,
      onRestore: (_, __) {},
      onError: (_) {},
    );
    expect(calls, 1);
    ctl.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(calls, 1, reason: 'dispose 后不应继续重试');
  });
}
