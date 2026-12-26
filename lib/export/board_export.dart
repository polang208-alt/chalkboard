import 'dart:io' show Directory, File;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../document/board_document.dart';
import '../ui/board_tone.dart';
import '../ui/board_thumb.dart' show BoardThumb;

/// 一个待分享的文件（web 走内存、原生先落临时目录）。
typedef _ExportFile = ({Uint8List bytes, String name, String mime});

/// 导出编排：黑板内容 → PNG / PDF → 系统分享面板 / 照片图库。
///
/// 渲染复用 [BoardThumb.render]（真实 StrokeRenderer 管线，含 AI 笔画——
/// 誊写/描摹结果与手写一视同仁）；本层只负责**出口**：
/// - 原生：文件写临时目录 → [XFile] 路径分享（iOS 分享面板可预览多图）；
/// - web：[XFile.fromData] 内存分享（Web Share API，可用则弹系统面板）；
/// - 存相册：[Gal]（iOS add-only 权限，随 Info.plist 声明自动弹窗）。
///
/// PDF 为纯 Dart 合成（一图一页、页尺寸随图），不经过任何原生能力。
///
/// 失败一律返回 false / null + debugPrint，不裸抛——UI 层只弹提示。
class BoardExport {
  BoardExport._();

  /// 分享分辨率上限（长边）。2048 在清晰度与分享体积间取衡。
  static const int exportMaxSide = 2048;
  static const double exportPad = 40.0;
  static const ui.Color exportBg = ui.Color(0xFF26382F);

  /// 透明背景（alpha=0）：PNG 编码会保留透明度。
  static const ui.Color exportTransparent = ui.Color(0x00000000);

  /// PDF 页面换算 DPI：2048px 长边 ≈ 14in 宽，阅读与打印都够。
  static const double pdfDpi = 144;

  /// 单文档（当前板 / 无限画布）→ PNG。
  /// [transparent] 为 true 时不铺黑板底色，直接输出透明底。
  static Future<Uint8List?> renderDoc(BoardDocument doc,
          {bool transparent = false}) =>
      BoardThumb.render(doc,
          maxSidePx: exportMaxSide,
          padPx: exportPad,
          bgPx: transparent ? exportTransparent : boardTone.value.base);

  /// 多板 → PNG 列表（跳过空板）。
  static Future<List<Uint8List>> renderBoards(List<BoardDocument> docs,
      {bool transparent = false}) async {
    final out = <Uint8List>[];
    for (final d in docs) {
      final png = await renderDoc(d, transparent: transparent);
      if (png != null) out.add(png);
    }
    return out;
  }

  /// 多张 PNG → 单份 PDF：一图一页、零边距、页尺寸跟随图片比例。
  ///
  /// 不写文字，所以不依赖字体嵌入；纯 Dart 合成，web 同样可用。
  static Future<Uint8List> buildPdf(List<Uint8List> pngs) async {
    if (pngs.isEmpty) {
      throw ArgumentError.value(pngs, 'pngs', 'PDF 至少需要一页');
    }
    final doc = pw.Document();
    for (final png in pngs) {
      final img = pw.MemoryImage(png);
      final w = (img.width ?? 1) * 72 / pdfDpi;
      final h = (img.height ?? 1) * 72 / pdfDpi;
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat(w, h),
        build: (_) => pw.Image(img, fit: pw.BoxFit.fill),
      ));
    }
    return doc.save();
  }

  /// 多板 → PDF（跳过空板；全空返回 null）。
  static Future<Uint8List?> renderPdf(List<BoardDocument> docs) async {
    final pngs = await renderBoards(docs);
    if (pngs.isEmpty) return null;
    return buildPdf(pngs);
  }

  /// 拉起系统分享。names 与 pngs 等长（决定文件名，如 板1.png）。
  static Future<bool> shareImages(List<Uint8List> pngs, List<String> names,
      {String? text}) async {
    if (pngs.isEmpty) return false;
    return _share([
      for (var i = 0; i < pngs.length; i++)
        (bytes: pngs[i], name: names[i], mime: 'image/png'),
    ], text: text);
  }

  /// 分享单份 PDF。
  static Future<bool> sharePdf(Uint8List bytes, String name,
          {String? text}) =>
      _share([(bytes: bytes, name: name, mime: 'application/pdf')],
          text: text);

  static Future<bool> _share(List<_ExportFile> items, {String? text}) async {
    if (items.isEmpty) return false;
    try {
      final files = <XFile>[];
      if (kIsWeb) {
        for (final it in items) {
          files.add(
              XFile.fromData(it.bytes, name: it.name, mimeType: it.mime));
        }
      } else {
        final dir = await getTemporaryDirectory();
        final sub = Directory('${dir.path}/chalkboard_export');
        await sub.create(recursive: true);
        for (final it in items) {
          final f = File('${sub.path}/${it.name}');
          await f.writeAsBytes(it.bytes, flush: true);
          files.add(XFile(f.path, mimeType: it.mime));
        }
      }
      await SharePlus.instance.share(ShareParams(
        files: files,
        title: '粉笔黑板',
        text: text,
      ));
      return true;
    } catch (e) {
      debugPrint('[export] 分享失败: $e');
      return false;
    }
  }

  /// 存入照片图库（仅 iOS/Android；调用方先做平台判断）。
  /// iOS 为 add-only 权限（系统按 Info.plist 描述自动弹一次窗）。
  static Future<bool> saveToPhotos(Uint8List png) async {
    try {
      final granted = await Gal.requestPermission(); // 拒绝返回 false
      if (!granted) return false;
      await Gal.putImageBytes(png);
      return true;
    } catch (e) {
      debugPrint('[export] 存入照片失败: $e');
      return false;
    }
  }
}
