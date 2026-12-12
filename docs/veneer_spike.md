# veneer 尖刺（工作包 0）

分支：`veneer-spike`。目标：在真机上确认 veneer 的原生表现，再决定是否按 1 → 2 → 3 → 4a → 5 推进。

## 怎么进尖刺页

```bash
flutter pub get
flutter run -d <iPhone 真机或模拟器> --dart-define=VENEER_SPIKE=1
```

- 不带 dart-define 就是正常 app。
- 需要 Xcode 26+（iOS 26 SDK）；系统 iOS 26+ 才走原生层，否则是 Flutter 复刻。

## 页面上有什么

- 原生导航栏：返回圆钮、标题、更多菜单（警告框 / 横幅 / 清空轨迹）。
- 画布：每帧重绘 + 手指轨迹；顶部读数显示原生/复刻、系统版本、帧率、最慢帧。
- 工具坞两种：`GlassBackground` 包 Flutter 内容（AI 按钮点按 + 长按）/ `GlassShape` 原生图标。
- 控件：开关、滑杆、分段、搜索框。
- 两个面板按钮：真原生面板（独立引擎）/ Flutter 面板（同一引擎）。

## 检查清单

1. 构建：Xcode 26+ 能出包，SPM 正常（项目无 Podfile）。
2. 导航栏：玻璃圆钮 + 标题，深色；列表滚到导航栏下方时出现滚动边缘模糊。
3. 画布：在画布上画线，轨迹跟手；读数帧率与不带尖刺时接近；工具坞盖在画布上不闪。
4. 工具坞：点按、长按 AI 都触发；切到 `GlassShape` 版本再试一遍。
5. 真原生面板：半屏/全屏档位、抓手、背后页面后退；面板里 request ping 有回复；关闭后主 app 收到结果。
6. Flutter 面板：同样的档位，但内容在同一引擎。
7. 警告框 / 横幅：原生样式。
8. 专注模式开关：导航栏与工具坞消失、再回来。
9. 不带 dart-define 启动：正常 app 无变化。

## 本机已验证（Windows）

- `pub get`、`analyze`、全量测试（502 项）、`flutter build web` 通过。
- 复刻路径（Android / iOS 15–25 的样子）：渲染、AI 点按与长按、Flutter 面板 request 往返。

## 已知注意点

- 复刻的搜索框是 Material `TextField`：需要 `Material` 祖先和 `MaterialLocalizations`。
- 复刻控件不吃 `accent`：开关、滑杆要传 `activeColor`。
- 复刻的玻璃容器在 `ListView` 里会被拉满宽：用 `Row` / `Align` 包一下。
- `UIUserInterfaceStyle = Dark` 写在 `ios/Runner/Info.plist`（仅本分支），强制 UIKit 深色。
- web 不能 import veneer（`dart:ffi`）：只允许 `lib/ui/veneer_spike/spike_entry_io.dart` 引用它。
