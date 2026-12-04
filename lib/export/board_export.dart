import 'dart:io' show Directory, File;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../document/board_document.dart';
import '../ui/board_thumb.dart' show BoardThumb;

/// 导出编排：黑板内容 → PNG → 系统分享面板 / 照片图库。
///
/// 渲染复用 [BoardThumb.render]（真实 StrokeRenderer 管线，含 AI 笔画——
/// 誊写/描摹结果与手写一视同仁）；本层只负责**出口**：
/// - 原生：PNG 写临时文件 → [XFile] 路径分享（iOS 分享面板可预览多图）；
/// - web：[XFile.fromData] 内存分享（Web Share API，可用则弹系统面板）；
/// - 存相册：[Gal]（iOS add-only 权限，随 Info.plist 声明自动弹窗）。
///
/// 失败一律返回 false + debugPrint，不裸抛——UI 层只弹提示。
class BoardExport {
  BoardExport._();

  /// 分享分辨率上限（长边）。2048 在清晰度与分享体积间取衡。
  static const int exportMaxSide = 2048;
  static const double exportPad = 40.0;
  static const ui.Color exportBg = ui.Color(0xFF26382F);

  /// 单文档（当前板 / 无限画布）→ PNG。
  static Future<Uint8List?> renderDoc(BoardDocument doc) =>
      BoardThumb.render(doc,
          maxSidePx: exportMaxSide, padPx: exportPad, bgPx: exportBg);

  /// 多板 → PNG 列表（跳过空板）。
  static Future<List<Uint8List>> renderBoards(List<BoardDocument> docs) async {
    final out = <Uint8List>[];
    for (final d in docs) {
      final png = await renderDoc(d);
      if (png != null) out.add(png);
    }
    return out;
  }

  /// 拉起系统分享。names 与 pngs 等长（决定文件名，如 板1.png）。
  static Future<bool> shareImages(List<Uint8List> pngs, List<String> names,
      {String? text}) async {
    if (pngs.isEmpty) return false;
    try {
      final files = <XFile>[];
      if (kIsWeb) {
        for (var i = 0; i < pngs.length; i++) {
          files.add(XFile.fromData(pngs[i],
              name: names[i], mimeType: 'image/png'));
        }
      } else {
        final dir = await getTemporaryDirectory();
        final sub = Directory('${dir.path}/chalkboard_export');
        await sub.create(recursive: true);
        for (var i = 0; i < pngs.length; i++) {
          final f = File('${sub.path}/${names[i]}');
          await f.writeAsBytes(pngs[i], flush: true);
          files.add(XFile(f.path));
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
