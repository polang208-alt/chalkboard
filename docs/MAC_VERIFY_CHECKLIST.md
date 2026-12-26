# Mac / 真机待确认清单（第 0 批提审配置）

> 记录：2026-12-25 · 对应提交 `316287d`（隐私清单、加密声明、本地化收口）
> 状态：待 Mac 上确认。Windows 主机无法执行 Xcode Archive / Generate Privacy Report，以下逐项打勾并回填结果。
> 相关审查：[HIG_LAYOUT_REVIEW.md](HIG_LAYOUT_REVIEW.md)

## 1. 隐私清单合并（Xcode Archive）

- [ ] 在 Mac 打开 `ios/Runner.xcworkspace`，选真机或 Any iOS Device，`Product → Archive`。
- [ ] Organizer 选中本次 Archive，右键 `Generate Privacy Report`。
- [ ] 报告包含 Runner 的 `PrivacyInfo.xcprivacy`：`NSPrivacyTracking = false`、`NSPrivacyCollectedDataTypes` 空、`NSPrivacyAccessedAPITypes` 含 `NSPrivacyAccessedAPICategoryUserDefaults → CA92.1`。
- [ ] 核对插件自带清单的合并结果：`shared_preferences_foundation`（自带 `UserDefaults → 1C8F.1`）、`path_provider_foundation`、`image_picker_ios` 等，报告中无未申报 Required Reason API 的警告。
- [ ] 检查 `Runner.app` 包根目录存在 `PrivacyInfo.xcprivacy`（Copy Bundle Resources 生效）。
- [ ] 若 Privacy Report 报出其他 category（如文件时间戳等），在 app 级 `ios/Runner/PrivacyInfo.xcprivacy` 补对应 `NSPrivacyAccessedAPITypes` 后再 Archive。

## 2. 出口合规与上传

- [ ] 确认全 App 只使用系统标准 TLS/HTTPS 与系统加密（无自研或非标准加密算法）；如属实，`ITSAppUsesNonExemptEncryption = false` 正确。
- [ ] 上传 TestFlight / App Store Connect 后不再出现加密合规问卷或警告。
- [ ] App Privacy 问卷与实际一致：无统计 SDK；「当前板」仅在用户主动提交时把板面截图/文字发往用户自己配置的 AI 端点；若默认端点或后续统计指向己方，需重新申报。

## 3. 本地化声明

- [ ] `ios/Runner/Info.plist`：`CFBundleDevelopmentRegion = zh-Hans`、`CFBundleLocalizations = [zh-Hans]`；`project.pbxproj`：`developmentRegion` / `knownRegions` 为 `zh-Hans`。
- [ ] 真机系统语言切到 English：主 app 与原生面板引擎都保持简体中文，系统控件 / 复制粘贴菜单为中文，无中英混排；切回中文正常。
- [ ] App Store Connect 主语言选「简体中文」；以后如果补英文文案，再恢复 `Locale('en', 'US')` 与对应本地化声明。

## 4. 第 0 批遗留的真机项

- [ ] **S1 状态栏**：浅色主题进入画布 / 专注模式，状态栏图标在深色黑板上可读；切设置、我的黑板、深色主题同样正常。代码已按顶栏配色套 `AnnotatedRegion<SystemUiOverlayStyle>`（默认画布 / 专注为浅色图标，跟随外观 + 浅色外观为深色图标），仍需真机确认原生 iOS 26 导航栏是否接管状态栏样式。
- [ ] **视觉**：设置 → 外观切换黑色 / 墨绿色 / 深绿色 / 中灰色黑板，检查画布纹理、暗角与顶栏配色；确认底部工具坞和粉笔盒的深色胶囊玻璃表面会随黑板色变化（不再固定墨绿），浅色外观下也保持深色前景；展开粉笔盒检查直立粉笔、脚下粉笔灰堆、选中卡片/短白线、圆形「＋」；检查缩略图 / 导出底色是否跟随当前黑板色。
- [ ] **无限画布纹理**：缩放到 85% 以下纹理平滑淡出、55% 以下完全隐藏为纯底色 + 暗角，任何缩放/平移下都不出现规律格状块；放大到 100% 纹理仍可见。
- [ ] **模式切换落笔**：在手绘有内容的板组（翻到第 2 块或更后）→ 切无限画布 → 切回板组，确认停留在原板且第一笔立即落在当前可见板上（不写错板、不需再切板）。
- [ ] **顶栏右侧三按钮**：设置、分享与「更多」并排显示且不挤压标题；设置直达设置页、分享直接弹出分享菜单，更多菜单里不再重复出现设置/分享；浅色外观与窄屏下图标清晰。
- [ ] **专注退出把手**：切换四种黑板色后进入专注模式，确认左下角「退出专注」胶囊表面与当前板色一致，不再是固定墨绿色。
- [ ] iOS 26 与较低支持版本真机启动正常（加入隐私清单后无启动 / 权限异常）。

## 5. 结果回填

- 通过项：在方框前注明「Mac 实测 ✅ 日期」。
- 失败项：记录 Xcode 报错 / 报告截图 / 真机型号与系统版本，并回到 `HIG_LAYOUT_REVIEW.md` 对应条目修复。
