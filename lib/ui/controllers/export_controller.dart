import '../../document/board_document.dart';
import '../../export/board_export.dart';

/// 导出编排（与 UI 解耦）：渲染、命名、分享/存相册只在这里做。
/// Home 只负责菜单、trace 与 toast。
class ExportController {
  const ExportController();

  /// 当前板/画布。
  Future<ExportResult> single(
    BoardDocument doc, {
    required String name,
    bool transparent = false,
  }) async {
    final png = await BoardExport.renderDoc(doc, transparent: transparent);
    if (png == null) return const ExportResult(false, 'empty');
    final ok = await BoardExport.shareImages([png], [name]);
    return ExportResult(ok, ok ? null : 'share');
  }

  /// 多块板一次分享。
  Future<ExportResult> all(List<BoardDocument> docs, List<String> names) async {
    if (docs.isEmpty) return const ExportResult(false, 'empty');
    final pngs = await BoardExport.renderBoards(docs);
    if (pngs.length != docs.length) {
      return const ExportResult(false, 'render');
    }
    final ok = await BoardExport.shareImages(pngs, names);
    return ExportResult(ok, ok ? null : 'share');
  }

  /// 全部板 → 一份 PDF（一板一页）。
  Future<ExportResult> pdf(List<BoardDocument> docs,
      {String name = '粉笔黑板.pdf'}) async {
    if (docs.isEmpty) return const ExportResult(false, 'empty');
    final pngs = await BoardExport.renderBoards(docs);
    if (pngs.isEmpty) return const ExportResult(false, 'render');
    final bytes = await BoardExport.buildPdf(pngs);
    final ok = await BoardExport.sharePdf(bytes, name);
    return ExportResult(ok, ok ? null : 'share');
  }

  Future<ExportResult> savePhotos(BoardDocument doc) async {
    final png = await BoardExport.renderDoc(doc);
    if (png == null) return const ExportResult(false, 'empty');
    final ok = await BoardExport.saveToPhotos(png);
    return ExportResult(ok, ok ? null : 'photos');
  }
}

class ExportResult {
  final bool ok;
  final String? error;
  const ExportResult(this.ok, this.error);
}
