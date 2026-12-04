import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../ai/ai_config.dart';
import '../../app_version.dart';
import '../../trace/trace_mode.dart';
import 'stroke_preview.dart';
import '../../trace/endpoints.dart';
import '../../ai/http_ai_transport.dart';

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
      backgroundColor: const Color(0xFF1B2620),
      child: CustomScrollView(
        slivers: [
          const CupertinoSliverNavigationBar(largeTitle: Text('设置')),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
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
                      style:
                          TextStyle(color: Color(0x61FFFFFF), fontSize: 12)),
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
                      style:
                          TextStyle(color: Color(0x61FFFFFF), fontSize: 12)),
                  SizedBox(
                    width: 48,
                    child: Text('${_strokeScale.toStringAsFixed(2)}×',
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                            color: Color(0xB3FFFFFF), fontSize: 13)),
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
                    onToggleObscure: () => setState(() => _obscure = !_obscure)),
                _field('模型 · 需多模态', _model,
                    hint: 'google/gemini-2.5-flash'),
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
    );
  }

  // ---- 视觉构件（沿用既有卡片风格，控件全部 Cupertino） ----

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8, top: 4),
        child: Text(title,
            style: const TextStyle(
                color: Color(0x61FFFFFF),
                fontSize: 12,
                fontWeight: FontWeight.w600)),
      );

  Widget _info(String body) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(13),
        decoration: _cardDeco(),
        child: Text(body,
            style: const TextStyle(
                color: Color(0x8AFFFFFF), fontSize: 12, height: 1.5)),
      );

  Widget _kv(String k, String v) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(13),
        decoration: _cardDeco(),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k,
                style: const TextStyle(
                    color: Color(0xB3FFFFFF), fontSize: 13)),
            Flexible(
              child: Text(v,
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                      color: Color(0x61FFFFFF), fontSize: 12)),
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
                  color: Color(0x99FFFFFF),
                  fontSize: 11,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: CupertinoTextField(
                controller: ctrl,
                obscureText: obscure,
                style: const TextStyle(
                    color: Color(0xFFF6F1E4), fontSize: 14),
                placeholder: hint,
                placeholderStyle: const TextStyle(
                    color: Color(0x3DFFFFFF), fontSize: 13),
                padding: const EdgeInsets.symmetric(
                    horizontal: 10, vertical: 9),
                decoration: BoxDecoration(
                  color: const Color(0x14FFFFFF),
                  borderRadius: BorderRadius.circular(9),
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
                            color: const Color(0x61FFFFFF),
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
    return SizedBox(
      width: double.infinity,
      child: CupertinoSlidingSegmentedControl<int>(
        groupValue: _traceMode == TraceMode.transcribe ? 1 : 0,
        children: const {
          0: Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('手写临摹', style: TextStyle(fontSize: 14)),
          ),
          1: Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('誊写重写', style: TextStyle(fontSize: 14)),
          ),
        },
        onValueChanged: (v) {
          HapticFeedback.selectionClick();
          final mode = v == 1 ? TraceMode.transcribe : TraceMode.lineArt;
          setState(() => _traceMode = mode);
          saveTraceMode(mode);
        },
      ),
    );
  }
}
