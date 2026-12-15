import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ui/gestures/pointer_arbiter.dart';

PointerDownEvent _down(int id, Offset p) =>
    PointerDownEvent(pointer: id, position: p, kind: PointerDeviceKind.touch);
PointerMoveEvent _move(int id, Offset p) =>
    PointerMoveEvent(pointer: id, position: p, kind: PointerDeviceKind.touch);
PointerUpEvent _up(int id, Offset p) =>
    PointerUpEvent(pointer: id, position: p, kind: PointerDeviceKind.touch);
PointerCancelEvent _cancel(int id, Offset p) =>
    PointerCancelEvent(pointer: id, position: p, kind: PointerDeviceKind.touch);

/// 记录仲裁器发出的决策。
class _Log {
  final List<String> events = [];
  int begins = 0;
  int ends = 0;
  int cancels = 0;
  int navStarts = 0;
  int navUpdates = 0;
  int navEnds = 0;
  int assistMoves = 0;
  int assistDowns = 0;
  Offset? navStartPair;
  bool defer = true;
  bool assist = false;
  bool assistTakes = true;

  PointerArbiter build() => PointerArbiter(
        onStrokeBegin: (_) {
          begins++;
          events.add('begin');
        },
        onStrokeExtend: (_) => events.add('extend'),
        onStrokeEnd: () {
          ends++;
          events.add('end');
        },
        onStrokeCancel: () {
          cancels++;
          events.add('cancel');
        },
        onNavStart: (pair, assist) {
          navStarts++;
          navStartPair = pair;
          events.add('navStart(assist:$assist)');
        },
        onNavUpdate: (_, __) {
          navUpdates++;
          events.add('navUpdate');
        },
        onNavEnd: () {
          navEnds++;
          events.add('navEnd');
        },
        assistArmed: () => assist,
        onAssistDown: (_) {
          assistDowns++;
          return assistTakes;
        },
        onAssistMove: (_) {
          assistMoves++;
          events.add('assistMove');
        },
        canDeferStroke: () => defer,
      );
}

void main() {
  test('延迟落笔：单指移动超过阈值才落笔，笔迹从落点开始', () {
    final log = _Log();
    final a = log.build();

    a.down(_down(1, const Offset(100, 100)));
    expect(log.begins, 0, reason: '按下不落笔');

    a.move(_move(1, const Offset(102, 100))); // 2pt < 4pt
    expect(log.begins, 0);

    a.move(_move(1, const Offset(120, 100))); // 20pt
    expect(log.begins, 1);
    expect(log.events, ['begin', 'extend']);

    a.up(_up(1, const Offset(120, 100)));
    expect(log.ends, 1);
  });

  test('双指：第二指落下直接进候选，不产生任何笔画', () {
    final log = _Log();
    final a = log.build();

    a.down(_down(1, const Offset(100, 100)));
    a.down(_down(2, const Offset(200, 120)));
    expect(log.begins, 0);

    a.move(_move(1, const Offset(60, 100)));
    a.move(_move(2, const Offset(160, 120)));
    expect(log.begins, 0, reason: '双指操作不留笔画');
    expect(log.navStarts, 1);
    // 候选期武装：以第二指落下时的质心为基线。
    expect(log.navStartPair, const Offset(150, 110));

    a.up(_up(1, const Offset(60, 100)));
    a.up(_up(2, const Offset(160, 120)));
    expect(log.navEnds, 1);
    expect(log.ends, 0, reason: '没有笔画要提交');
  });

  test('轻点：抬起时补一个点（与延迟落笔前一致）', () {
    final log = _Log();
    final a = log.build();

    a.down(_down(1, const Offset(100, 100)));
    a.up(_up(1, const Offset(100, 100)));
    expect(log.begins, 1);
    expect(log.ends, 1);
  });

  test('板擦不延迟：按下即落笔（落点即擦）', () {
    final log = _Log()..defer = false;
    final a = log.build();

    a.down(_down(1, const Offset(100, 100)));
    expect(log.begins, 1);
  });

  test('已在书写时两指都动起来 → 弃笔转导航（接管用当前质心）', () {
    final log = _Log();
    final a = log.build();

    a.down(_down(1, const Offset(100, 100)));
    a.move(_move(1, const Offset(140, 100))); // 确认书写，位移 40 ≥ 16
    a.down(_down(2, const Offset(200, 120))); // 首笔已认真书写：不弃笔
    expect(log.cancels, 0);

    a.move(_move(1, const Offset(120, 100)));
    a.move(_move(2, const Offset(160, 120)));
    expect(log.cancels, 1);
    expect(log.navStarts, 1);
    expect(log.navStartPair, isNull, reason: '接管用当前质心，画布零跳动');
  });

  test('第二指独自明显移动、第一指往回走 → 也算导航证据', () {
    final log = _Log();
    final a = log.build();

    a.down(_down(1, const Offset(100, 100)));
    a.move(_move(1, const Offset(120, 100))); // 位移 20
    a.down(_down(2, const Offset(200, 120)));
    a.move(_move(1, const Offset(108, 100))); // 第一指往回走，位移 8 < 12
    a.move(_move(2, const Offset(240, 120))); // 第二指位移 40 > 24

    expect(log.cancels, 1);
    expect(log.navStarts, 1);
  });

  test('手掌只贴着不动：书写不受影响', () {
    final log = _Log();
    final a = log.build();

    a.down(_down(1, const Offset(100, 100)));
    a.move(_move(1, const Offset(140, 100)));
    a.down(_down(2, const Offset(200, 120))); // 手掌落下
    a.move(_move(1, const Offset(150, 100)));
    a.move(_move(2, const Offset(202, 120))); // 手掌几乎不动
    expect(log.cancels, 0);
    expect(log.navStarts, 0);
  });

  test('系统取消手势：书写中的笔画丢弃，不提交', () {
    final log = _Log();
    final a = log.build();

    a.down(_down(1, const Offset(100, 100)));
    a.move(_move(1, const Offset(120, 100)));
    a.up(_cancel(1, const Offset(120, 100)));

    expect(log.cancels, 1);
    expect(log.ends, 0);
  });

  test('系统取消手势：挂起的落笔不补点', () {
    final log = _Log();
    final a = log.build();

    a.down(_down(1, const Offset(100, 100)));
    a.up(_cancel(1, const Offset(100, 100)));

    expect(log.begins, 0);
    expect(log.ends, 0);
  });

  test('手势助手：按住把手时画布触点交给宿主', () {
    final log = _Log()..assist = true;
    final a = log.build();

    a.down(_down(1, const Offset(100, 100)));
    expect(log.begins, 0);
    a.move(_move(1, const Offset(120, 100)));
    expect(log.assistMoves, 1);
    expect(log.assistDowns, 1);
  });

  test('手势助手：接管后第二指落下不再触发 onAssistDown（拖动基线不被重置）', () {
    final log = _Log()..assist = true;
    final a = log.build();

    a.down(_down(1, const Offset(100, 100)));
    expect(log.assistDowns, 1);
    a.down(_down(2, const Offset(200, 100)));
    expect(log.assistDowns, 1, reason: '第二指不应再次接管并重置宿主拖板基线');
    a.move(_move(1, const Offset(130, 100)));
    expect(log.assistMoves, 1);
  });
}
