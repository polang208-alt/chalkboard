import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../ai/ai_config.dart';
import '../../app_version.dart';
import '../../engine/stroke.dart' show BrushKind;
import '../../trace/trace_mode.dart';
import '../../trace/ocr_language.dart';
import 'stroke_preview.dart';
import '../../trace/endpoints.dart';
import '../../ai/http_ai_transport.dart';
import '../brush_settings.dart';
import '../chalk_theme.dart';

/// 设置页（iOS 风格）：Cupertino 大标题导航 + 分组卡片 + Cupertino 表单控件。
/// 配置存本设备（web = localStorage），Key 不经过任何第三方服务器。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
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
  late final TextEditingController _skelUrl;
  late final TextEditingController _ocrUrl;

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
    _skelUrl = TextEditingController(text: skeletonEndpointSaved());
    _ocrUrl = TextEditingController(text: ocrEndpointSaved());
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _apiKey.dispose();
    _model.dispose();
    _skelUrl.dispose();
    _ocrUrl.dispose();
    super.dispose();
  }

  AiConfig _draft() => AiConfig(
        endpoint: _endpoint.text.trim(),
        apiKey: _apiKey.text.trim(),
        model: _model.text.trim(),
        thinking: _thinking,
      );

  void _save() {
    final cfg = _draft();
    AiConfig.save(cfg);
    setState(() {
      _saved = cfg;
      _testResult = null;
    });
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

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: ChalkColors.cabinet,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _header(),
            Expanded(
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                        20, 4, 20, 32 + MediaQuery.paddingOf(context).bottom),
                    sliver: SliverList(
                      delegate: SliverChildListDelegate([
                        _section('图片描摹模式'),
                        _info(
                          '临摹：整图骨架化描摹，保留你的字迹形态（适合涂鸦/图形/签名，'
                          '受照片质量影响）。iOS 端默认应用内推理（离线，随包内置模型）。\n'
                          '誊写重写：自动识别文字行，汉字按标准板书笔顺重写为工整粉笔字'
                          '（标点/数字用自绘笔画；未检出文字行时自动按临摹处理）。\n'
                          '描摹不依赖任何字体；iOS 端除 OCR 外完全离线。',
                        ),
                        const SizedBox(height: 10),
                        _modeSegment(),
                        const SizedBox(height: 16),
                        _section('誊写 OCR 语言'),
                        _info(
                          '默认模型覆盖中文、英文与日文；韩文需切换到随包韩文模型。'
                          '切换只影响照片誊写，手写临摹不受影响。',
                        ),
                        const SizedBox(height: 10),
                        _ocrLanguageSegment(),
                        CupertinoButton(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(44, 36),
                          alignment: Alignment.centerRight,
                          onPressed: _showLicense,
                          child: const Text('开源许可与数据来源',
                              style: TextStyle(
                                  color: Color(0xFF9FD8E8), fontSize: 13)),
                        ),
                        const SizedBox(height: 18),
                        _section('笔触粗细'),
                        _info(
                          '临摹与誊写共用的粉笔笔画粗细。默认 1.0× 匹配原图检测到的'
                          '笔画粗细（临摹用距离变换、誊写复用同一来源）；若字迹细、笔画'
                          '粘连，往「细」调。下方为当前设置的真实笔触预览。',
                        ),
                        StrokePreview(scale: _strokeScale),
                        Row(children: [
                          const Text('细',
                              style: TextStyle(
                                  color: Color(0x61FFFFFF), fontSize: 12)),
                          Expanded(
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
                          const Text('粗',
                              style: TextStyle(
                                  color: Color(0x61FFFFFF), fontSize: 12)),
                          SizedBox(
                            width: 48,
                            child: Text('${_strokeScale.toStringAsFixed(2)}×',
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                    color: Color(0xFFDCE2D2), fontSize: 13)),
                          ),
                        ]),
                        const SizedBox(height: 18),
                        _section('AI 与描摹的笔刷'),
                        _info(
                          'AI 落笔、照片描摹、涂鸦导入的笔画用哪种笔刷渲染。只影响新写的'
                          '笔画；手写粉笔在粉笔盒里长按某支粉笔单独设置。',
                        ),
                        const SizedBox(height: 10),
                        _machineBrushSegment(),
                        const SizedBox(height: 18),
                        _section('描摹服务（可选自定义）'),
                        _info(
                          'iOS 临摹已默认走应用内推理，无需配置。以下服务端点仅在 '
                          'web 端描摹与 OCR 誊写识别时使用；留空用默认部署。'
                          '服务不可达时：临摹降级本地兜底，誊写降级为临摹。',
                        ),
                        _field('骨架服务 URL（临摹描摹）', _skelUrl,
                            hint: kSkeletonEndpointDefault),
                        _field('OCR 服务 URL（誊写识别）', _ocrUrl,
                            hint: kOcrEndpointDefault),
                        CupertinoButton(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(44, 36),
                          alignment: Alignment.centerRight,
                          onPressed: () {
                            saveSkeletonEndpoint(_skelUrl.text);
                            saveOcrEndpoint(_ocrUrl.text);
                            setState(() {});
                          },
                          child: const Text('保存描摹服务设置',
                              style: TextStyle(
                                  color: Color(0xFF9FD8E8), fontSize: 13)),
                        ),
                        const SizedBox(height: 18),
                        _section('AI 配置 · 真实模型'),
                        _info(
                          '配置后右下角 AI 助理走真实模型：粗稿整理 / 粗稿美化 / '
                          '「说一句话」让 AI 接过画笔（写字、画物体、整理）。'
                          '请求会附上整板截图，模型需支持图片输入（多模态），'
                          '只返回语义动作、笔画与几何由本地执行。'
                          '失败或超时只落本地规则，不会换别的服务再试。'
                          'web 端浏览器直连要求端点支持 CORS：OpenRouter ✓ / '
                          'SiliconFlow ✓ / OpenAI 官方端点 ✗；iOS 无此限制。'
                          '端点由你自己填，配置只保存在本设备。',
                        ),
                        _field('端点 · OpenAI 兼容基地址', _endpoint,
                            hint: 'https://openrouter.ai/api/v1'),
                        _field('API Key（本地模型可留空）', _apiKey,
                            hint: 'sk-…',
                            obscure: _obscure,
                            onToggleObscure: () =>
                                setState(() => _obscure = !_obscure)),
                        _field('模型 · 需多模态', _model,
                            hint: 'google/gemini-2.5-flash'),
                        const SizedBox(height: 12),
                        const Text('思考（reasoning）',
                            style: TextStyle(
                                color: Color(0xFFD7DDCE), fontSize: 13)),
                        const SizedBox(height: 4),
                        _info(
                          '推理型模型（nemotron / o 系列 / Qwen3-thinking / GLM 等）'
                          '常把 token 花在推理上，正文为空——此时会提示「只返回了推理」。'
                          '选「关闭」会发 reasoning.enabled=false 与 '
                          'chat_template_kwargs.enable_thinking=false；'
                          '端点忽略这两项时仍然无效，那就换个非推理模型。',
                        ),
                        const SizedBox(height: 8),
                        _thinkingSegment(),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            CupertinoButton.filled(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 24, vertical: 10),
                              minimumSize: const Size(0, 40),
                              borderRadius: BorderRadius.circular(11),
                              onPressed: _save,
                              child: const Text('保存',
                                  style: TextStyle(fontSize: 13.5)),
                            ),
                            const SizedBox(width: 10),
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
                        if (_saved != null) ...[
                          const SizedBox(height: 10),
                          _info(_saved!.isUsable
                              ? '已保存：${_saved!.model} @ '
                                  '${Uri.tryParse(_saved!.endpoint)?.host ?? _saved!.endpoint}'
                              : '已保存（端点/模型未填完整，AI 按钮仍走离线演示）'),
                        ],
                        if (_testResult != null) ...[
                          const SizedBox(height: 8),
                          _info(_testResult!),
                        ],
                        const SizedBox(height: 14),
                        _section('粉笔盒'),
                        _info('7 支预设粉笔（颜色 × 粗细）+ 刷子。自定义预设即将上线。'),
                        const SizedBox(height: 14),
                        _section('关于'),
                        _kv('版本', '粉笔黑板 v$appVersion'),
                        _kv('引擎', 'Flutter 3.50 · perfect-freehand（笔迹几何）'),
                        _kv('源码', 'github.com/polang208-alt/chalkboard'),
                      ]),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Semantics(
                  button: true,
                  label: '返回画布',
                  child: GestureDetector(
                    key: const Key('settings-back'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).maybePop(),
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(CupertinoIcons.chevron_back,
                          size: 19, color: ChalkColors.cream),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 2),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('设置',
                style: TextStyle(
                    color: ChalkColors.cream,
                    fontSize: 28,
                    fontWeight: FontWeight.w400,
                    letterSpacing: -0.4)),
          ),
        ),
        const SizedBox(height: 6),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: Text('描摹、笔触与 AI 偏好 · 本机保存',
              style: TextStyle(color: Color(0xFFA4B09D), fontSize: 12)),
        ),
        const SizedBox(height: 4),
      ],
    );
  }

  // ---- 视觉构件（沿用既有卡片风格，控件全部 Cupertino） ----

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8, top: 4),
        child: Text(title,
            style: const TextStyle(
                color: Color(0xFFA4B09D),
                fontSize: 12,
                fontWeight: FontWeight.w600)),
      );

  Widget _info(String body) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(13),
        decoration: _cardDeco(),
        child: Text(body,
            style: const TextStyle(
                color: Color(0xFFB3C0A9), fontSize: 12, height: 1.5)),
      );

  Widget _kv(String k, String v) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(13),
        decoration: _cardDeco(),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k,
                style: const TextStyle(color: Color(0xFFDCE2D2), fontSize: 13)),
            Flexible(
              child: Text(v,
                  textAlign: TextAlign.end,
                  style:
                      const TextStyle(color: Color(0xFFA4B09D), fontSize: 12)),
            ),
          ],
        ),
      );

  BoxDecoration _cardDeco() => BoxDecoration(
        color: const Color(0xFF2C3E33),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0x24F6F1E4)),
      );

  Widget _field(String label, TextEditingController ctrl,
      {String? hint, bool obscure = false, VoidCallback? onToggleObscure}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(13, 10, 13, 10),
      decoration: _cardDeco(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  color: Color(0xFFA4B09D),
                  fontSize: 11,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: CupertinoTextField(
                controller: ctrl,
                obscureText: obscure,
                style: const TextStyle(color: ChalkColors.cream, fontSize: 14),
                placeholder: hint,
                placeholderStyle: const TextStyle(
                    color: const Color(0x4DF6F1E4), fontSize: 13),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E3025),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: const Color(0x33F6F1E4)),
                ),
                suffix: onToggleObscure == null
                    ? null
                    : GestureDetector(
                        onTap: onToggleObscure,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Icon(
                            obscure
                                ? CupertinoIcons.eye
                                : CupertinoIcons.eye_slash,
                            size: 17,
                            color: const Color(0xFF8FA08A),
                          ),
                        ),
                      ),
              ),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _modeSegment() {
    final transcribe = _traceMode == TraceMode.transcribe;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF18281F),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: _modeButton('手写临摹', !transcribe, () {
              HapticFeedback.selectionClick();
              setState(() => _traceMode = TraceMode.lineArt);
              saveTraceMode(TraceMode.lineArt);
            }),
          ),
          Expanded(
            child: _modeButton('誊写重写', transcribe, () {
              HapticFeedback.selectionClick();
              setState(() => _traceMode = TraceMode.transcribe);
              saveTraceMode(TraceMode.transcribe);
            }),
          ),
        ],
      ),
    );
  }

  Widget _thinkingSegment() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF18281F),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          for (final m in ThinkingMode.values)
            Expanded(
              child: _modeButton(m.label, _thinking == m, () {
                HapticFeedback.selectionClick();
                setState(() => _thinking = m);
              }),
            ),
        ],
      ),
    );
  }

  Widget _ocrLanguageSegment() {
    final korean = _ocrLanguage == OcrLanguage.korean;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF18281F),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: _modeButton('中 / 英 / 日', !korean, () {
              HapticFeedback.selectionClick();
              setState(() => _ocrLanguage = OcrLanguage.general);
              saveOcrLanguage(OcrLanguage.general);
            }),
          ),
          Expanded(
            child: _modeButton('韩文', korean, () {
              HapticFeedback.selectionClick();
              setState(() => _ocrLanguage = OcrLanguage.korean);
              saveOcrLanguage(OcrLanguage.korean);
            }),
          ),
        ],
      ),
    );
  }

  Widget _machineBrushSegment() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF18281F),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          for (final b in BrushKind.values)
            Expanded(
              child: _modeButton(
                b.label,
                _machineBrush == b,
                () {
                  HapticFeedback.selectionClick();
                  setState(() => _machineBrush = b);
                  saveMachineBrush(b);
                },
                key: ValueKey('machine-brush-${b.id}'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _modeButton(String label, bool active, VoidCallback onTap,
      {Key? key}) {
    return Semantics(
      button: true,
      selected: active,
      label: label,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: active ? null : onTap,
        child: Container(
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? const Color(0xFF4C5F4C) : const Color(0x00000000),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(label,
              style: TextStyle(
                  color: active ? ChalkColors.cream : const Color(0xFFA9B99F),
                  fontSize: 15,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400)),
        ),
      ),
    );
  }
}
