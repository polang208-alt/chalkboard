/// 实验功能开关。
///
/// 画板是唯一落笔的地方：实验页（独立板面、离线讲解）不进产品入口，
/// 只有带 `--dart-define=LAB=1` 的构建才把它们露出来，供验证与演示。
const bool kLabFeatures = bool.fromEnvironment('LAB');
