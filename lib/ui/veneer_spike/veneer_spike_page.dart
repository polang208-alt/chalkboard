// 工作包 0 尖刺：在本项目里验证 veneer 的原生表现（iOS 26+）与复刻表现
// （Android / iOS 15–25 / 测试）。只在原生平台编译，见 spike_entry.dart。
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/material.dart'
    show Material, MaterialType, Theme, ThemeData;
import 'package:flutter/scheduler.dart';
import 'package:veneer/veneer.dart';

import '../chalk_theme.dart';

/// 原生面板的入口：iOS 26 上跑在独立引擎里，只能靠 payload / request 与主 app 通信。
@pragma('vm:entry-point')
void veneerSpikeSheet() => runNativeSheet(const _SheetApp());

const _sheetLibrary =
    'package:chalkboard_mvp/ui/veneer_spike/veneer_spike_page.dart';

/// 复刻路径的黑板配色（原生路径用系统材质，不读这个）。
final _fallbackStyle = VeneerFallbackStyle.iosDark.copyWith(
  surface: const Color(0xFF2C3E33),
  innerSurface: const Color(0xFF3A4F41),
  selection: const Color(0x2EF6F1E4),
  border: const Color(0x1FF6F1E4),
  label: ChalkColors.cream,
  secondaryLabel: ChalkColors.secondary,
  accent: ChalkColors.yellow,
  badge: ChalkColors.danger,
);

const _labelStyle = TextStyle(color: ChalkColors.cream, fontSize: 15);

class VeneerSpikePage extends StatefulWidget {
  const VeneerSpikePage({super.key});

  @override
  State<VeneerSpikePage> createState() => _VeneerSpikePageState();
}

