import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';

import '../../ai/ai_board_mode.dart';
import '../../ai/ai_config.dart';
import '../../ai/visual_lesson_transport.dart';
import '../app_palette.dart';
import '../chrome/chrome.dart';
import '../experiments/lesson_board.dart';
import '../experiments/stream_lesson_board.dart';
import 'settings_page.dart';

class StreamLessonPage extends StatefulWidget {
  const StreamLessonPage({
    super.key,
    this.transportFactory,
    this.initialText = visualLessonExample,
    this.mode = AiBoardMode.explain,
    this.autoStart = false,
  });

  final VisualLessonTransport Function(AiConfig)? transportFactory;
  final String initialText;
  final AiBoardMode mode;
  final bool autoStart;

  @override
  State<StreamLessonPage> createState() => _StreamLessonPageState();
}

class _StreamLessonPageState extends State<StreamLessonPage>
    with SingleTickerProviderStateMixin {
  late final _question = TextEditingController(text: widget.initialText);
  final _drawings = <LessonDrawing>[];
  final _arrivals = <int>[];
  final _latency = Stopwatch();
  late final AnimationController _clock;
  StreamSubscription<LessonStep>? _subscription;
  VisualLessonTransport? _transport;
  Timer? _hold;
  int _index = -1;
  bool _autoPlay = false;
  bool _reduceMotion = false;
  bool _complete = false;
  String? _error;
  LessonDelivery? _delivery;

  bool get _drawing => widget.mode == AiBoardMode.draw;

  bool get _receiving => _transport != null;
  bool get _hasNext => _index + 1 < _drawings.length;
  bool get _waiting =>
      _receiving &&
      _autoPlay &&
      !_hasNext &&
      _hold == null &&
      !_clock.isAnimating;

  @override
  void initState() {
    super.initState();
    _clock =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 1400),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed && _autoPlay) {
            _hold = Timer(const Duration(milliseconds: 1800), () {
              _hold = null;
              if (mounted) setState(_advance);
            });
            setState(() {});
          }
        });
    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final config = AiConfig.load();
        if (config != null && config.isUsable) _start(config);
      });
    }
  }

  @override
  void dispose() {
    _cancelStream();
    _hold?.cancel();
    _clock.dispose();
    _question.dispose();
    super.dispose();
  }

  void _cancelStream() {
    final transport = _transport;
    _transport = null;
    transport?.cancel();
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  void _start(AiConfig config) {
    final question = _question.text.trim();
    if (_receiving || question.isEmpty) return;
    FocusScope.of(context).unfocus();
    final transport =
        widget.transportFactory?.call(config) ??
        AdaptiveVisualLessonTransport(config);
    setState(() {
      _stopPlayback();
      _reduceMotion = MediaQuery.disableAnimationsOf(context);
      _autoPlay = !_reduceMotion;
      _drawings.clear();
      _arrivals.clear();
      _index = -1;
      _error = null;
      _delivery = null;
      _complete = false;
      _transport = transport;
      _latency
        ..reset()
        ..start();
    });
    _subscription = transport
        .generate(question, mode: widget.mode)
        .listen(
          (step) {
            if (!mounted || _transport != transport) return;
            setState(() {
              _drawings.add(LessonDrawing(step));
              _delivery = transport.delivery;
              _arrivals.add(_latency.elapsedMilliseconds);
              if (_index < 0 && _reduceMotion) {
                _select(0);
              } else if (_autoPlay && !_clock.isAnimating && _hold == null) {
                _advance();
              }
            });
          },
          onDone: () {
            if (!mounted || _transport != transport) return;
            setState(() => _end(complete: true));
          },
          onError: (Object error) {
            if (!mounted || _transport != transport) return;
            final reason = error is FormatException
                ? error.message
                : '连接中断，请检查网络与模型端点后重试';
            setState(
              () => _end(
                error: _drawings.isEmpty
                    ? reason
                    : '已保留 ${_drawings.length} 步。$reason',
              ),
            );
          },
          cancelOnError: true,
        );
  }

  void _end({bool complete = false, String? error}) {
    _cancelStream();
    _latency.stop();
    _complete = complete;
    _error = error;
    if (!_hasNext && !_clock.isAnimating && _hold == null) _autoPlay = false;
  }

  void _stopPlayback() {
    _autoPlay = false;
    _hold?.cancel();
    _hold = null;
    _clock.stop();
  }

  void _select(int index, {bool animate = false}) {
    _index = index;
    if (animate) {
      _clock.forward(from: 0);
    } else {
      _clock.value = 1;
    }
  }

  void _advance() {
    if (!_autoPlay) return;
    if (_hasNext) {
      _select(_index + 1, animate: true);
    } else if (!_receiving) {
      _autoPlay = false;
    }
  }

  void _toggle() => setState(() {
    if (_autoPlay) {
      _stopPlayback();
    } else if (_reduceMotion) {
      _select(_hasNext ? _index + 1 : 0);
    } else {
      _autoPlay = true;
      if (!_clock.isCompleted) {
        _clock.forward();
      } else if (!_hasNext && !_receiving) {
        _select(0, animate: true);
      } else {
        _advance();
      }
    }
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPaletteScope.of(context);
    final config = AiConfig.load();
    final ready = config != null && config.isUsable;
    return ChromePage(
      title: _drawing ? 'AI 画图' : 'AI 图解',
      backLabel: '画布',
      onBack: () => Navigator.of(context).maybePop(),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${widget.mode.label} · 临时板',
                    style: TextStyle(
                      color: p.label,
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '只发送本次文字，不读取或改动现有黑板。临时板退出后不保存。',
                    style: TextStyle(color: p.secondaryLabel, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  if (widget.autoStart)
                    Text(
                      widget.initialText,
                      style: TextStyle(color: p.label, fontSize: 16),
                    )
                  else
                    CupertinoTextField(
                      key: const Key('stream-lesson-question'),
                      controller: _question,
                      enabled: !_receiving,
                      maxLines: 2,
                      maxLength: 240,
                      placeholder: '输入一道适合用简单图形讲解的题目',
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      children: [
                        CupertinoButton(
                          key: const Key('stream-lesson-start'),
                          onPressed: _receiving
                              ? () => setState(
                                  () => _end(error: '已停止生成，保留已收到的步骤'),
                                )
                              : ready
                              ? () => _start(config)
                              : () async {
                                  await Navigator.of(context).push<void>(
                                    CupertinoPageRoute(
                                      builder: (_) => const SettingsPage(),
                                    ),
                                  );
                                  if (mounted) setState(() {});
                                },
                          child: Text(
                            _receiving
                                ? '停止生成'
                                : ready
                                ? widget.autoStart
                                      ? '重新生成'
                                      : '开始讲解'
                                : '先配置模型',
                          ),
                        ),
                        if (widget.autoStart)
                          CupertinoButton(
                            onPressed: () {
                              _cancelStream();
                              Navigator.of(context).pop(true);
                            },
                            child: const Text('修改指令'),
                          ),
                      ],
                    ),
                  ),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final board = LessonBoard(
                        painter: StreamLessonPainter(
                          _drawings.take(_index + 1).toList(),
                          _clock,
                        ),
                      );
                      final details = _details(p);
                      if (constraints.maxWidth >= 688) {
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 3, child: board),
                            const SizedBox(width: 16),
                            Expanded(flex: 2, child: details),
                          ],
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [board, const SizedBox(height: 8), details],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _details(AppPalette p) {
    final step = _index >= 0 ? _drawings[_index].step : null;
    final status =
        _error ??
        (_complete
            ? '已收齐 ${_drawings.length} 步'
            : _receiving
            ? (_index < 0
                  ? '正在等第一步…'
                  : _waiting
                  ? '正在等下一步…'
                  : '已收到 ${_drawings.length} 步，继续接收中')
            : _drawing
            ? '可以试试小猫、房子或简单物件'
            : '适合先试分数、面积一类能画出来的问题');
    final canToggle =
        step != null && (!_reduceMotion || _hasNext || !_receiving);
    final resumeLabel = _reduceMotion
        ? (_hasNext ? '继续看' : '从头看')
        : (_clock.isCompleted && !_hasNext && !_receiving ? '从头看' : '继续播放');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            status,
            style: TextStyle(color: p.secondaryLabel, fontSize: 13),
          ),
        ),
        if (step != null) ...[
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '第 ${_index + 1} 步 · ${step.title}',
                  style: TextStyle(
                    color: p.label,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  step.caption,
                  style: TextStyle(
                    color: p.secondaryLabel,
                    fontSize: 15,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              _button(
                '上一步',
                'previous',
                _index > 0 ? () => _jump(_index - 1) : null,
              ),
              _button(
                _autoPlay ? '暂停' : resumeLabel,
                'toggle',
                canToggle ? _toggle : null,
              ),
              _button('下一步', 'next', _hasNext ? () => _jump(_index + 1) : null),
              if (_complete)
                _button(
                  _drawing ? '查看成图' : '直接看结论',
                  'result',
                  _hasNext || !_clock.isCompleted
                      ? () => _jump(_drawings.length - 1)
                      : null,
                ),
            ],
          ),
          Text(
            '${_delivery == LessonDelivery.buffered ? '完整回复后播放' : '首步收到'}：${(_arrivals.first / 1000).toStringAsFixed(1)} 秒',
            style: TextStyle(color: p.secondaryLabel, fontSize: 12),
          ),
        ],
      ],
    );
  }

  void _jump(int index) => setState(() {
    _stopPlayback();
    _select(index);
  });

  Widget _button(String text, String key, VoidCallback? onPressed) =>
      CupertinoButton(
        key: Key('stream-lesson-$key'),
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        onPressed: onPressed,
        child: Text(text, style: const TextStyle(fontSize: 14)),
      );
}
