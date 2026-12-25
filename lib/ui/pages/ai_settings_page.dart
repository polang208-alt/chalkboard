import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../ai/ai_config.dart';
import '../../ai/http_ai_transport.dart';
import '../../ai/jev_router.dart';
import '../app_palette.dart';
import '../chrome/chrome.dart';
import '../pressable.dart';
import '../readable_width.dart';

/// 高级 · AI 配置：端点、模型、密钥、输出上限与可选的 JEV 意图路由。
///
/// 从主设置页的一行入口进入；配置只保存在本机。
class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  AppPalette get _p => AppPaletteScope.of(context);
  TextStyle get _headerStyle => TextStyle(
      color: _p.tertiaryLabel, fontSize: 13, fontWeight: FontWeight.w600);
  TextStyle get _footerStyle =>
      TextStyle(color: _p.tertiaryLabel, fontSize: 13, height: 1.5);
  TextStyle get _titleStyle => TextStyle(color: _p.label, fontSize: 16);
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
  AiConfig? _saved;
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
          child: Pressable(
            key: eyeKey,
            behavior: HitTestBehavior.opaque,
            haptic: false,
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

  @override
  Widget build(BuildContext context) {
    final status = <String>[
      // 端点与模型就显示在上方输入框里，页脚不再复述一遍。
      if (_saved != null && !_saved!.isUsable) '端点或模型没填完整，AI 还不能用。',
      if (_testResult != null) _testResult!,
    ].join('\n');

    return ChromePage(
      title: '高级 · AI 配置',
      backLabel: '设置',
      backKey: const Key('ai-settings-back'),
      onBack: () => Navigator.of(context).maybePop(),
      child: ListView(
        // padding 留空：自动消费导航栏与底部安全区，内容从半透明导航栏下方穿过。
        children: [
          ReadableWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                  child: Text('配置只保存在本机；仅在使用 AI 时发送到你填写的端点。',
                      style: TextStyle(color: _p.tertiaryLabel, fontSize: 13)),
                ),
                _section(
                  'AI 模型',
                  [
                    CupertinoTextFormFieldRow(
                      prefix: Text('端点', style: _titleStyle),
                      controller: _endpoint,
                      onChanged: (_) => _scheduleSave(),
                      placeholder: 'https://openrouter.ai/api/v1',
                      style: _inputStyle,
                      placeholderStyle: _placeholderStyle,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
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
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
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
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                    ),
                    _secretField(
                      label: 'Token',
                      controller: _jevToken,
                      placeholder: '留空 = 不启用',
                      obscured: _jevObscure,
                      onChanged: (_) => _scheduleJevSave(),
                      onToggle: () =>
                          setState(() => _jevObscure = !_jevObscure),
                      eyeKey: const Key('jev-token-eye'),
                    ),
                    CupertinoTextFormFieldRow(
                      prefix: Text('模型', style: _titleStyle),
                      controller: _jevModel,
                      onChanged: (_) => _scheduleJevSave(),
                      placeholder: JevConfig.defaultModel,
                      style: _inputStyle,
                      placeholderStyle: _placeholderStyle,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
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
                const SizedBox(height: 32),
              ],
            ),
          ),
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
}
