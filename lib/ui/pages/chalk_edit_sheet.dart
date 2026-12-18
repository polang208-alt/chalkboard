import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';

import '../../engine/stroke.dart';
import '../../engine/stroke_renderer.dart';
import '../app_palette.dart';
import '../chalk_presets.dart';
import '../chalk_slider.dart';
import '../chalk_tray.dart' show ChalkStick;
import '../chrome/chrome.dart';

/// 粉笔预设编辑 sheet：调色（精选粉笔色 + HSL 微调）/ 粗细档位 / 备注名 / 删除。
///
/// 调色板是自绘的：粉笔色只有十几个，风格要与粉笔盒一致，
/// 也不需要 HSV 色轮那种「什么颜色都能调」的重型组件。
///
/// 名字默认**推导**（色系 + 深浅 + 档位，例：浅紫65）：改颜色或改档位，
/// 名字必然跟着变；只有用户在「备注名」里填了字，才用备注名。
class ChalkEditSheet extends StatefulWidget {
  final ChalkPreset initial;

  /// 新增（true）还是编辑（false）——只影响标题。
  final bool isNew;

  /// 只有一支时不允许删除（粉笔盒不能空）。
  final bool canDelete;

  final void Function(ChalkPreset preset) onSave;
  final VoidCallback? onDelete;

  /// 恢复默认 7 支（sheet 内二次确认）。
  final VoidCallback? onResetDefaults;
  final VoidCallback onClose;

  const ChalkEditSheet({
    super.key,
    required this.initial,
    required this.isNew,
    required this.canDelete,
    required this.onSave,
    required this.onClose,
    this.onDelete,
    this.onResetDefaults,
  });

  @override
  State<ChalkEditSheet> createState() => _ChalkEditSheetState();
}

class _ChalkEditSheetState extends State<ChalkEditSheet> {
  AppPalette get _p => AppPaletteScope.of(context);

  late Color _color = opaqueChalk(widget.initial.color);
  late int _grade = normalizeChalkGrade(widget.initial.grade);
  late BrushKind _brush = widget.initial.brush;
  late final TextEditingController _note =
      TextEditingController(text: widget.initial.note ?? '');

  // HSL 三滑条的值自己存一份：颜色变灰/变黑后再从 8 位色反推会丢色相与饱和度
  // （饱和度拖到 0 再拖回来，原来的蓝就找不回来了）。
  late final ({double hue, double saturation, double lightness}) _hsl0 =
      chalkHsl(opaqueChalk(widget.initial.color));
  late double _hue = _hsl0.hue;
  late double _sat = _hsl0.saturation;
  late double _light = _hsl0.lightness;

  bool _confirmDelete = false;
  bool _confirmReset = false;
  Timer? _disarmTimer;

  @override
  void dispose() {
    _disarmTimer?.cancel();
    _note.dispose();
    super.dispose();
  }

  ChalkPreset get _draft => ChalkPreset(
        color: _color,
        grade: _grade,
        note: normalizeChalkNote(_note.text),
        brush: _brush,
      );

  /// 色板点选：整体换色，并把三滑条同步到新颜色。
  void _setColor(Color c) {
    final hsl = chalkHsl(c);
    setState(() {
      _color = opaqueChalk(c);
      _hue = hsl.hue;
      _sat = hsl.saturation;
      _light = hsl.lightness;
      _disarm();
    });
  }

  /// HSL 滑条：只改被拖的那一维，其余沿用 State 里的值。
  void _setHsl({double? hue, double? saturation, double? lightness}) {
    setState(() {
      _hue = hue ?? _hue;
      _sat = saturation ?? _sat;
      _light = lightness ?? _light;
      _color = chalkFromHsl(_hue, _sat, _light);
      _disarm();
    });
  }

  void _setGrade(int g) => setState(() {
        _grade = g;
        _disarm();
      });

  /// 解除删除/恢复默认的二次确认：任何编辑动作都会解除。
  void _disarm() {
    _confirmDelete = false;
    _confirmReset = false;
    _disarmTimer?.cancel();
    _disarmTimer = null;
  }

