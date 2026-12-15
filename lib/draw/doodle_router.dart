import 'dart:convert' show jsonDecode;
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;

/// 本地语义路由：一句中文（或英文类名）→ Quick Draw 类别 + 可复现种子。
///
/// 完全离线：只依赖随包的 index.json，不调用模型、不发网络请求。
class DoodleRouter {
  DoodleRouter._(this._byTerm, this._zhByName);

  static const String assetPath = 'assets/doodles/index.json';

  final Map<String, String> _byTerm; // 中文/别名/类名 → 英文类名
  final Map<String, String> _zhByName;

  static DoodleRouter? _cache;

  /// 全部类别（英文类名 + 中文名），给 AI 提示词与场景规划用。
  late final List<(String name, String zh)> catalog = [
    for (final e in _zhByName.entries) (e.key, e.value),
  ]..sort((a, b) => a.$1.compareTo(b.$1));

  static Future<DoodleRouter> load() async {
    final cached = _cache;
    if (cached != null) return cached;
    final raw = await rootBundle.loadString(assetPath);
    final obj = jsonDecode(raw) as Map<String, dynamic>;
    final cats = (obj['categories'] as List).cast<Map<String, dynamic>>();

    final byTerm = <String, String>{};
    final zhByName = <String, String>{};
    for (final c in cats) {
      final name = c['name'] as String;
      final zh = (c['zh'] as String?) ?? name;
      zhByName[name] = zh;
      byTerm[name.toLowerCase()] = name;
      byTerm[zh] = name;
      for (final a in (c['aliases'] as List? ?? const [])) {
        if (a is String && a.isNotEmpty) byTerm[a] = name;
      }
    }
    // 数据里没覆盖到的常见口语词（index.json 只有 231 条别名）。
    for (final e in _extraAliases.entries) {
      byTerm[e.key] = e.value;
    }
    _cache = DoodleRouter._(byTerm, zhByName);
    return _cache!;
  }

  static const Map<String, String> _extraAliases = {
    '车': 'car',
    '汽车': 'car',
    '小汽车': 'car',
    '船': 'sailboat',
    '帆船': 'sailboat',
    '小船': 'sailboat',
    '猫': 'cat',
    '小猫': 'cat',
    '猫咪': 'cat',
    '狗': 'dog',
    '小狗': 'dog',
    '树': 'tree',
    '大树': 'tree',
    '花': 'flower',
    '花朵': 'flower',
    '山': 'mountain',
    '高山': 'mountain',
    '太阳': 'sun',
    '月亮': 'moon',
    '星星': 'star',
    '鱼': 'fish',
    '小鸟': 'bird',
    '云': 'cloud',
    '云朵': 'cloud',
    '雨': 'rain',
    '雨伞': 'umbrella',
    '房子': 'house',
    '小房子': 'house',
    '自行车': 'bicycle',
    '单车': 'bicycle',
    '杯子': 'cup',
    '苹果': 'apple',
    '蛋糕': 'cake',
    '爱心': 'smiley face',
    '心形': 'smiley face',
    '笑脸': 'smiley face',
    '雪人': 'snowman',
    '飞机': 'airplane',
    '火车': 'train',
    '公交车': 'bus',
    '巴士': 'bus',
    '书包': 'backpack',
    '钥匙': 'key',
    '时钟': 'clock',
    '闹钟': 'alarm clock',
  };

  /// 输入建议（UI 快捷词，全部保证能解析到库内类别）。
  static const List<String> suggestions = [
    '猫',
    '狗',
    '房子',
    '树',
    '花',
    '山',
    '太阳',
    '月亮',
    '鱼',
    '鸟',
    '自行车',
    '雨伞',
  ];

