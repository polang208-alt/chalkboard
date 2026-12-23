import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter/widgets.dart' show OverflowBar;

import '../../ai/ai_config.dart';
import '../../ai/jev_router.dart';
import '../../app_version.dart';
import '../../engine/stroke.dart' show BrushKind;
import '../../trace/trace_mode.dart';
import '../../trace/sketch_edges.dart' show SketchStyle;
import '../../trace/ocr_language.dart';
import 'stroke_preview.dart';
import '../../ai/http_ai_transport.dart';
import '../appearance.dart';
import '../app_palette.dart';
import '../brush_settings.dart';
import '../chrome/chrome.dart';
import 'guide_page.dart';

/// 设置页：Cupertino 导航栏 + inset grouped 列表 + 标准表单控件。
/// 配置存本设备（web = localStorage），Key 不经过任何第三方服务器。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  // ---- 统一色板下的列表配色（随外观 / 强调色变）----
  AppPalette get _p => AppPaletteScope.of(context);
  TextStyle get _headerStyle => TextStyle(
      color: _p.tertiaryLabel, fontSize: 12, fontWeight: FontWeight.w600);
  TextStyle get _footerStyle =>
      TextStyle(color: _p.tertiaryLabel, fontSize: 12, height: 1.5);
  TextStyle get _titleStyle => TextStyle(color: _p.label, fontSize: 16);
  TextStyle get _subStyle => TextStyle(color: _p.secondaryLabel, fontSize: 13);
  TextStyle get _inputStyle => TextStyle(color: _p.label, fontSize: 15);
  TextStyle get _placeholderStyle =>
      TextStyle(color: _p.tertiaryLabel, fontSize: 14);

  late final TextEditingController _endpoint;
  late final TextEditingController _apiKey;
  late final TextEditingController _model;
  late final TextEditingController _jevEndpoint;
  late final TextEditingController _jevToken;
  late final TextEditingController _jevModel;
  ThinkingMode _thinking = ThinkingMode.auto;
  int _maxOutput = 0; // 0 = 自动
  AppearanceMode _appearance = appearanceMode.value;
  AccentChoice _accent = accentChoice.value;
  AiConfig? _saved;
  TraceModePref _traceModePref = TraceModePref.auto;
  SketchStyle _sketchStyle = SketchStyle.line;
  OcrLanguage _ocrLanguage = OcrLanguage.general;
  double _strokeScale = 1.0;
  BrushKind _machineBrush = BrushKind.chalk;
  bool _obscure = true;
  bool _jevObscure = true;
  bool _testing = false;
  String? _testResult;
  bool _jevTesting = false;
  String? _jevTestResult;
  Timer? _saveTimer;

  @override
  void initState() {
    super.initState();
    _saved = AiConfig.load();
    _traceModePref = loadTraceModePref();
    _sketchStyle = loadSketchStyle();
    _ocrLanguage = loadOcrLanguage();
    _strokeScale = loadStrokeScale();
    _machineBrush = loadMachineBrush();
    _endpoint = TextEditingController(text: _saved?.endpoint ?? '');
    _apiKey = TextEditingController(text: _saved?.apiKey ?? '');
    _model = TextEditingController(text: _saved?.model ?? '');
    _thinking = _saved?.thinking ?? ThinkingMode.auto;
    _maxOutput = _saved?.maxOutputTokens ?? 0;
    final jev = JevConfig.load();
    _jevEndpoint = TextEditingController(text: jev?.endpoint ?? '');
    _jevToken = TextEditingController(text: jev?.token ?? '');
    _jevModel = TextEditingController(text: jev?.model ?? '');
  }

  @override
  void dispose() {
    _persist(); // 返回时补写还没到防抖时间的改动
    _endpoint.dispose();
    _apiKey.dispose();
    _model.dispose();
    _jevEndpoint.dispose();
    _jevToken.dispose();
    _jevModel.dispose();
    super.dispose();
  }

  AiConfig _draft() => AiConfig(
        endpoint: _endpoint.text.trim(),
        apiKey: _apiKey.text.trim(),
        model: _model.text.trim(),
        thinking: _thinking,
        maxOutputTokens: _maxOutput == 0 ? null : _maxOutput,
      );

  /// 路由端点草稿：端点 / 模型留空时用默认值；Token 留空 = 不启用。
  JevConfig _jevDraft() {
    String or(String text, String fallback) {
      final t = text.trim();
      return t.isEmpty ? fallback : t;
    }

    return JevConfig(
      endpoint: or(_jevEndpoint.text, JevConfig.defaultEndpoint),
      token: _jevToken.text.trim(),
      model: or(_jevModel.text, JevConfig.defaultModel),
    );
  }

  /// 改动后稍等一下自动保存（连续输入只写一次）；离开页面时由 [_persist] 补写。
  void _scheduleSave() {
    _saveTimer?.cancel();
    if (_testResult != null) setState(() => _testResult = null);
    _saveTimer = Timer(const Duration(milliseconds: 500), _flushSave);
  }

  /// 路由端点那一节改了：旧测试结果作废，照常防抖保存。
  void _scheduleJevSave() {
    if (_jevTestResult != null) setState(() => _jevTestResult = null);
    _scheduleSave();
  }

  /// 路由端点「测试连接」：真发一次请求，把结果（成功 / HTTP 错误 / 超时 / 网络错误）写在页脚。
  Future<void> _testJev() async {
    if (!mounted) return;
    final cfg = _jevDraft();
    if (!cfg.isUsable) {
      setState(() => _jevTestResult = '❌ 请先填写 Token（端点 / 模型留空则用默认值）');
      return;
    }
    setState(() {
      _jevTesting = true;
      _jevTestResult = '测试中…';
    });
    final sw = Stopwatch()..start();
    try {
      final reply = await JevRouter(cfg).probe('画一只猫');
      if (!mounted) return;
      final ms = sw.elapsedMilliseconds;
      setState(() => _jevTestResult = reply.ok
          ? '✅ 连接成功（$ms ms）：${summarizeJevRoute(reply.route!)}'
          : '❌ ${describeJevFailure(reply, token: cfg.token)}');
    } finally {
      if (mounted) setState(() => _jevTesting = false);
    }
  }

  /// 落盘当前草稿（不改 UI）。
  void _persist() {
    _saveTimer?.cancel();
    _saveTimer = null;
    AiConfig.save(_draft());
    JevConfig.save(_jevDraft());
  }

  void _flushSave() {
    final cfg = _draft();
    _saveTimer?.cancel();
    _saveTimer = null;
    AiConfig.save(cfg);
    JevConfig.save(_jevDraft());
    if (mounted) setState(() => _saved = cfg);
  }

  Future<void> _test() async {
    if (!mounted) return;
    final cfg = _draft();
    if (!cfg.isUsable) {
      setState(() => _testResult = '❌ 请先填写端点和模型');
      return;
    }
    setState(() {
      _testing = true;
      _testResult = '测试中…';
    });
    try {
      final reply = (await HttpAiTransport(cfg).ping()).trim();
      if (!mounted) return;
      setState(() {
        _testResult = reply.isEmpty
            ? '✅ 连接成功（模型返回了空内容）'
            : '✅ 连接成功：${reply.length > 60 ? reply.substring(0, 60) : reply}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _testResult = '❌ ${_describeAiFailure(e, cfg.apiKey)}');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  /// 测试连接失败时给用户看的一句话：压成一行、截断、抹掉密钥。
  /// 端点返回的正文可能很长（也可能是网关页面的 HTML），直接贴进页脚没法读。
  String _describeAiFailure(Object e, String apiKey) {
    if (e is TimeoutException) return '超时';
    var text = e is AiHttpException ? 'HTTP ${e.status}：${e.body}' : '$e';
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (apiKey.isNotEmpty) text = text.replaceAll(apiKey, '***');
    return text.length > 120 ? '${text.substring(0, 120)}…' : text;
  }

  /// 密钥输入框：右侧一个小眼睛切换显示 / 隐藏，不单独占一行。
  Widget _secretField({
    required String label,
    required TextEditingController controller,
    required String placeholder,
    required bool obscured,
    required ValueChanged<String> onChanged,
    required VoidCallback onToggle,
    required Key eyeKey,
  }) {
    return CupertinoFormRow(
      prefix: Text(label, style: _titleStyle),
      // 眼睛按钮占 44pt 高：行的上下内边距收窄到 7，总高度与其它输入行一致。
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      child: CupertinoTextField.borderless(
        controller: controller,
        onChanged: onChanged,
        placeholder: placeholder,
        obscureText: obscured,
        style: _inputStyle,
        placeholderStyle: _placeholderStyle,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        suffix: Semantics(
          button: true,
          label: obscured ? '显示$label' : '隐藏$label',
          child: GestureDetector(
            key: eyeKey,
            behavior: HitTestBehavior.opaque,
            onTap: onToggle,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: Icon(
                  obscured ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
                  size: 20,
                  color: _p.secondaryLabel,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showLicense() {
    showChromeAlert(
      context,
      title: '开源许可与数据来源',
      message: '誊写笔画中线数据取自 Make Me a Hanzi，字形源自 Arphic 字体，'
          '按 Arphic Public License 1999 分发。',
      actions: const [ChromeAlertAction(title: '好')],
    );
  }

  void _openGuide() {
    Navigator.of(context).push(
      CupertinoPageRoute<void>(builder: (_) => const GuidePage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = <String>[
      // 端点与模型就显示在上方输入框里，页脚不再复述一遍。
      if (_saved != null && !_saved!.isUsable) '端点或模型没填完整，AI 还不能用。',
      if (_testResult != null) _testResult!,
    ].join('\n');

    return ChromePage(
      title: '设置',
      backLabel: '画布',
      backKey: const Key('settings-back'),
      onBack: () => Navigator.of(context).maybePop(),
      actions: [
        ChromeBarAction(
          key: const Key('settings-guide'),
          icon: CupertinoIcons.question_circle,
          label: '使用说明',
          onPressed: _openGuide,
        ),
      ],
      child: ListView(
        // padding 留空：自动消费导航栏与底部安全区，内容从半透明导航栏下方穿过。
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
            child: Text('描摹、笔触与 AI 偏好 · 本机保存',
                style: TextStyle(color: _p.tertiaryLabel, fontSize: 12)),
          ),
          _section('外观', [
            _tile(
              title: '主题',
              trailing: ChromeSegmented<AppearanceMode>(
                value: _appearance,
                items: const {
                  AppearanceMode.system: '跟随系统',
                  AppearanceMode.light: '浅色',
                  AppearanceMode.dark: '深色',
                },
                onChanged: (m) {
                  HapticFeedback.selectionClick();
                  setState(() => _appearance = m);
                  saveAppearance(m);
                },
              ),
            ),
            _tile(title: '强调色', trailing: _accentPicker()),
          ]),
          _section(
            '图片描摹模式',
            [
              // 「描摹方式」四个选项：窄屏 / veneer 下分段控件换行到标题下面。
              _segmentedRow(
                '描摹方式',
                ChromeSegmented<TraceModePref>(
                  value: _traceModePref,
                  items: const {
                    TraceModePref.auto: '自动',
                    TraceModePref.lineArt: '临摹',
                    TraceModePref.transcribe: '誊写',
                    TraceModePref.sketch: '线稿',
                  },
                  itemKeys: const {
                    TraceModePref.auto: Key('trace-pref-auto'),
                    TraceModePref.lineArt: Key('trace-pref-lineArt'),
                    TraceModePref.transcribe: Key('trace-pref-transcribe'),
                    TraceModePref.sketch: Key('trace-pref-sketch'),
                  },
                  onChanged: (p) {
                    HapticFeedback.selectionClick();
                    setState(() => _traceModePref = p);
                    saveTraceModePref(p);
                  },
                ),
              ),
              _tile(
                title: '线稿风格',
                trailing: ChromeSegmented<SketchStyle>(
                  value: _sketchStyle,
                  items: const {
                    SketchStyle.line: '线条',
                    SketchStyle.tone: '素描',
                  },
                  onChanged: (s) {
                    HapticFeedback.selectionClick();
                    setState(() => _sketchStyle = s);
                    saveSketchStyle(s);
                  },
                ),
              ),
            ],
            footer: Text(
              '自动：进面板时按图片内容在临摹 / 誊写 / 线稿里选一档（照片画作走线稿，'
              '手写线稿认出文字走誊写，否则临摹），面板里可随时改。'
              '临摹：照着原图的线条描。誊写：认出文字后用工整字体重写。'
              '线稿：把照片或画作转成线条再画到黑板上；'
              '「线条」只画轮廓，「素描」用更粗的手绘线条并加网点明暗。',
              style: _footerStyle,
            ),
          ),
          _section('誊写 OCR 语言', [
            _tile(
              title: '识别语言',
              trailing: ChromeSegmented<OcrLanguage>(
                value: _ocrLanguage,
                items: const {
                  OcrLanguage.general: '中 / 英 / 日',
                  OcrLanguage.korean: '韩文',
                },
                onChanged: (l) {
                  HapticFeedback.selectionClick();
                  setState(() => _ocrLanguage = l);
                  saveOcrLanguage(l);
                },
              ),
            ),
          ]),
          _section('笔触粗细', [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: StrokePreview(scale: _strokeScale, brush: _machineBrush),
            ),
            _tile(
              title: '粗细',
              additionalInfo:
                  Text('${_strokeScale.toStringAsFixed(2)}×', style: _subStyle),
              trailing: SizedBox(
                width: 180,
                child: ChromeSlider(
                  value: _strokeScale,
                  min: 0.5,
                  max: 1.6,
                  divisions: 22,
                  onChanged: (v) {
                    setState(() => _strokeScale = v);
                    saveStrokeScale(v);
                  },
                ),
              ),
            ),
          ]),
          _section('AI 与描摹的笔刷', [
            _tile(
              title: '笔刷',
              trailing: ChromeSegmented<BrushKind>(
                value: _machineBrush,
                items: {for (final b in BrushKind.values) b: b.label},
                itemKeys: {
                  for (final b in BrushKind.values)
                    b: ValueKey('machine-brush-${b.id}'),
                },
                onChanged: (b) {
                  HapticFeedback.selectionClick();
                  setState(() => _machineBrush = b);
                  saveMachineBrush(b);
                },
              ),
            ),
          ]),
          _section(
            'AI 配置 · 真实模型',
            [
              CupertinoTextFormFieldRow(
                prefix: Text('端点', style: _titleStyle),
                controller: _endpoint,
                onChanged: (_) => _scheduleSave(),
                placeholder: 'https://openrouter.ai/api/v1',
                style: _inputStyle,
                placeholderStyle: _placeholderStyle,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              _secretField(
                label: 'API Key',
                controller: _apiKey,
                placeholder: 'sk-…（本地模型可留空）',
                obscured: _obscure,
                onChanged: (_) => _scheduleSave(),
                onToggle: () => setState(() => _obscure = !_obscure),
                eyeKey: const Key('ai-key-eye'),
              ),
              CupertinoTextFormFieldRow(
                prefix: Text('模型', style: _titleStyle),
                controller: _model,
                onChanged: (_) => _scheduleSave(),
                placeholder: 'google/gemini-2.5-flash',
                style: _inputStyle,
                placeholderStyle: _placeholderStyle,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              _segmentedRow(
                '思考',
                ChromeSegmented<ThinkingMode>(
                  value: _thinking,
                  items: {
                    for (final m in ThinkingMode.values) m: m.label,
                  },
                  onChanged: (m) {
                    HapticFeedback.selectionClick();
                    setState(() => _thinking = m);
                    _scheduleSave();
                  },
                ),
              ),
              _segmentedRow(
                '输出上限',
                ChromeSegmented<int>(
                  value: _maxOutput,
                  items: const {
                    0: '自动',
                    8192: '8K',
                    16384: '16K',
                    32768: '32K',
                  },
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    setState(() => _maxOutput = v);
                    _scheduleSave();
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  children: [
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 10),
                      minimumSize: const Size(0, 44),
                      borderRadius: BorderRadius.circular(11),
                      onPressed: _testing ? null : _test,
                      child: Text(_testing ? '测试中…' : '测试连接',
                          style: const TextStyle(fontSize: 13.5)),
                    ),
                  ],
                ),
              ),
            ],
            footer: status.isEmpty ? null : Text(status, style: _footerStyle),
          ),
          _section(
            '意图路由 · JEV（可选）',
            [
              CupertinoTextFormFieldRow(
                prefix: Text('端点', style: _titleStyle),
                controller: _jevEndpoint,
                onChanged: (_) => _scheduleJevSave(),
                placeholder: JevConfig.defaultEndpoint,
                style: _inputStyle,
                placeholderStyle: _placeholderStyle,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              _secretField(
                label: 'Token',
                controller: _jevToken,
                placeholder: '留空 = 不启用',
                obscured: _jevObscure,
                onChanged: (_) => _scheduleJevSave(),
                onToggle: () => setState(() => _jevObscure = !_jevObscure),
                eyeKey: const Key('jev-token-eye'),
              ),
              CupertinoTextFormFieldRow(
                prefix: Text('模型', style: _titleStyle),
                controller: _jevModel,
                onChanged: (_) => _scheduleJevSave(),
                placeholder: JevConfig.defaultModel,
                style: _inputStyle,
                placeholderStyle: _placeholderStyle,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  children: [
                    CupertinoButton.tinted(
                      key: const Key('jev-test'),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 10),
                      minimumSize: const Size(0, 44),
                      borderRadius: BorderRadius.circular(11),
                      onPressed: _jevTesting ? null : _testJev,
                      child: Text(_jevTesting ? '测试中…' : '测试连接',
                          style: const TextStyle(fontSize: 13.5)),
                    ),
                  ],
                ),
              ),
            ],
            footer: Text(
              [
                _jevDraft().isUsable
                    ? '已启用：输入时预判任务类型与发送范围，提交时决定 agent 角色；'
                        '失败或拿不准自动回本地规则。'
                    : '未启用：意图识别与角色路由全部走本地规则，不发任何请求。',
                if (_jevTestResult != null) _jevTestResult!,
              ].join('\n'),
              style: _footerStyle,
            ),
          ),
          _section('关于', [
            _tile(title: '版本', subtitle: '粉笔黑板 v$appVersion'),
            _tile(
              title: '开源许可与数据来源',
              trailing: const CupertinoListTileChevron(),
              onTap: _showLicense,
            ),
            _tile(
                title: '引擎', subtitle: 'Flutter 3.50 · perfect-freehand（笔迹几何）'),
            _tile(title: '源码', subtitle: 'github.com/polang208-alt/chalkboard'),
          ]),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  /// 能并排时两端对齐；空间不足时让分段控件独占一行。
  Widget _segmentedRow(String title, Widget control) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: OverflowBar(
        spacing: 12,
        overflowSpacing: 8,
        alignment: MainAxisAlignment.spaceBetween,
        children: [Text(title, style: _titleStyle), control],
      ),
    );
  }

  /// inset grouped 分组：卡片色与分隔线来自统一色板。
  Widget _section(String title, List<Widget> children, {Widget? footer}) {
    return CupertinoListSection.insetGrouped(
      backgroundColor: _p.page,
      decoration: BoxDecoration(
        color: _p.card,
        borderRadius: BorderRadius.circular(12),
      ),
      separatorColor: _p.separator,
      hasLeading: false,
      header: Text(title, style: _headerStyle),
      footer: footer,
      children: children,
    );
  }

  Widget _tile({
    required String title,
    String? subtitle,
    Widget? additionalInfo,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    return CupertinoListTile(
      title: Text(title, style: _titleStyle),
      subtitle: subtitle == null ? null : Text(subtitle, style: _subStyle),
      additionalInfo: additionalInfo,
      trailing: trailing,
      onTap: onTap,
      backgroundColor: _p.card,
      backgroundColorActivated: _p.cardPressed,
    );
  }

  /// 强调色候选：点一下整棵树的按钮 / 开关 / 选中态跟着换。
  Widget _accentPicker() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final a in AccentChoice.values)
          Semantics(
            button: true,
            selected: a == _accent,
            label: a.label,
            child: GestureDetector(
              key: ValueKey('accent-${a.name}'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _accent = a);
                saveAccent(a);
              },
              // 命中区 44pt（圆点仍是 28pt）：手指不必精确点中小圆点。
              child: SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: AppPalette.of(_p.brightness, a).accent,
                      shape: BoxShape.circle,
                      border: a == _accent
                          ? Border.all(color: _p.label, width: 2)
                          : null,
                    ),
                    child: a == _accent
                        ? Icon(CupertinoIcons.check_mark,
                            size: 14,
                            color: AppPalette.of(_p.brightness, a).onAccent)
                        : null,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