class _VeneerSpikePageState extends State<VeneerSpikePage>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _repaint = _Tick();
  final _trail = <Offset>[];
  final _frameMs = <double>[];
  Duration? _lastTick;
  double _fps = 0;
  double _worstMs = 0;

  bool _chrome = true;
  bool _nativeDock = false;
  bool _switch = true;
  double _slider = 0.5;
  int _segment = 0;
  int _aiTap = 0;
  int _aiLong = 0;
  String _event = '—';

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
    NativeSheet.setRequestHandler((name, args) async {
      if (name == 'ping') return 'pong from app';
      return null;
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _repaint.dispose();
    NativeSheet.setRequestHandler(null);
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    final last = _lastTick;
    _lastTick = elapsed;
    if (last != null) {
      _frameMs.add((elapsed - last).inMicroseconds / 1000);
      if (_frameMs.length > 120) _frameMs.removeAt(0);
      if (_frameMs.length % 30 == 0 && mounted) {
        setState(() {
          _fps = 1000 / (_frameMs.reduce((a, b) => a + b) / _frameMs.length);
          _worstMs = _frameMs.reduce(math.max);
        });
      }
    }
    _repaint.tick(elapsed);
  }

  void _note(String e) => setState(() => _event = e);

  @override
  Widget build(BuildContext context) {
    final content = Builder(
      builder: (context) {
        final mq = MediaQuery.of(context);
        return Stack(
          children: [
            ListView(
              padding: mq.padding.copyWith(bottom: mq.padding.bottom + 120),
              children: [
                _readout(),
                SizedBox(height: 300, child: _canvas()),
                _controls(),
                _sheetButtons(),
              ],
            ),
            if (_chrome)
              Positioned(
                left: 0,
                right: 0,
                bottom: mq.padding.bottom + 12,
                child: Center(child: _dock()),
              ),
          ],
        );
      },
    );
    return Theme(
      data: ThemeData.dark().copyWith(extensions: [_fallbackStyle]),
      // 复刻的搜索框是 Material TextField，需要一个 Material 祖先
      // （CupertinoApp 里没有，WP1 的抽象层要统一提供）。
      child: Material(
        type: MaterialType.transparency,
        child: _chrome
            ? NativeNavigationBar(
                leading: NativeBarButton(
                  icon: const NativeIcon.symbol('chevron.left'),
                  title: '返回',
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                title: const NativeBarTitle(
                    title: 'veneer 尖刺', subtitle: '导航栏 / 面板 / 玻璃'),
                trailing: [
                  NativeBarButton(
                    icon: const NativeIcon.symbol('ellipsis'),
                    title: '更多',
                    menu: [
                      NativeMenuItem(
                          title: '警告框',
                          icon: const NativeIcon.symbol(
                              'exclamationmark.triangle'),
                          onSelected: _alert),
                      NativeMenuItem(
                          title: '横幅',
                          icon: const NativeIcon.symbol('bell'),
                          onSelected: _banner),
                      const NativeMenuItem.divider(),
                      NativeMenuItem(
                          title: '清空轨迹',
                          icon: const NativeIcon.symbol('trash'),
                          destructive: true,
                          onSelected: _clearTrail),
                    ],
                  ),
                ],
                child: content,
              )
            : content,
      ),
    );
  }

  Widget _readout() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Text(
          '${Veneer.isSupported ? "原生层（iOS 26+）" : "Flutter 复刻"} · ${Platform.operatingSystemVersion}\n'
          '帧率 ${_fps.toStringAsFixed(0)} fps · 最慢帧 ${_worstMs.toStringAsFixed(1)} ms\n'
          'AI 点按 $_aiTap · 长按 $_aiLong · 最近事件：$_event',
          style: const TextStyle(
              color: ChalkColors.secondary, fontSize: 12, height: 1.6),
        ),
      );

  /// 画布：每帧重绘（模拟持续绘制），手指轨迹用 Listener 记录。
  Widget _canvas() => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _trail.add(e.localPosition),
        onPointerMove: (e) => _trail.add(e.localPosition),
        child: CustomPaint(
          painter: _BoardPainter(repaint: _repaint, trail: _trail),
          size: Size.infinite,
        ),
      );

  Widget _controls() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _row(
                '原生开关',
                NativeSwitch(
                    value: _switch,
                    activeColor: ChalkColors.yellow,
                    onChanged: (v) => setState(() => _switch = v))),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('原生滑杆', style: _labelStyle),
                const SizedBox(width: 12),
                Expanded(
                  child: NativeSlider(
                      value: _slider,
                      activeColor: ChalkColors.yellow,
                      onChanged: (v) => setState(() => _slider = v)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            NativeSegmentedControl(
              labels: const ['临摹', '誊写', '自动'],
              selectedIndex: _segment,
              onValueChanged: (i) => setState(() => _segment = i),
            ),
            const SizedBox(height: 12),
            NativeSearchField(
                placeholder: '搜索黑板', onChanged: (t) => _note('搜索：$t')),
            const SizedBox(height: 8),
            _row(
                '原生图标工具坞（GlassShape）',
                CupertinoSwitch(
                    value: _nativeDock,
                    onChanged: (v) => setState(() => _nativeDock = v))),
            _row(
                '显示导航栏与工具坞（专注模式）',
                CupertinoSwitch(
                    value: _chrome,
                    onChanged: (v) => setState(() => _chrome = v))),
          ],
        ),
      );

  Widget _row(String label, Widget trailing) => Row(
        children: [
          Expanded(child: Text(label, style: _labelStyle)),
          trailing,
        ],
      );

  Widget _sheetButtons() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Row(
          children: [
            Expanded(
              child: CupertinoButton.filled(
                  key: const Key('spike-native-sheet'),
                  onPressed: _openNativeSheet,
                  child: const Text('真原生面板')),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: CupertinoButton.tinted(
                  key: const Key('spike-flutter-sheet'),
                  onPressed: _openFlutterSheet,
                  child: const Text('Flutter 面板')),
            ),
          ],
        ),
      );

  Widget _dock() {
    if (_nativeDock) {
      return GlassGroup(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (symbol, label) in const [
              ('pencil', '粉笔'),
              ('eraser', '板擦'),
              ('arrow.uturn.backward', '撤销'),
              ('scope', '专注'),
              ('sparkles', 'AI'),
            ]) ...[
              GlassShape(
                  width: 56,
                  height: 56,
                  icon: NativeIcon.symbol(symbol),
                  onTap: () => _note('玻璃按钮：$label')),
              const SizedBox(width: 8),
            ],
          ],
        ),
      );
    }
    return GlassBackground(
      cornerRadius: 28,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _dockButton(CupertinoIcons.pencil, '粉笔'),
            _dockButton(CupertinoIcons.clear, '板擦'),
            _dockButton(CupertinoIcons.arrow_uturn_left, '撤销'),
            _dockButton(CupertinoIcons.scope, '专注'),
            // AI：点按 + 长按都要留在 Flutter 手里（GlassShape 只有 onTap）。
            GestureDetector(
              key: const Key('spike-ai'),
              onTap: () => setState(() => _aiTap++),
              onLongPress: () => setState(() => _aiLong++),
              child: const SizedBox(
                  width: 48,
                  height: 48,
                  child:
                      Icon(CupertinoIcons.sparkles, color: ChalkColors.yellow)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dockButton(IconData icon, String label) => GestureDetector(
        onTap: () => _note('工具坞：$label'),
        child: SizedBox(
            width: 48, height: 48, child: Icon(icon, color: ChalkColors.cream)),
      );

  /// 真 UIKit 面板：iOS 26 上另起引擎；其他平台自动退回 Flutter 面板。
  Future<void> _openNativeSheet() async {
    final result = await showNativeSheet<String>(
      context: context,
      entrypoint: 'veneerSpikeSheet',
      libraryUri: _sheetLibrary,
      payload: '主 app 的 payload',
      detents: const [NativeSheetDetent.medium, NativeSheetDetent.large],
      initialDetent: NativeSheetDetent.medium,
      builder: (_) => const _SheetPage(),
    );
    if (mounted) _note('原生面板结果：$result');
  }

  /// 不给 entrypoint：任何平台都是同一引擎里的 Flutter 面板（状态共享）。
  Future<void> _openFlutterSheet() async {
    final result = await showNativeSheet<String>(
      context: context,
      detents: const [NativeSheetDetent.medium, NativeSheetDetent.large],
      initialDetent: NativeSheetDetent.medium,
      builder: (_) => const _SheetPage(),
    );
    if (mounted) _note('Flutter 面板结果：$result');
  }

  Future<void> _alert() async {
    final i = await showNativeAlert(
      context: context,
      title: '彻底删除？',
      message: 'veneer 警告框：iOS 26 上是 UIAlertController。',
      tint: ChalkColors.yellow,
      actions: const [
        NativeAlertAction(title: '取消', style: NativeAlertActionStyle.cancel),
        NativeAlertAction(
            title: '删除', style: NativeAlertActionStyle.destructive),
      ],
    );
    if (mounted) {
      _note('警告框：${i == null ? "关闭" : i == 0 ? "取消" : "删除"}');
    }
  }

  Future<void> _banner() async {
    final shown = await showNativeBanner(
      title: '横幅',
      subtitle: '只在 iOS 26 原生显示',
      icon: const NativeIcon.symbol('bell'),
      style: const NativeBannerStyle(
        dark: true,
        titleStyle: TextStyle(color: ChalkColors.cream),
        subtitleStyle: TextStyle(color: ChalkColors.secondary),
      ),
      onTap: () => _note('横幅被点'),
    );
    if (mounted) _note(shown ? '横幅：已显示' : '横幅：未显示（复刻路径没有横幅）');
  }

  void _clearTrail() {
    _trail.clear();
    _note('已清空轨迹');
  }
}

/// 每帧通知画布重绘（不走 setState，避免整页重建）。
class _Tick extends ChangeNotifier {
  Duration elapsed = Duration.zero;

  void tick(Duration t) {
    elapsed = t;
    notifyListeners();
  }
}

class _BoardPainter extends CustomPainter {
  _BoardPainter({required Listenable repaint, required this.trail})
      : super(repaint: repaint);

  final List<Offset> trail;
  final DateTime _t0 = DateTime.now();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = ChalkColors.board);
    final t = DateTime.now().difference(_t0).inMilliseconds / 1000.0;
    final colors = [ChalkColors.cream, ChalkColors.yellow, ChalkColors.cyan];
    for (var k = 0; k < colors.length; k++) {
      final path = Path();
      for (var x = 0.0; x <= size.width; x += 8) {
        final y =
            size.height / 2 + math.sin(x / 38 + t * (2 + k)) * (40 + k * 18.0);
        if (x == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = colors[k]
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round,
      );
    }
    if (trail.length > 1) {
      final path = Path()..moveTo(trail.first.dx, trail.first.dy);
      for (final p in trail.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = ChalkColors.yellow
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BoardPainter oldDelegate) => true;
}

/// 原生面板引擎里的 app。
class _SheetApp extends StatelessWidget {
  const _SheetApp();

  @override
  Widget build(BuildContext context) => const CupertinoApp(
        debugShowCheckedModeBanner: false,
        theme: CupertinoThemeData(
            brightness: Brightness.dark, primaryColor: ChalkColors.yellow),
        home: _SheetPage(),
      );
}

class _SheetPage extends StatefulWidget {
  const _SheetPage();

  @override
  State<_SheetPage> createState() => _SheetPageState();
}

class _SheetPageState extends State<_SheetPage> {
  bool _switch = false;
  String _reply = '—';

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: const Color(0x00000000), // 透明：让面板自己的材质透出来
      navigationBar: CupertinoNavigationBar(
        middle: const Text('面板内容'),
        trailing: CupertinoButton(
          key: const Key('spike-sheet-close'),
          padding: EdgeInsets.zero,
          minimumSize: const Size(44, 44),
          onPressed: () => NativeSheet.close(context, 'ok'),
          child: const Text('关闭'),
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                  NativeSheet.isNativeSheet
                      ? '独立引擎（真 UIKit 面板）'
                      : '同一引擎（Flutter 面板）',
                  style: _labelStyle),
              const SizedBox(height: 8),
              FutureBuilder<Object?>(
                future: NativeSheet.payload(),
                builder: (_, snap) => Text('payload：${snap.data ?? "无"}',
                    style: const TextStyle(
                        color: ChalkColors.secondary, fontSize: 13)),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  CupertinoButton.tinted(
                    onPressed: () async {
                      final r = await NativeSheet.request('ping');
                      if (mounted) setState(() => _reply = '$r');
                    },
                    child: const Text('向主 app 请求 ping'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('回复：$_reply',
                        style: const TextStyle(
                            color: ChalkColors.secondary, fontSize: 13)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Text('面板内的原生开关', style: _labelStyle),
                  const Spacer(),
                  NativeSwitch(
                      value: _switch,
                      activeColor: ChalkColors.yellow,
                      onChanged: (v) => setState(() => _switch = v)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