  /// 进入二次确认后 4 秒不动自动解除，避免「点过一次删除」后隔很久误删。
  void _armTimer() {
    _disarmTimer?.cancel();
    _disarmTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(_disarm);
    });
  }

  void _save() {
    widget.onSave(_draft);
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height - keyboard - 24;
    final draft = _draft;
    final autoName = draft.note == null;
    final displayName = autoName
        ? '${chalkColorWord(draft.color)} · ${draft.grade} 档'
        : draft.note!;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: keyboard),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: ChromeSheetSurface(
          color: _p.sheet,
          padding: EdgeInsets.fromLTRB(24, 10, 24, 18 + bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: ShaderMask(
                  // 滚动区底部渐隐：既提示还能继续滚，也避免最后一行被
                  // 视口边界硬生生切成半行。
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xFFFFFFFF),
                      Color(0xFFFFFFFF),
                      Color(0x00FFFFFF),
                    ],
                    stops: [0, 0.94, 1],
                  ).createShader(bounds),
                  blendMode: BlendMode.dstIn,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const ChromeSheetGrabber(),
                        const SizedBox(height: 6),
                        SizedBox(
                          height: 44,
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  widget.isNew ? '新增粉笔' : '编辑粉笔',
                                  style: TextStyle(
                                      color: _p.secondaryLabel,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                      letterSpacing: 0.3),
                                ),
                              ),
                              _closeButton(),
                            ],
                          ),
                        ),
                        // 名字实时联动：改色/改粗细这里立刻变。
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                displayName,
                                key: const Key('chalk-derived-name'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: _p.label,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w600,
                                    height: 1.15),
                              ),
                            ),
                            const SizedBox(width: 8),
                            _nameBadge(autoName ? '自动命名' : '备注名'),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _noteField(),
                        const SizedBox(height: 12),
                        _preview(draft),
                        const SizedBox(height: 14),
                        _sectionLabel('粉笔色'),
                        const SizedBox(height: 6),
                        _swatches(),
                        const SizedBox(height: 10),
                        _sliderRow(
                          label: '色相',
                          value: _hue,
                          min: 0,
                          max: 360,
                          display: '${_hue.round()}°',
                          sliderKey: const Key('chalk-hue-slider'),
                          gradient: [
                            for (var h = 0; h <= 360; h += 60)
                              chalkFromHsl(h.toDouble(), 0.85, 0.55),
                          ],
                          onChanged: (v) => _setHsl(hue: v),
                        ),
                        _sliderRow(
                          label: '饱和度',
                          value: _sat,
                          min: 0,
                          max: 1,
                          display: '${(_sat * 100).round()}%',
                          sliderKey: const Key('chalk-sat-slider'),
                          gradient: [
                            chalkFromHsl(_hue, 0, _light),
                            chalkFromHsl(_hue, 1, _light),
                          ],
                          onChanged: (v) => _setHsl(saturation: v),
                        ),
                        _sliderRow(
                          label: '明度',
                          value: _light,
                          min: 0,
                          max: 1,
                          display: '${(_light * 100).round()}%',
                          sliderKey: const Key('chalk-light-slider'),
                          gradient: [
                            const Color(0xFF000000),
                            chalkFromHsl(_hue, _sat, 0.5),
                            const Color(0xFFFFFFFF),
                          ],
                          onChanged: (v) => _setHsl(lightness: v),
                        ),
                        const SizedBox(height: 8),
                        _sectionLabel('笔触'),
                        const SizedBox(height: 2),
                        _sliderRow(
                          label: '粗细',
                          value: _grade.toDouble(),
                          min: kChalkGradeMin.toDouble(),
                          max: kChalkGradeMax.toDouble(),
                          divisions: (kChalkGradeMax - kChalkGradeMin) ~/
                              kChalkGradeStep,
                          display: '${draft.grade} 档',
                          sliderKey: const Key('chalk-grade-slider'),
                          gradient: const [
                            Color(0xFF3A3A3C),
                            Color(0xFFAEAEB2),
                          ],
                          onChanged: (v) => _setGrade(normalizeChalkGrade(v)),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '数值越大越粗；名称随颜色和粗细自动变化。',
                          style: TextStyle(
                              color: _p.tertiaryLabel,
                              fontSize: 12,
                              height: 1.45),
                        ),
                        const SizedBox(height: 6),
                        _sectionLabel('笔刷'),
                        const SizedBox(height: 6),
                        _brushPicker(),
                        const SizedBox(height: 4),
                        Text(
                          '细腻：均匀颗粒；粗糙：毛边、石板孔隙、轻重有浓淡。',
                          style: TextStyle(
                              color: _p.tertiaryLabel,
                              fontSize: 12,
                              height: 1.45),
                        ),
                        const SizedBox(height: 14),
                        _dangerActions(),
                      ],
                    ),
                  ),
                ),
              ),
              _footerActions(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _nameBadge(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: _p.chip,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: _p.chipBorder, width: 0.5),
        ),
        child: Text(
          text,
          style: TextStyle(color: _p.secondaryLabel, fontSize: 11.5),
        ),
      );

  Widget _noteField() => CupertinoTextField(
        key: const Key('chalk-note-input'),
        controller: _note,
        maxLength: kChalkNoteMax,
        placeholder: '备注名（可选，留空自动命名）',
        style: TextStyle(color: _p.label, fontSize: 15),
        cursorColor: _p.accent,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: _p.field,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: _p.fieldBorder),
        ),
        onChanged: (_) => setState(_disarm),
      );

  Widget _sectionLabel(String text) => Text(
        text,
        style: TextStyle(
            color: _p.secondaryLabel,
            fontSize: 12.5,
            fontWeight: FontWeight.w500),
      );

  /// 预览：一支实体粉笔 + 用真实渲染管线画的一段试写。
  Widget _preview(ChalkPreset p) {
    return Container(
      height: 84,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF27382C), Color(0xFF18231C)],
        ),
        border: Border.all(color: const Color(0x1FFFFFFF)),
      ),
      child: Row(
        children: [
          const SizedBox(width: 16),
          ChalkStick(
            color: p.color,
            width: chalkStickWidth(p),
            height: chalkStickHeight(p),
            angle: chalkStickAngle(0),
            seed: 3,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: CustomPaint(
              painter: _ChalkTryPainter(p),
              child: const SizedBox.expand(),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  Widget _swatches() {
    final selected = nearestSwatchIndex(_color);
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (var i = 0; i < kChalkSwatches.length; i++)
          Semantics(
            button: true,
            selected: i == selected,
            label: '粉笔色 ${chalkColorWord(kChalkSwatches[i])}',
            child: GestureDetector(
              key: ValueKey('chalk-swatch-$i'),
              behavior: HitTestBehavior.opaque,
              onTap: () => _setColor(kChalkSwatches[i]),
              child: Container(
                width: 40,
                height: 40,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i == selected
                      ? _p.label.withValues(alpha: 0.10)
                      : const Color(0x00000000),
                  border: i == selected
                      ? Border.all(color: _p.label, width: 1.5)
                      : null,
                ),
                child: Container(
                  decoration: BoxDecoration(
                    color: kChalkSwatches[i],
                    shape: BoxShape.circle,
                    border: Border.all(color: _p.separator, width: 0.5),
                  ),
                  child: i == selected
                      ? Icon(
                          CupertinoIcons.check_mark,
                          size: 15,
                          color: kChalkSwatches[i].computeLuminance() > 0.55
                              ? const Color(0xFF1C1C1E)
                              : const Color(0xFFFFFFFF),
                        )
                      : null,
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// 笔刷选择：这一支粉笔用哪种渲染器（预览立即跟着变）。
  Widget _brushPicker() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: _p.track,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          for (final b in BrushKind.values)
            Expanded(
              child: Semantics(
                button: true,
                selected: _brush == b,
                label: b.label,
                child: GestureDetector(
                  key: ValueKey('chalk-brush-${b.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _brush == b
                      ? null
                      : () => setState(() {
                            _brush = b;
                            _disarm();
                          }),
                  child: Container(
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _brush == b ? _p.thumb : const Color(0x00000000),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      b.label,
                      style: TextStyle(
                        color: _brush == b ? _p.label : _p.secondaryLabel,
                        fontSize: 15,
                        fontWeight:
                            _brush == b ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _sliderRow({
    required String label,
    required double value,
    required double min,
    required double max,
    required String display,
    required List<Color> gradient,
    required ValueChanged<double> onChanged,
    Key? sliderKey,
    int? divisions,
    double valueWidth = 68,
  }) {
    return Row(
      children: [
        SizedBox(
          width: 56,
          child: Text(label,
              style: TextStyle(color: _p.secondaryLabel, fontSize: 12.5)),
        ),
        Expanded(
          child: ChalkSlider(
            key: sliderKey,
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            gradient: gradient,
            semanticLabel: label,
            valueLabel: display,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: valueWidth,
          child: Text(
            display,
            textAlign: TextAlign.right,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: _p.label, fontSize: 12.5),
          ),
        ),
      ],
    );
  }

  /// 危险/重置操作放在滚动内容末尾，不再占用固定 footer。
  Widget _dangerActions() {
    final hasDelete = widget.canDelete && widget.onDelete != null;
    final hasReset = widget.onResetDefaults != null;
    if (!hasDelete && !hasReset) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(height: 1, color: _p.separator.withValues(alpha: 0.7)),
        const SizedBox(height: 4),
        Row(
          children: [
            if (hasDelete)
              Expanded(
                child: _textButton(
                  key: const Key('chalk-delete'),
                  label: _confirmDelete ? '再点一次确认删除' : '删除这支粉笔',
                  color: _p.danger,
                  onTap: () {
                    if (_confirmDelete) {
                      widget.onDelete!();
                      widget.onClose();
                    } else {
                      setState(() {
                        _confirmDelete = true;
                        _confirmReset = false;
                      });
                      _armTimer();
                    }
                  },
                ),
              ),
            if (hasDelete && hasReset)
              Container(width: 1, height: 18, color: _p.separator),
            if (hasReset)
              Expanded(
                child: _textButton(
                  key: const Key('chalk-reset-defaults'),
                  label: _confirmReset ? '再点一次恢复默认' : '恢复默认 7 支',
                  color: _p.secondaryLabel,
                  onTap: () {
                    if (_confirmReset) {
                      widget.onResetDefaults!();
                      widget.onClose();
                    } else {
                      setState(() {
                        _confirmReset = true;
                        _confirmDelete = false;
                      });
                      _armTimer();
                    }
                  },
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _footerActions() {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Expanded(
            child: _textButton(
              key: const Key('chalk-cancel'),
              label: '取消',
              color: _p.secondaryLabel,
              onTap: widget.onClose,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Semantics(
              button: true,
              label: '保存粉笔',
              child: GestureDetector(
                key: const Key('chalk-save'),
                behavior: HitTestBehavior.opaque,
                onTap: _save,
                child: Container(
                  height: 48,
                  decoration: BoxDecoration(
                    color: _p.accent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: Text('保存',
                      style: TextStyle(
                          color: _p.onAccent,
                          fontSize: 16,
                          fontWeight: FontWeight.w600)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _textButton({
    Key? key,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Center(
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontSize: 13.5, height: 1.2),
            ),
          ),
        ),
      ),
    );
  }

  Widget _closeButton() {
    return Semantics(
      button: true,
      label: '关闭',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onClose,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: _p.iconButton,
                shape: BoxShape.circle,
              ),
              child: Icon(CupertinoIcons.xmark, size: 16, color: _p.icon),
            ),
          ),
        ),
      ),
    );
  }
}

/// 试写预览：用真实渲染管线画一段波浪线，所见即所得。
class _ChalkTryPainter extends CustomPainter {
  final ChalkPreset preset;

  _ChalkTryPainter(this.preset);

  @override
  void paint(Canvas canvas, Size size) {
    final pts = <StrokePoint>[
      for (var i = 0; i <= 48; i++)
        StrokePoint(
          Offset(
            8 + (i / 48) * (size.width - 16),
            size.height / 2 +
                math.sin((i / 48) * math.pi * 3) * (size.height * 0.22),
          ),
          0.55 + 0.25 * math.sin((i / 48) * math.pi * 2),
        ),
    ];
    StrokeRenderer.paintStroke(
      canvas,
      Stroke(preset.style, pts, false),
      complete: true,
    );
  }

  @override
  bool shouldRepaint(covariant _ChalkTryPainter oldDelegate) =>
      oldDelegate.preset.color != preset.color ||
      oldDelegate.preset.grade != preset.grade ||
      oldDelegate.preset.brush != preset.brush;
}
