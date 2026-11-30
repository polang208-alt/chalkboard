import 'types/point_vector.dart';

@Deprecated("Use 'PointVector' instead")
class Point extends PointVector {
  const Point(
    super.x,
    super.y, [
    super.pressure,
  ]);
}
