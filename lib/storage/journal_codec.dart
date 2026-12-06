import 'dart:ui' as ui;

import '../document/board_event.dart';
import '../engine/stroke.dart';
import '../storage/board_codec.dart';
import 'project_record.dart';

/// journal 的 JSON 行编解码 + 快照合并（存储层共用）。
class JournalCodec {
  JournalCodec._();

  static Map<String, dynamic> encode(JournalEntry e) {
    final b = <String, dynamic>{'b': e.board, 'rev': e.event.revision};
    switch (e.event) {
      case StrokesAdded(:final stroke):
        b['op'] = 'add';
        b['s'] = BoardCodec.strokeToJson(stroke);
      case StrokesRemoved(:final ids):
        b['op'] = 'rm';
        b['ids'] = ids;
      case StrokesReplaced(:final units):
        b['op'] = 'rp';
        b['units'] = [
          for (final u in units)
            {
              'i': u.index,
              'rm': u.removedIds,
              'add': [for (final s in u.added) BoardCodec.strokeToJson(s)],
            },
        ];
      case StrokesTransformed(:final points):
        b['op'] = 'tf';
        b['pts'] = {
          for (final e in points.entries)
            e.key: [
              for (final p in e.value) ...[p.pos.dx, p.pos.dy, p.pressure]
            ],
        };
      case BoardCleared():
        b['op'] = 'clr';
    }
    return b;
  }

  static JournalEntry decode(Map<String, dynamic> j) {
    final board = (j['b'] as num?)?.toInt() ?? 0;
    final rev = (j['rev'] as num?)?.toInt() ?? 0;
    final op = j['op'];
    final event = switch (op) {
      'add' => StrokesAdded(
          rev,
          BoardCodec.strokeFromJson(
              (j['s'] as Map).cast<String, dynamic>())),
      'rm' => StrokesRemoved(
          rev, [for (final x in (j['ids'] as List? ?? const [])) x as String]),
      'rp' => StrokesReplaced(rev, [
          for (final u in (j['units'] as List? ?? const []))
            ReplaceUnit(
              ((u as Map)['i'] as num).toInt(),
              [for (final x in (u['rm'] as List? ?? const [])) x as String],
              [
                for (final s in (u['add'] as List? ?? const []))
                  BoardCodec.strokeFromJson((s as Map).cast<String, dynamic>()),
              ],
            ),
        ]),
      'tf' => StrokesTransformed(rev, {
          for (final e in ((j['pts'] as Map?) ?? const {}).entries)
            e.key as String: _points(e.value as List),
        }),
      'clr' => BoardCleared(rev),
      _ => throw FormatException('未知 journal 操作: $op'),
    };
    return JournalEntry(board, event);
  }

  static List<StrokePoint> _points(List raw) => [
        for (var i = 0; i + 2 < raw.length; i += 3)
          StrokePoint(
            ui.Offset(
              (raw[i] as num).toDouble(),
              (raw[i + 1] as num).toDouble(),
            ),
            (raw[i + 2] as num).toDouble(),
          ),
      ];
}

/// 把 journal 重放到快照记录上（快照 revision 之后的事件才生效）。
ProjectRecord applyJournal(ProjectRecord rec, List<JournalEntry> entries) {
  if (entries.isEmpty) return rec;
  final boards = <BoardData>[];
  for (var i = 0; i < rec.boards.length; i++) {
    final evs = [
      for (final e in entries)
        if (e.board == i) e.event
    ];
    var rev = rec.boards[i].revision;
    final strokes = replayStrokes(rec.boards[i].strokes, evs,
        revision: rev, onRevision: (r) => rev = r);
    boards.add(BoardData(strokes, revision: rev));
  }
  InfiniteData? inf = rec.infinite;
  if (inf != null) {
    final evs = [
      for (final e in entries)
        if (e.board == -1) e.event
    ];
    var rev = inf.revision;
    final strokes = replayStrokes(inf.strokes, evs,
        revision: rev, onRevision: (r) => rev = r);
    inf = InfiniteData(strokes, inf.pan, inf.scale, revision: rev);
  }
  return rec.copyWith(boards: boards, infinite: inf);
}
