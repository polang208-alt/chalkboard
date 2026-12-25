import 'package:cupertino_ui/cupertino_ui.dart';

/// 列表 / 表单页在大屏上的最大阅读宽度。
///
/// 手机宽度小于该值时铺满可用宽度；iPad 横屏或分屏时居中收窄，
/// 避免 13–15pt 的段落被拉到 900pt 的长行。
const double kReadableMaxWidth = 680;

/// 居中并限制最大宽度的内容容器。
class ReadableWidth extends StatelessWidget {
  const ReadableWidth({
    super.key,
    required this.child,
    this.maxWidth = kReadableMaxWidth,
  });

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    // 横向居中；纵向按内容收缩（heightFactor: 1），放在有最大高度约束的
    // 底部面板里不会把面板撑到全高。
    return Align(
      alignment: Alignment.topCenter,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}
