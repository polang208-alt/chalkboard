import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../../ai/ai_config.dart';
import '../../app_version.dart';
import '../../trace/trace_mode.dart';
import 'stroke_preview.dart';
import '../../trace/endpoints.dart';
import '../../ai/http_ai_transport.dart';

/// 设置页：真实 AI 配置（OpenAI 兼容端点）+ 关于。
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
  AiConfig? _saved;
  TraceMode _traceMode = TraceMode.lineArt;
  double _strokeScale = 1.0;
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
    _strokeScale = loadStrokeScale();
    _endpoint = TextEditingController(text: _saved?.endpoint ?? '');
    _apiKey = TextEditingController(text: _saved?.apiKey ?? '');
    _model = TextEditingController(text: _saved?.model ?? '');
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1B2620),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 16, 0),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(CupertinoIcons.chevron_left,
                        color: Colors.white70, size: 24),
                  ),
                  const Text('设置',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                children: [
                  _section('图片描摹模式'),
                  _info(
                    '临摹：整图骨架化描摹，保留你的字迹形态（适合涂鸦/图形/签名，'
                    '受照片质量影响）。iOS 端默认应用内推理（离线，随包内置模型）。\n'
                    '誊写重写：自动识别文字行，汉字按标准板书笔顺重写为工整粉笔字'
                    '（标点/数字用自绘笔画；未检出文字行时自动按临摹处理）。\n'
                    '描摹不依赖任何字体；iOS 端除 OCR 外完全离线。',
                  ),
                  const SizedBox(height: 10),
                  Row(children: [
                    _modeBtn(TraceMode.lineArt, '手写临摹'),
                    const SizedBox(width: 10),
                    _modeBtn(TraceMode.transcribe, '誊写重写'),
                  ]),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => showLicensePage(
                        context: context,
                        applicationName: '粉笔黑板',
                        applicationLegalese:
                            '誊写笔画中线数据取自 Make Me a Hanzi，字形源自 Arphic 字体，'
                            '按 Arphic Public License 1999 分发。',
                      ),
                      child: const Text('开源许可与数据来源',
                          style: TextStyle(color: Color(0x889FD8E8))),
                    ),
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
                        style: TextStyle(color: Colors.white38, fontSize: 12)),
                    Expanded(
                      child: Slider(
                        value: _strokeScale,
                        min: 0.5,
                        max: 1.6,
                        divisions: 22,
                        activeColor: const Color(0x889FD8E8),
                        label: '${_strokeScale.toStringAsFixed(2)}×',
                        onChanged: (v) {
                          setState(() => _strokeScale = v);
                          saveStrokeScale(v);
                        },
                      ),
                    ),
                    const Text('粗',
                        style: TextStyle(color: Colors.white38, fontSize: 12)),
                    SizedBox(
                      width: 48,
                      child: Text('${_strokeScale.toStringAsFixed(2)}×',
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 13)),
                    ),
                  ]),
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
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () {
                        saveSkeletonEndpoint(_skelUrl.text);
                        saveOcrEndpoint(_ocrUrl.text);
                        setState(() {});
                      },
                      child: const Text('保存描摹服务设置',
                          style: TextStyle(color: Color(0x889FD8E8))),
                    ),
                  ),
                  const SizedBox(height: 18),
                  _section('AI 配置 · 真实模型'),
                  _info(
                    '配置后右下角 AI 助理走真实模型（未配置则离线演示）：粗稿整理 / '
                    '粗稿美化。请求会附上整板截图，模型需支持图片输入（多模态），'
                    '只返回变换指令、几何由本地执行。web 端浏览器直连要求端点支持 '
                    'CORS：OpenRouter ✓ / SiliconFlow ✓ / OpenAI 官方端点 ✗；'
                    'iOS 无此限制。配置只保存在本设备。',
                  ),
                  _field('端点 · OpenAI 兼容基地址', _endpoint,
                      hint: 'https://openrouter.ai/api/v1'),
                  _field('API Key（本地模型可留空）', _apiKey, hint: 'sk-…',
                      obscure: _obscure,
                      onToggleObscure: () =>
                          setState(() => _obscure = !_obscure)),
                  _field('模型 · 需多模态', _model,
                      hint: 'google/gemini-2.5-flash'),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _btn('保存', _save, filled: true),
                      const SizedBox(width: 10),
                      _btn(_testing ? '测试中…' : '测试连接',
                          _testing ? null : _test),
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
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8, top: 4),
        child: Text(title,
            style: const TextStyle(
                color: Colors.white38,
                fontSize: 12,
                fontWeight: FontWeight.w600)),
      );

  Widget _info(String body) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(13),
        decoration: _cardDeco(),
        child: Text(body,
            style:
                const TextStyle(color: Colors.white54, fontSize: 12, height: 1.5)),
      );

  Widget _kv(String k, String v) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(13),
        decoration: _cardDeco(),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k, style: const TextStyle(color: Colors.white70, fontSize: 13)),
            Flexible(
              child: Text(v,
                  textAlign: TextAlign.end,
                  style: const TextStyle(color: Colors.white38, fontSize: 12)),
            ),
          ],
        ),
      );

  BoxDecoration _cardDeco() => BoxDecoration(
        color: const Color(0xF01F1E1B),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0x2EFFFFFF)),
      );

  Widget _field(String label, TextEditingController ctrl,
      {String? hint,
      bool obscure = false,
      VoidCallback? onToggleObscure}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(13, 10, 13, 10),
      decoration: _cardDeco(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 11,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          TextField(
            controller: ctrl,
            obscureText: obscure,
            cursorColor: Colors.white70,
            style: const TextStyle(color: Colors.white, fontSize: 14),
            decoration: InputDecoration(
              isDense: true,
              hintText: hint,
              hintStyle: const TextStyle(color: Colors.white24, fontSize: 13),
              filled: true,
              fillColor: const Color(0x14FFFFFF),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(9),
                borderSide: BorderSide.none,
              ),
              suffixIcon: onToggleObscure == null
                  ? null
                  : GestureDetector(
                      onTap: onToggleObscure,
                      child: Icon(
                        obscure ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
                        size: 17,
                        color: Colors.white38,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _modeBtn(TraceMode mode, String label) {
    final active = _traceMode == mode;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          setState(() => _traceMode = mode);
          saveTraceMode(mode);
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: active ? const Color(0xFF2E4638) : const Color(0xFF202A24),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: active
                    ? const Color(0xFF9FD8E8)
                    : const Color(0x2EFFFFFF)),
          ),
          child: Center(
            child: Text(label,
                style: TextStyle(
                    color: active ? Colors.white : Colors.white60,
                    fontSize: 14,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400)),
          ),
        ),
      ),
    );
  }

  Widget _btn(String label, VoidCallback? cb, {bool filled = false}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: cb,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 22),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(11),
          color: filled ? const Color(0x339FD8E8) : const Color(0x14FFFFFF),
          border: Border.all(color: const Color(0x559FD8E8)),
        ),
        alignment: Alignment.center,
        child: Text(label,
            style: const TextStyle(
                color: Color(0xFF9FD8E8),
                fontSize: 13,
                fontWeight: FontWeight.w600)),
      ),
    );
  }
}
