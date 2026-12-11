import 'dart:convert';

import 'dart:ui' as ui;

import '../engine/stroke.dart';
import 'project_record.dart';

/// v1 无损编解码：Stroke ⇄ JSON（板组单板 / 无限画布同口径）。
///
/// 与 [BoardDocument.snapshot] 的分工：snapshot 是 **AI 传输快照**，
/// 有截断上限（400 笔 / 256 点）且丢 thinning/streamline/simulatedPressure；
/// 本类是**持久化口径**——全量、逐字段无损（坐标量化 0.001，低于渲染精度）。
///
/// 字段名刻意短（c/w/e/t/s/p/a/pts）：正文是大文件，体积敏感。
/// 兼容策略：fmt 版本号在 project.json 顶层；未知版本抛 [FormatException]，
/// 由上层转「项目损坏/需升级」提示，不静默吞。
class BoardCodec {
  BoardCodec._();

  static const int fmt = 2;

  // ---------------- 笔画 ----------------

  static Map<String, dynamic> strokeToJson(Stroke s) => <String, dynamic>{
        'id': s.id,
        'c': s.style.color.toARGB32(),
        'w': q3(s.style.size),
        'e': s.style.eraser,
        't': q3(s.style.thinning),
        's': q3(s.style.streamline),
        if (s.style.brush != BrushKind.chalk) 'b': s.style.brush.id,
        'p': s.simulatedPressure,
        'a': s.author.name,
        'pts': <double>[
          for (final p in s.points) ...[
            q3(p.pos.dx),
            q3(p.pos.dy),
            q3(p.pressure)
          ],
        ],
      };

  static Stroke strokeFromJson(Map<String, dynamic> j) {
    final raw = (j['pts'] as List).cast<num>();
    if (raw.length % 3 != 0) {
      throw FormatException('pts 长度不是 3 的倍数: ${raw.length}');
    }
    final points = <StrokePoint>[
      for (var i = 0; i < raw.length; i += 3)
        StrokePoint(
          ui.Offset(raw[i].toDouble(), raw[i + 1].toDouble()),
          raw[i + 2].toDouble(),
        ),
    ];
    return Stroke(
      StrokeStyle(
        color: ui.Color((j['c'] as num?)?.toInt() ?? 0xFFF6F1E4),
        size: (j['w'] as num?)?.toDouble() ?? 7.0,
        eraser: j['e'] == true,
        thinning: (j['t'] as num?)?.toDouble() ?? 0.65,
        streamline: (j['s'] as num?)?.toDouble() ?? 0.5,
        // 缺字段 / 未知值 → 经典粉笔（旧数据口径）
        brush: BrushKind.fromId(j['b']),
      ),
      points,
      j['p'] != false, // 防御默认：老数据缺字段按"模拟压力"处理
      author: j['a'] == 'ai' ? StrokeAuthor.ai : StrokeAuthor.human,
      id: j['id'] as String?, // v1 缺失时构造器补新 id
    );
  }

  // ---------------- 文档（一组笔画） ----------------

  static Map<String, dynamic> docToJson(List<Stroke> strokes,
          {int revision = 0}) =>
      <String, dynamic>{
        'rev': revision,
        'strokes': [for (final s in strokes) strokeToJson(s)],
      };

  static List<Stroke> docFromJson(Map<String, dynamic> j) {
    final list = (j['strokes'] as List?) ?? const [];
    return [
      for (final e in list) strokeFromJson(e as Map<String, dynamic>),
    ];
  }

  // ---------------- 完整项目 ----------------

  static Map<String, dynamic> recordToJson(ProjectRecord r) =>
      <String, dynamic>{
        'fmt': fmt,
        'id': r.meta.id,
        'name': r.meta.name,
        'createdAt': r.meta.createdAt.millisecondsSinceEpoch,
        'updatedAt': r.meta.updatedAt.millisecondsSinceEpoch,
        'page': r.page,
        if (r.infiniteMode != null)
          'mode': r.infiniteMode! ? 'infinite' : 'paged',
        'boards': [
          for (final b in r.boards)
            docToJson(b.strokes, revision: b.revision),
        ],
        'infinite': r.infinite == null
            ? null
            : {
                'pan': [q3(r.infinite!.pan.dx), q3(r.infinite!.pan.dy)],
                'scale': q3(r.infinite!.scale),
                ...docToJson(r.infinite!.strokes,
                    revision: r.infinite!.revision),
              },
      };

  static ProjectRecord recordFromJson(Map<String, dynamic> j) {
    final v = (j['fmt'] as num?)?.toInt() ?? 0;
    // v1（无 stroke id / 无 revision）可无损读入；下次保存自动写 v2。
    if (v != 1 && v != fmt) {
      throw FormatException('未知格式版本: $v（当前支持 1..$fmt）');
    }
    final id = j['id'] as String;
    final boards = [
      for (final b in (j['boards'] as List? ?? const []))
        BoardData(docFromJson(b as Map<String, dynamic>),
            revision: (b['rev'] as num?)?.toInt() ?? 0),
    ];
    final inf = j['infinite'] as Map<String, dynamic>?;
    final infinite = inf == null
        ? null
        : InfiniteData(
            docFromJson(inf),
            ui.Offset(
              ((inf['pan'] as List?)?[0] as num?)?.toDouble() ?? 0,
              ((inf['pan'] as List?)?[1] as num?)?.toDouble() ?? 0,
            ),
            (inf['scale'] as num?)?.toDouble() ?? 1.0,
            revision: (inf['rev'] as num?)?.toInt() ?? 0,
          );
    final meta = ProjectMeta(
      id: id,
      name: j['name'] as String? ?? '未命名',
      createdAt: _ms(j['createdAt']),
      updatedAt: _ms(j['updatedAt']),
      boardCount: boards.length,
      strokeCount: boards.fold<int>(0, (n, b) => n + b.strokes.length) +
          (infinite?.strokes.length ?? 0),
    );
    return ProjectRecord(
        meta: meta,
        boards: boards,
        infinite: infinite,
        page: (j['page'] as num?)?.toInt() ?? 0,
        // 缺字段 = 旧记录；由 home 用全局偏好兜底，不把历史项目误判为板组。
        infiniteMode: j.containsKey('mode') ? j['mode'] == 'infinite' : null);
  }

  static DateTime _ms(dynamic v) => v is num
      ? DateTime.fromMillisecondsSinceEpoch(v.toInt())
      : DateTime.fromMillisecondsSinceEpoch(0);

  /// 量化到 0.001（写入口径）。非有限值归零防御。
  static double q3(double v) {
    if (!v.isFinite) return 0;
    final r = (v * 1000).round() / 1000;
    return r == 0 ? 0 : r; // 归一化 -0.0
  }
}

/// record ⇄ JSON 字符串（给 [compute] 用的顶层入口，隔离线程里跑）。
String encodeRecordJson(ProjectRecord r) =>
    jsonEncode(BoardCodec.recordToJson(r));

ProjectRecord decodeRecordJson(String s) =>
    BoardCodec.recordFromJson(jsonDecode(s) as Map<String, dynamic>);
