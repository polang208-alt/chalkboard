import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../ai/ai_config.dart';
import '../../app_version.dart';
import '../../engine/stroke.dart' show BrushKind;
import '../../trace/trace_mode.dart';
import '../../trace/ocr_language.dart';
import 'stroke_preview.dart';
import '../../ai/http_ai_transport.dart';
import '../brush_settings.dart';
import '../chalk_theme.dart';
import 'guide_page.dart';

/// 设置页：Cupertino 导航栏 + inset grouped 列表 + 标准表单控件。
/// 配置存本设备（web = localStorage），Key 不经过任何第三方服务器。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  // ---- 黑板主题下的列表配色（沿用原有卡片观感，不用系统灰）----
  static const _card = Color(0xFF2C3E33);
  static const _cardPressed = Color(0xFF3A4F41);
  static const _separator = Color(0x1FF6F1E4);
  static const _track = Color(0xFF18281F);
  static const _headerStyle = TextStyle(
      color: Color(0xFFA4B09D), fontSize: 12, fontWeight: FontWeight.w600);
  static const _footerStyle =
      TextStyle(color: Color(0xFFA4B09D), fontSize: 12, height: 1.5);
  static const _titleStyle = TextStyle(color: ChalkColors.cream, fontSize: 16);
  static const _subStyle =
      TextStyle(color: ChalkColors.secondary, fontSize: 13);
  static const _inputStyle = TextStyle(color: ChalkColors.cream, fontSize: 15);
  static const _placeholderStyle =
      TextStyle(color: Color(0x61F6F1E4), fontSize: 14);

  late final TextEditingController _endpoint;
  late final TextEditingController _apiKey;
  late final TextEditingController _model;
  ThinkingMode _thinking = ThinkingMode.auto;
  AiConfig? _saved;
  TraceMode _traceMode = TraceMode.lineArt;
  OcrLanguage _ocrLanguage = OcrLanguage.general;
  double _strokeScale = 1.0;
  BrushKind _machineBrush = BrushKind.chalk;
  bool _obscure = true;
  bool _testing = false;
  String? _testResult;
  Timer? _saveTimer;

  @override
  void initState() {
    super.initState();
    _saved = AiConfig.load();
    _traceMode = loadTraceMode();
    _ocrLanguage = loadOcrLanguage();
    _strokeScale = loadStrokeScale();
    _machineBrush = loadMachineBrush();
    _endpoint = TextEditingController(text: _saved?.endpoint ?? '');
    _apiKey = TextEditingController(text: _saved?.apiKey ?? '');
    _model = TextEditingController(text: _saved?.model ?? '');
    _thinking = _saved?.thinking ?? ThinkingMode.auto;
  }

  @override
  void dispose() {
    _persist(); // 返回时补写还没到防抖时间的改动
    _endpoint.dispose();
    _apiKey.dispose();
    _model.dispose();
    super.dispose();
  }

  AiConfig _draft() => AiConfig(
        endpoint: _endpoint.text.trim(),
        apiKey: _apiKey.text.trim(),
        model: _model.text.trim(),
        thinking: _thinking,
      );

  /// 改动后稍等一下自动保存（连续输入只写一次）；离开页面时由 [_persist] 补写。
  void _scheduleSave() {
    _saveTimer?.cancel();
    if (_testResult != null) setState(() => _testResult = null);
    _saveTimer = Timer(const Duration(milliseconds: 500), _flushSave);
  }

  /// 落盘当前草稿（不改 UI）。
  void _persist() {
    _saveTimer?.cancel();
    _saveTimer = null;
    AiConfig.save(_draft());
  }

  void _flushSave() {
    final cfg = _draft();
    _saveTimer?.cancel();
    _saveTimer = null;
    AiConfig.save(cfg);
    if (mounted) setState(() => _saved = cfg);
  }

  Future<void> _test() async {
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
      setState(() {
        _testResult = reply.isEmpty
            ? '✅ 连接成功（模型返回了空内容）'
            : '✅ 连接成功：${reply.length > 60 ? reply.substring(0, 60) : reply}';
      });
    } catch (e) {
      setState(() => _testResult = '❌ $e');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  void _showLicense() {
    showCupertinoDialog(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('开源许可与数据来源'),
        content: const Text(
          '誊写笔画中线数据取自 Make Me a Hanzi，字形源自 Arphic 字体，'
          '按 Arphic Public License 1999 分发。',
          textAlign: TextAlign.start,
        ),
        actions: [
          CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.pop(ctx),
              child: const Text('好')),
        ],
      ),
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
      if (_saved != null)
        _saved!.isUsable
            ? '已保存：${_saved!.model} @ '
                '${Uri.tryParse(_saved!.endpoint)?.host ?? _saved!.endpoint}'
            : '已保存（端点/模型未填完整，AI 按钮仍走离线演示）',
      if (_testResult != null) _testResult!,
    ].join('\n');

    return CupertinoPageScaffold(
      backgroundColor: ChalkColors.cabinet,
      navigationBar: CupertinoNavigationBar(
        middle: const Text('设置'),
        leading: CupertinoNavigationBarBackButton(
          key: const Key('settings-back'),
          previousPageTitle: '画布',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        trailing: CupertinoButton(
          key: const Key('settings-guide'),
          padding: EdgeInsets.zero,
          minimumSize: const Size(44, 44),
          onPressed: _openGuide,
          child: const Icon(CupertinoIcons.question_circle,
              size: 22, color: ChalkColors.cream),
        ),
      ),
      child: ListView(
        // padding 留空：自动消费导航栏与底部安全区，内容从半透明导航栏下方穿过。
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 12, 24, 0),
            child: Text('描摹、笔触与 AI 偏好 · 本机保存',
                style: TextStyle(color: Color(0xFFA4B09D), fontSize: 12)),
          ),
          _section('图片描摹模式', [
            _tile(
              title: '描摹方式',
              subtitle: _traceMode == TraceMode.transcribe ? '誊写重写' : '手写临摹',
              trailing: CupertinoSlidingSegmentedControl<TraceMode>(
                groupValue: _traceMode,
                thumbColor: _cardPressed,
                backgroundColor: _track,
                onValueChanged: (m) {
                  if (m == null) return;
                  HapticFeedback.selectionClick();
                  setState(() => _traceMode = m);
                  saveTraceMode(m);
                },
                children: const {
                  TraceMode.lineArt: Text('临摹'),
                  TraceMode.transcribe: Text('誊写'),
                },
              ),
            ),
            _tile(
              title: '开源许可与数据来源',
              trailing: const CupertinoListTileChevron(),
              onTap: _showLicense,
            ),
          ]),
          _section('誊写 OCR 语言', [
            _tile(
              title: '识别语言',
              subtitle: _ocrLanguage == OcrLanguage.korean ? '韩文' : '中 / 英 / 日',
              trailing: CupertinoSlidingSegmentedControl<OcrLanguage>(
                groupValue: _ocrLanguage,
                thumbColor: _cardPressed,
                backgroundColor: _track,
                onValueChanged: (l) {
                  if (l == null) return;
                  HapticFeedback.selectionClick();
                  setState(() => _ocrLanguage = l);
                  saveOcrLanguage(l);
                },
                children: const {
                  OcrLanguage.general: Text('中 / 英 / 日'),
                  OcrLanguage.korean: Text('韩文'),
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
                child: CupertinoSlider(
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
              subtitle: _machineBrush.label,
              trailing: CupertinoSlidingSegmentedControl<BrushKind>(
                groupValue: _machineBrush,
                thumbColor: _cardPressed,
                backgroundColor: _track,
                onValueChanged: (b) {
                  if (b == null) return;
                  HapticFeedback.selectionClick();
                  setState(() => _machineBrush = b);
                  saveMachineBrush(b);
                },
                children: {
                  for (final b in BrushKind.values)
                    b: Text(b.label, key: ValueKey('machine-brush-${b.id}')),
                },
              ),
            ),
          ]),
          _section(
            'AI 配置 · 真实模型',
            [
              CupertinoTextFormFieldRow(
                prefix: const Text('端点', style: _titleStyle),
                controller: _endpoint,
                onChanged: (_) => _scheduleSave(),
                placeholder: 'https://openrouter.ai/api/v1',
                style: _inputStyle,
                placeholderStyle: _placeholderStyle,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              CupertinoTextFormFieldRow(
                prefix: const Text('API Key', style: _titleStyle),
                controller: _apiKey,
                onChanged: (_) => _scheduleSave(),
                placeholder: 'sk-…（本地模型可留空）',
                obscureText: _obscure,
                style: _inputStyle,
                placeholderStyle: _placeholderStyle,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              _tile(
                title: '显示密钥',
                trailing: CupertinoSwitch(
                  value: !_obscure,
                  onChanged: (v) => setState(() => _obscure = !v),
                ),
              ),
              CupertinoTextFormFieldRow(
                prefix: const Text('模型', style: _titleStyle),
                controller: _model,
                onChanged: (_) => _scheduleSave(),
                placeholder: 'google/gemini-2.5-flash',
                style: _inputStyle,
                placeholderStyle: _placeholderStyle,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  children: [
                    const Text('思考', style: _titleStyle),
                    const Spacer(),
                    CupertinoSlidingSegmentedControl<ThinkingMode>(
                      groupValue: _thinking,
                      thumbColor: _cardPressed,
                      backgroundColor: _track,
                      onValueChanged: (m) {
                        if (m == null) return;
                        HapticFeedback.selectionClick();
                        setState(() => _thinking = m);
                        _scheduleSave();
                      },
                      children: {
                        for (final m in ThinkingMode.values) m: Text(m.label),
                      },
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  children: [
                    CupertinoButton.tinted(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 10),
                      minimumSize: const Size(0, 40),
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
          _section('关于', [
            _tile(title: '版本', subtitle: '粉笔黑板 v$appVersion'),
            _tile(
                title: '引擎', subtitle: 'Flutter 3.50 · perfect-freehand（笔迹几何）'),
            _tile(title: '源码', subtitle: 'github.com/polang208-alt/chalkboard'),
          ]),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  /// inset grouped 分组：卡片色与分隔线沿用黑板主题。
  Widget _section(String title, List<Widget> children, {Widget? footer}) {
    return CupertinoListSection.insetGrouped(
      backgroundColor: ChalkColors.cabinet,
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(12),
      ),
      separatorColor: _separator,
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
      backgroundColor: _card,
      backgroundColorActivated: _cardPressed,
    );
  }
}
