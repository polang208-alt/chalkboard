import 'package:cupertino_ui/cupertino_ui.dart';

import '../app_palette.dart';
import '../chrome/chrome.dart';
import '../experiments/triangle_lesson.dart';
import 'stream_lesson_page.dart';

typedef _Cue = ({int step, bool playing, bool started, bool finished});

/// 独立的验证页：整课都在同一块固定比例板面，返回后原项目不变。
class VisualExplanationPage extends StatefulWidget {
  const VisualExplanationPage({super.key});

  @override
  State<VisualExplanationPage> createState() => _VisualExplanationPageState();
}

class _VisualExplanationPageState extends State<VisualExplanationPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _clock;
  final _cue = ValueNotifier<_Cue>((
    step: 0,
    playing: false,
    started: false,
    finished: false,
  ));

  @override
  void initState() {
    super.initState();
    _clock = AnimationController(vsync: this, duration: TriangleLesson.duration)
      ..addListener(_syncCue)
      ..addStatusListener((_) => _syncCue());
  }

  @override
  void dispose() {
    _clock.dispose();
    _cue.dispose();
    super.dispose();
  }

  void _syncCue() {
    // 只有跨步或切换播放状态才重建控件；逐帧通知只重绘板面。
    _cue.value = (
      step: TriangleLesson.frame(_clock.value).step,
      playing: _clock.isAnimating,
      started: _clock.value > 0 || _clock.isAnimating,
      finished: _clock.isCompleted,
    );
  }

  void _showStep(int index) {
    _clock.value = TriangleLesson.drawnAt(index);
    _syncCue();
  }

  void _toggle() {
    if (_clock.isAnimating) {
      _clock.stop();
    } else if (MediaQuery.disableAnimationsOf(context)) {
      // 减少动态效果时改成逐步静态回看，仍能看完整个讲解。
      _showStep(
        !_cue.value.started || _cue.value.finished ? 0 : _cue.value.step + 1,
      );
    } else if (_clock.isCompleted) {
      _clock.forward(from: 0);
    } else {
      _clock.forward();
    }
    _syncCue();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPaletteScope.of(context);
    return ChromePage(
      title: '板书讲解实验',
      backLabel: '画布',
      backKey: const Key('lesson-back'),
      onBack: () => Navigator.of(context).maybePop(),
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 720;
            final board = TriangleLessonBoard(playback: _clock);
            final details = ValueListenableBuilder<_Cue>(
              valueListenable: _cue,
              builder: (context, cue, _) => _details(p, cue),
            );
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: wide ? 960 : 540),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '三角形面积为什么要除以 2？',
                        style: TextStyle(
                          color: p.label,
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '离线样例 · 不会改动你的黑板',
                        style: TextStyle(color: p.secondaryLabel, fontSize: 13),
                      ),
                      const SizedBox(height: 16),
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 3, child: board),
                            const SizedBox(width: 20),
                            Expanded(flex: 2, child: details),
                          ],
                        )
                      else ...[
                        board,
                        const SizedBox(height: 12),
                        details,
                      ],
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: CupertinoButton(
                          key: const Key('lesson-open-stream'),
                          onPressed: () {
                            if (_clock.isAnimating) _toggle();
                            Navigator.of(context).push<void>(CupertinoPageRoute(
                              builder: (_) => const StreamLessonPage(),
                            ));
                          },
                          child: const Text('试用 AI 流式讲解'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _details(AppPalette p, _Cue cue) {
    final steps = TriangleLesson.steps;
    final s = steps[cue.step];
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final action = cue.playing
        ? '暂停'
        : cue.finished
            ? '从头看'
            : !cue.started
                ? (reduceMotion ? '开始看' : '播放')
                : (reduceMotion ? '继续看' : '继续播放');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: p.card,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Semantics(
              liveRegion: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    cue.started
                        ? '第 ${cue.step + 1} / ${steps.length} 步'
                        : '共 ${steps.length} 步',
                    style: TextStyle(color: p.secondaryLabel, fontSize: 12),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    cue.started ? s.title : '跟着粉笔线看',
                    style: TextStyle(
                      color: p.label,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    cue.started ? s.caption : '先找底和高，再看两个相同的三角形能拼成什么。',
                    style: TextStyle(
                      color: p.secondaryLabel,
                      fontSize: 15,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _stepButton(
              '上一步',
              'lesson-previous',
              cue.step > 0 ? () => _showStep(cue.step - 1) : null,
            ),
            CupertinoButton.filled(
              key: const Key('lesson-toggle'),
              minimumSize: const Size(44, 44),
              padding: const EdgeInsets.symmetric(horizontal: 15),
              onPressed: _toggle,
              child: Text(action, style: const TextStyle(fontSize: 15)),
            ),
            _stepButton(
              '下一步',
              'lesson-next',
              !cue.started
                  ? () => _showStep(0)
                  : cue.step + 1 < steps.length
                      ? () => _showStep(cue.step + 1)
                      : null,
            ),
          ],
        ),
        Center(
          child: _stepButton(
            '直接看结论',
            'lesson-result',
            cue.finished ? null : () => _showStep(steps.length - 1),
          ),
        ),
      ],
    );
  }

  Widget _stepButton(String label, String key, VoidCallback? onPressed) =>
      CupertinoButton(
        key: Key(key),
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        onPressed: onPressed,
        child: Text(label, style: const TextStyle(fontSize: 14)),
      );
}
