import 'package:flutter_test/flutter_test.dart';
import 'package:chalkboard_mvp/document/board_document.dart';
import 'package:chalkboard_mvp/ui/controllers/export_controller.dart';

void main() {
  const c = ExportController();

  test('空板/空列表不触碰分享，返回 empty', () async {
    final empty = BoardDocument();
    expect((await c.single(empty, name: 'x.png')).error, 'empty');
    expect((await c.pdf(const [])).error, 'empty');
    expect((await c.all(const [], const [])).error, 'empty');
  });
}
