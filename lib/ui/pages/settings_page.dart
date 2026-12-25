import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../ai/ai_config.dart';
import '../../ai/jev_router.dart';
import '../../app_version.dart';
import '../../engine/stroke.dart' show BrushKind;
import '../../trace/ocr_language.dart';
import '../../trace/sketch_edges.dart' show SketchStyle;
import '../../trace/trace_mode.dart';
import '../app_palette.dart';
import '../appearance.dart';
import '../brush_settings.dart';
import '../chrome/chrome.dart';
import '../pressable.dart';
import '../readable_width.dart';
import 'about_tech_page.dart';
import 'ai_settings_page.dart';
import 'guide_page.dart';
import 'stroke_preview.dart';

/// 设置页：Cupertino 导航栏 + inset grouped 列表 + 标准表单控件。
///
/// 主设置只放日常项：外观、描摹与笔触、高级入口、关于。
/// AI 端点 / 模型 / JEV 路由收进「高级 · AI 配置」子页，
/// 开源许可、引擎与源码收进「开源许可与技术说明」子页。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  // ---- 统一色板下的列表配色（随外观 / 强调色变）----
  AppPalette get _p => AppPaletteScope.of(context);
  TextStyle get _headerStyle => TextStyle(
      color: _p.tertiaryLabel, fontSize: 13, fontWeight: FontWeight.w600);
  TextStyle get _footerStyle =>
      TextStyle(color: _p.tertiaryLabel, fontSize: 13, height: 1.5);
  TextStyle get _titleStyle => TextStyle(color: _p.label, fontSize: 16);
  TextStyle get _subStyle => TextStyle(color: _p.secondaryLabel, fontSize: 13);

  AppearanceMode _appearance = appearanceMode.value;
  AccentChoice _accent = accentChoice.value;
  CanvasTopBarMode _canvasTopBar = canvasTopBarMode.value;
  TraceModePref _traceModePref = TraceModePref.auto;
  SketchStyle _sketchStyle = SketchStyle.line;
  OcrLanguage _ocrLanguage = OcrLanguage.general;
  double _strokeScale = 1.0;
  BrushKind _machineBrush = BrushKind.chalk;
  AiConfig? _saved;
  bool _jevEnabled = false;

  @override
  void initState() {
    super.initState();
    _saved = AiConfig.load();
    _jevEnabled = JevConfig.load()?.isUsable ?? false;
    _traceModePref = loadTraceModePref();
    _sketchStyle = loadSketchStyle();
    _ocrLanguage = loadOcrLanguage();
    _strokeScale = loadStrokeScale();
    _machineBrush = loadMachineBrush();
  }

  String get _aiStatus {
    if (_saved?.isUsable != true) return '未配置';
    return _jevEnabled ? '已配置 · 意图路由已启用' : '已配置';
  }

  Future<void> _openAiSettings() async {
    await Navigator.of(context).push(
      CupertinoPageRoute<void>(builder: (_) => const AiSettingsPage()),
    );
    if (!mounted) return;
    setState(() {
      _saved = AiConfig.load();
      _jevEnabled = JevConfig.load()?.isUsable ?? false;
    });
  }

  void _openGuide() {
    Navigator.of(context).push(
      CupertinoPageRoute<void>(
          builder: (_) => const GuidePage(backLabel: '设置')),
    );
  }

  void _openAboutTech() {
    Navigator.of(context).push(
      CupertinoPageRoute<void>(builder: (_) => const AboutTechPage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ChromePage(
      title: '设置',
      backLabel: '画布',
      backKey: const Key('settings-back'),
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
                  child: Text('外观、描摹与笔触偏好 · 设置只保存在本机',
                      style: TextStyle(color: _p.tertiaryLabel, fontSize: 13)),
                ),
                _section('外观', [
                  _segmentedRow(
                    '主题',
                    ChromeSegmented<AppearanceMode>(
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
                  _segmentedRow(
                    '画布顶栏',
                    ChromeSegmented<CanvasTopBarMode>(
                      value: _canvasTopBar,
                      items: const {
                        CanvasTopBarMode.canvas: '适配黑板',
                        CanvasTopBarMode.appearance: '跟随外观',
                      },
                      itemKeys: const {
                        CanvasTopBarMode.canvas: Key('topbar-canvas'),
                        CanvasTopBarMode.appearance: Key('topbar-appearance'),
                      },
                      onChanged: (m) {
                        HapticFeedback.selectionClick();
                        setState(() => _canvasTopBar = m);
                        saveCanvasTopBarMode(m);
                      },
                    ),
                  ),
                  _tile(title: '强调色', trailing: _accentPicker()),
                ],
                footer: Text(
                    '画布始终是深色黑板：「适配黑板」固定用深色顶栏与浅色文字图标，浅色外观下也清晰；「跟随外观」让顶栏随主题变浅或变深。',
                    style: _footerStyle),
                ),
                _section(
                  '描摹与笔触',
                  [
                    // 窄屏 / veneer 下分段控件换行到标题下面。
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
                          TraceModePref.transcribe:
                              Key('trace-pref-transcribe'),
                          TraceModePref.sketch: Key('trace-pref-sketch'),
                        },
                        onChanged: (p) {
                          HapticFeedback.selectionClick();
                          setState(() => _traceModePref = p);
                          saveTraceModePref(p);
                        },
                      ),
                    ),
                    _segmentedRow(
                      '线稿风格',
                      ChromeSegmented<SketchStyle>(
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
                    _segmentedRow(
                      '识别语言',
                      ChromeSegmented<OcrLanguage>(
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
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                      child: StrokePreview(
                          scale: _strokeScale, brush: _machineBrush),
                    ),
                    _tile(
                      title: '粗细',
                      additionalInfo: Text('${_strokeScale.toStringAsFixed(2)}×',
                          style: _subStyle),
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
                    _segmentedRow(
                      '笔刷',
                      ChromeSegmented<BrushKind>(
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
                  ],
                  footer: Text('描摹方式、线稿风格、识别语言与笔刷的说明见「使用说明」。',
                      style: _footerStyle),
                ),
                _section(
                  '高级',
                  [
                    _tile(
                      key: const Key('settings-ai'),
                      title: '高级 · AI 配置',
                      subtitle: _aiStatus,
                      trailing: const CupertinoListTileChevron(),
                      onTap: _openAiSettings,
                    ),
                  ],
                  footer: Text('配置 AI 端点、模型、密钥、思考与可选的意图路由。',
                      style: _footerStyle),
                ),
                _section('关于', [
                  _tile(
                    title: '版本',
                    subtitle: '粉笔黑板 v$appVersion',
                  ),
                  _tile(
                    key: const Key('settings-guide'),
                    title: '使用说明',
                    trailing: const CupertinoListTileChevron(),
                    onTap: _openGuide,
                  ),
                  _tile(
                    key: const Key('settings-tech'),
                    title: '开源许可与技术说明',
                    trailing: const CupertinoListTileChevron(),
                    onTap: _openAboutTech,
                  ),
                ]),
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

  Widget _tile({
    Key? key,
    required String title,
    String? subtitle,
    Widget? additionalInfo,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    return CupertinoListTile(
      key: key,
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
            child: Pressable(
              key: ValueKey('accent-${a.name}'),
              haptic: false,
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
                      color: AppPalette.of(_p.brightness, a).accentFill,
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
