import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/ai/ai_storage.dart' as kv;
import 'package:chalkboard_mvp/trace/trace_guess.dart';
import 'package:chalkboard_mvp/trace/trace_mode.dart';

void main() {
  group('自动档判定 guessTraceMode', () {
    test('不像线稿（照片 / 画作）→ 线稿，OCR 结果无关', () {
      expect(
          guessTraceMode(
              looksLineArt: false, ocrAvailable: true, transcribeAllowed: true),
          TraceMode.sketch);
      expect(
          guessTraceMode(
              looksLineArt: false,
              ocrAvailable: false,
              transcribeAllowed: false),
          TraceMode.sketch);
    });

    test('像线稿 + 认出够誊写的文字 → 誊写', () {
      expect(
          guessTraceMode(
              looksLineArt: true, ocrAvailable: true, transcribeAllowed: true),
          TraceMode.transcribe);
    });

    test('像线稿 + 文字不够誊写 → 临摹', () {
      expect(
          guessTraceMode(
              looksLineArt: true, ocrAvailable: true, transcribeAllowed: false),
          TraceMode.lineArt);
    });

    test('像线稿 + OCR 不可用 → 临摹', () {
      expect(
          guessTraceMode(
              looksLineArt: true, ocrAvailable: false, transcribeAllowed: true),
          TraceMode.lineArt);
    });
  });

  group('自动档第一层分流 autoSketchFirst', () {
    test('不像线稿（照片 / 画作 / 彩色）→ 线稿', () {
      expect(
          autoSketchFirst(
              looksLikeLineArt: false, looksInkLines: false, darkBoard: false),
          isTrue);
    });

    test('只是被 looksLikeLineArt 命中的灰度照片（报纸堆+木块字）→ 仍走线稿', () {
      // 样张实测：looksLikeLineArt=true（前景 0.314、平均饱和 0.212），
      // 但既不是纸上墨线（thinness 0.69）也不是深底板书。
      expect(
          autoSketchFirst(
              looksLikeLineArt: true, looksInkLines: false, darkBoard: false),
          isTrue);
    });

    test('纸上墨线 / 深底板书照 → 不走线稿（交给 guessTraceMode 选誊写 / 临摹）', () {
      expect(
          autoSketchFirst(
              looksLikeLineArt: true, looksInkLines: true, darkBoard: false),
          isFalse);
      expect(
          autoSketchFirst(
              looksLikeLineArt: true, looksInkLines: false, darkBoard: true),
          isFalse);
    });
  });

  group('描摹方式偏好（自动 / 显式）', () {
    tearDown(() => saveTraceMode(TraceMode.lineArt));

    test('没存过 → 自动；loadTraceMode 回落临摹', () {
      kv.write('trace.mode', '');
      expect(loadTraceModePref(), TraceModePref.auto);
      expect(isAutoTraceMode(), isTrue);
      expect(loadTraceMode(), TraceMode.lineArt, reason: '不走面板的路径回落临摹');
    });

    test('旧版存的未知值 → 自动', () {
      kv.write('trace.mode', 'weird');
      expect(loadTraceModePref(), TraceModePref.auto);
    });

    test('自动存取往返：写的是 auto', () {
      saveTraceModePref(TraceModePref.sketch);
      saveTraceModePref(TraceModePref.auto);
      expect(loadTraceModePref(), TraceModePref.auto);
      expect(isAutoTraceMode(), isTrue);
      expect(kv.read('trace.mode'), 'auto');
    });

    test('显式档位存取往返；自动 ↔ 显式互转', () {
      for (final m in TraceMode.values) {
        saveTraceMode(m);
        expect(loadTraceModePref(), prefOfTraceMode(m));
        expect(isAutoTraceMode(), isFalse);
        expect(loadTraceMode(), m);
        expect(traceModeOfPref(prefOfTraceMode(m)), m);
      }
      expect(traceModeOfPref(TraceModePref.auto), isNull);
      expect(prefOfTraceMode(null), TraceModePref.auto);
    });
  });
}