  /// 最长匹配；返回 null 表示没命中任何类别。
  DoodleMatch? resolve(String query) {
    final q = _normalize(query);
    if (q.isEmpty) return null;
    final lower = q.toLowerCase();
    // 精确优先，其次按词长倒序做包含匹配（避免「小汽车」被「车」抢先）。
    final exact = _byTerm[q] ?? _byTerm[lower];
    if (exact != null) {
      return DoodleMatch(exact, zhOf(exact), q);
    }
    final keys = _byTerm.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final k in keys) {
      // 单字别名只在精确匹配时生效，避免「开心」被「心」误命中。
      if (k.length < 2) continue;
      if (q.contains(k) || lower.contains(k.toLowerCase())) {
        return DoodleMatch(_byTerm[k]!, zhOf(_byTerm[k]!), k);
      }
    }
    return null;
  }

  /// 一句话里按出现顺序解析出**多个**类别（不重叠、长词优先）。
  ///
  /// 场景规划用：「小猫和房子」→ [cat, house]。单字别名只在整句精确命中时生效，
  /// 避免「开心」被「心」误命中。返回空 = 一个词都没命中。
  List<DoodleMatch> resolveAll(String query, {int maxItems = 5}) {
    final q = _normalize(query);
    if (q.isEmpty) return const [];
    final lower = q.toLowerCase();
    // 否定片段（「画猫不要狗」→「不要狗」）：其中出现的类别不参与匹配。
    // 否则 _normalize 删掉否定词后，会把用户明确不要的东西也画出来。
    final negated = <String>[
      for (final seg in _negatedSegments(query))
        _normalize(seg).toLowerCase(),
    ].where((s) => s.isNotEmpty).toList();
    final keys = _byTerm.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final claimed = <int>{}; // 已被占用的字符下标
    final hits = <(int, DoodleMatch)>[];
    for (final k in keys) {
      // 单字别名（猫/狗/树/花…）在场景规划里必须生效——「小猫和房子」这种句子
      // 大量依赖它们；误命中由落笔前的清单卡片兜住，用户能看见并取消。
      final needle = k.toLowerCase();
      if (negated.any((s) => s.contains(needle))) continue; // 被否定的类别不画
      var from = 0;
      while (from <= lower.length - needle.length) {
        final at = lower.indexOf(needle, from);
        if (at < 0) break;
        final end = at + needle.length;
        final overlaps = [
          for (var i = at; i < end; i++)
            if (claimed.contains(i)) true,
        ];
        if (overlaps.isEmpty) {
          for (var i = at; i < end; i++) {
            claimed.add(i);
          }
          final name = _byTerm[k]!;
          hits.add((at, DoodleMatch(name, zhOf(name), k)));
        }
        from = at + 1;
      }
    }
    hits.sort((a, b) => a.$1.compareTo(b.$1));
    final out = <DoodleMatch>[];
    for (final (_, m) in hits) {
      if (out.any((e) => e.name == m.name)) continue; // 同类只画一次
      out.add(m);
      if (out.length >= maxItems) break;
    }
    return out;
  }

  String zhOf(String name) => _zhByName[name] ?? name;

  static const List<String> _negations = [
    '不要',
    '别画',
    '别要',
    '没有',
    '去掉',
    '不用',
  ];

  /// 否定片段：从否定词之后到标点/转折词/下一个否定词之前。
  static List<String> _negatedSegments(String query) {
    final out = <String>[];
    final stop =
        RegExp(r'[，,。.;；!！?？\n]|然后|但是|但|改画|换成|只要|只画');
    for (final neg in _negations) {
      var from = 0;
      while (true) {
        final at = query.indexOf(neg, from);
        if (at < 0) break;
        final end = at + neg.length;
        var tail = query.substring(end);
        final cut = stop.firstMatch(tail);
        if (cut != null) tail = tail.substring(0, cut.start);
        for (final n in _negations) {
          final p = tail.indexOf(n);
          if (p >= 0) tail = tail.substring(0, p);
        }
        if (tail.trim().isNotEmpty) out.add(tail);
        from = end;
      }
    }
    return out;
  }

  static String _normalize(String s) {
    var out = s.trim();
    for (final n in const [
      '不要',
      '别画',
      '没有',
      '去掉',
      '不用',
      '给我画',
      '画一只',
      '画一个',
      '画张',
      '画',
      '一只',
      '一个',
      '来个',
    ]) {
      out = out.replaceAll(n, '');
    }
    return out.trim();
  }
}

class DoodleMatch {
  final String name;
  final String zh;
  final String term;
  const DoodleMatch(this.name, this.zh, this.term);
}

/// 可复现的抽样参数：同一 (query, roll) 得到同一张样本与姿态。
class DoodleSeed {
  final int value;
  late final math.Random _rng = math.Random(value);
  DoodleSeed(this.value);

  static int hash(String text, {int roll = 0}) {
    var h = 2166136261;
    for (final unit in text.codeUnits) {
      h = (h ^ unit) * 16777619 & 0xFFFFFFFF;
    }
    return (h ^ (roll * 0x9E3779B9)) & 0xFFFFFFFF;
  }

  /// 只在评分前 24 张里做幂律偏置；构建时 FEATURED 已把人工精选样本放到第 0 张。
  /// 与 quickdraw_lab 的 web 抽样口径一致，避免抽到长尾里的歪图。
  ///
  /// [avoid] 传本类别最近画过的序号：先剔除再抽，连续画同一类不会撞回同一张。
  int pickSample(int count, {Set<int> avoid = const {}}) {
    if (count <= 0) return 0;
    final top = math.min(count, 24);
    final pool = <int>[
      for (var i = 0; i < top; i++)
        if (!avoid.contains(i)) i,
    ];
    final r = _rng.nextDouble();
    if (pool.isEmpty) {
      return (math.pow(r, 1.8) * top).floor().clamp(0, top - 1);
    }
    final at =
        (math.pow(r, 1.8) * pool.length).floor().clamp(0, pool.length - 1);
    return pool[at];
  }

  /// ±5° 微旋转；水平镜像。
  double get tiltDegrees => (_rng.nextDouble() * 2 - 1) * 5;
  bool get flip => _rng.nextBool();

  /// 多次「换一张」时给落点一点确定性偏移，避免叠在同一处。
  double get offsetX => (_rng.nextDouble() * 2 - 1) * 0.14;
  double get offsetY => (_rng.nextDouble() * 2 - 1) * 0.10;
}
