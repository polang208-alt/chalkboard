# HIG 布局审查 · 粉笔黑板（iOS / iPadOS）

> 日期：2026-12-25
> 基线：`spike/visual-explanation` @ `764a0f5`（审查开始时工作区干净）
> 依据：Apple Human Interface Guidelines — Layout
> <https://developer.apple.com/cn/design/human-interface-guidelines/layout>
> 方法：通读 `lib/ui/**`、`lib/main.dart` 与 iOS 工程配置，对照 HIG 布局的「视觉层次 / 适配性 / 指南和安全区 / 平台考量」逐项核对；对比度用 WCAG 2.x 相对亮度公式实算；图标用 Pillow 检查。**未在真机或模拟器上操作**，标「待真机确认」的项以实机为准。
> 上一轮交互清单见 [UX_REVIEW.md](UX_REVIEW.md)（27 项已处理）。
>
> **修复状态（2026-12-25，本文件之后）**：第 0 批的 P0-1（隐私清单）、P1-1（加密声明）、A3（本地化声明）已修复；S1（状态栏样式）代码已修复（画布 / 专注模式按顶栏配色设 `SystemUiOverlayStyle`），真机确认待做。其余条目按报告排期。
> **第 1 批已落地（2026-12-25）**：V1（色板对比度与 accent/accentFill token）、A1（最小字号 + Dynamic Type 基础适配；关键面板 2.0× 回归）、V2（首次空板上手提示）；真机最大辅助字号走查待做。
> **第 2 批已落地（2026-12-25）**：V3（主设置收敛为四组、AI 配置与技术说明进子页、使用说明任务导向 + 技术说明折叠、画布「更多」直达）、T1（5 处命中区 ≥44pt）、V4（Pressable 按压反馈与触感）、T2（读屏语义补齐）、A2（680pt 阅读宽度 + 重命名弹窗滚动）、A4（横屏 / 大字号回归）；真机 VoiceOver 与 iPad 走查待做。可选的减弱动效（R1）、发布文案与启动屏（P2-1）未做。
> **画布体验补丁（2026-12-25）**：① 画布顶栏独立配色 `CanvasTopBarMode`（默认「适配黑板」= 深色条 + 浅色字/图标，浅色外观下也清晰；可改「跟随外观」），设置 → 外观可切换并落盘；顶栏垫同色底板 + `AnnotatedRegion<SystemUiOverlayStyle>`；② 粉笔屑掉落粒子（仅真人粉笔，分页 / 无限画布共用，抬笔后继续下落淡出，尊重「减弱动态效果」）；③ 板擦光标由透明圆改为实物毛毡板擦（与粉笔盒 EraserGlyph 同配色，含投影与缩放同步）。回归见 `test/canvas_top_bar_test.dart`、`test/chalk_dust_test.dart`、`test/eraser_cursor_test.dart`；真机观感待走查。
> **视觉打磨（2026-12-26）**：四色传统黑板（黑色 / 墨绿色 / 深绿色 / 中灰色，默认墨绿）与程序纹理（256px 无缝云斑 + 粉笔灰擦痕 + 细尘 + 暗角/上光）；设置 → 外观新增「黑板」色块选择并落盘，画布 / 无限画布 / 板组预览 / 缩略图 / 导出跟随当前黑板色；粉笔盒改为实体托盘（直立圆柱粉笔、各自脚下同色粉笔灰堆、选中抬升卡片与底部短白线、右侧竖分隔 + 圆形「＋」），工具坞改为胶囊玻璃（当前粉笔内胶囊、实物毡面板擦、专注取景框、渐变 AI 星标），两者表面 `BoardTone.panel` 随黑板色变化（cupertino 渐变/投影，veneer 玻璃 tint，内部固定深色前景）。回归见 `test/board_tone_test.dart`、`test/chalk_style_test.dart`、`test/canvas_top_bar_test.dart`、`test/compact_dock_test.dart`；真机观感待走查。
> **顶栏与专注把手（2026-12-26）**：设置、分享从「更多」菜单提到画布顶栏右侧，与「更多」并排（设置 / 分享 / 更多），「更多」保留照片描摹、涂鸦、使用说明、清空当前板等；专注模式退出把手表面改用 `BoardTone.panel` 渐变胶囊，随黑板色变化，前景奶油白。回归见 `test/studio_shell_test.dart`、`test/canvas_top_bar_test.dart`；真机走查待做。
> **黑板缺陷修复（2026-12-26）**：① 无限画布切回板组时，PageView 以当前 `_page` 重新挂载 controller，修复显示板与落笔板不同步（切回后首笔不生效 / 写错板）；② 纹理改 repeated ImageShader 平铺避免逐块半像素拼缝，无限画布缩放 <0.85 平滑淡出、<0.55 完全去掉纹理只留底色 + 暗角，消除缩小后的规律块状。回归见 `test/studio_shell_test.dart`、`test/board_tone_test.dart`。
> **Mac 待确认**：隐私清单合并 / Privacy Report、出口合规上传、en 系统语言回落、S1 状态栏真机项，逐项记录在 [MAC_VERIFY_CHECKLIST.md](MAC_VERIFY_CHECKLIST.md)。

## 0. 结论（先看这段）

1. **底子是好的**：原生 iOS 26 导航栏 + 玻璃面板、画布与面板安全区、工具坞 520pt 上限、板列表 3 列自适应、实验入口在 release 隐藏、自定义图标齐全且无透明通道——这些已经符合 HIG 布局。
2. **「体验不对劲」集中在三处**：
   - **浅色模式可读性**：三级灰 `#8E8E93` 作 12pt 说明文字只有 2.92–3.26:1；强调色（默认粉笔黄）作文字或按钮填充只有 3.34–4.45:1；深色蓝底白字 3.65:1。叠加全仓 134 处固定 `fontSize`（最小 10pt，56 处 ≤12.5pt）。
   - **首屏与信息架构**：首次进入是一块空黑板，没有空状态/上手引导；设置页 8 个分组把 AI 端点、JEV、思考、输出上限和外观设置平铺在一起；使用说明是 103 行开发者向技术文字。
   - **触控与语义**：5 处 34–40pt 自定义按钮、AI 异常卡的关闭钮没有读屏标签、面板里的自绘控件普遍没有按压态和触感。
3. **提审前配置（第 0 批已修复）**：已补 `PrivacyInfo.xcprivacy` 与 `ITSAppUsesNonExemptEncryption=false`，本地化声明收口为简体中文；S1 状态栏样式仍待真机确认。
4. **建议顺序**：先做 1–2 天能收口的「提审配置 + 可读性 + 首屏引导」，再动设置/说明的信息架构。如果只求尽快上线，iPad 要么按 A2 适配并真机走查，要么 v1.0 先只发 iPhone（`TARGETED_DEVICE_FAMILY = 1`）。

| 级别 | 含义 | 条目 |
|---|---|---|
| P0 | 提审硬门槛 | P0-1 隐私清单 |
| P1 | 首屏 / 主流程明显缺陷 | V1 对比度、V2 首屏空状态、V3 设置与说明过载、A1 动态字体、A2 iPad 宽度、A3 本地化、T1 触控目标、S1 状态栏样式、P1-1 加密声明 |
| P2 | 打磨项 | V4 按压反馈、T2 读屏语义、A4 横屏与键盘、R1 减弱动效、P2-x 配置与文案 |

---

## 一、对照 HIG 布局的现状总览

| HIG 要点 | 现状 | 判定 |
|---|---|---|
| 视觉层次：重要内容靠前、突出 | 画布为主角；顶栏左侧「我的黑板」、中间标题+板信息、右侧设置 / 分享 / 更多；工具坞 5 件封顶 520pt；板号、模式、缩放收进可点的标题胶囊 sheet；粉笔盒按需展开 | 达标 |
| 视觉层次：分组、对齐 | `CupertinoListSection.insetGrouped` + 自定义色板统一；卡片、分隔线一致 | 达标 |
| 视觉层次：渐进披露 | 主设置收敛为 4 组；AI 配置 / 技术信息进子页；使用说明任务导向 + 技术说明折叠；画布「更多」直达使用说明 | 达标（V3，已修复） |
| 视觉层次：区分控件与内容 | 原生导航栏 + Liquid Glass 浮起控件，黑板内容全幅在下；控件/内容区分清楚 | 达标 |
| 适配性：动态字体 | 已清零 <12pt 字号；固定高度行改最小高度 + 换行；分段控件按 `textScaler` 量宽；关键面板 2.0× 回归通过 | 基础适配已修（A1）；真机最大辅助字号待走查 |
| 适配性：尺寸类 / 大屏 | 工具坞 520pt 上限、板列表 3 列自适应；设置 / 说明 / 我的黑板 / AI 面板加 680pt 阅读宽度；重命名弹窗可滚动 | 已修（A2/A4）；iPad 真机待走查 |
| 适配性：语言与区域 | `supportedLocales` 曾声明 `zh_CN` + `en_US`，但全部文案硬编码中文 | 已收口为简体中文（A3，已修复） |
| 指南和安全区 | 画布、工具坞、粉笔盒、专注把手、面板、AI 键盘 inset 都消费了安全区；状态栏样式已随画布顶栏配色切换（S1 代码已修复） | 基本达标（S1 真机确认待做） |
| 平台考量 | 原生 iOS 26 chrome 优先、Cupertino 兜底；实验与调试入口在 release 隐藏；图标齐全无 alpha；iPad 四方向且未锁全屏 | 达标（iPad 布局见 A2） |

---

## 二、视觉层次

### V1 · 浅色模式多组颜色低于正文可读对比度 [P1，已修复]

**证据**

- 三级灰在浅色下是 `#8E8E93`（`lib/ui/app_palette.dart:149`），被大量用作分组头、页脚、说明文字：`lib/ui/pages/settings_page.dart:34-37`、`lib/ui/pages/guide_page.dart:14-16`、`lib/ui/pages/projects_page.dart:20`、`lib/ui/pages/trace_sheet.dart:254`。
- 强调色：默认是粉笔黄（`lib/ui/appearance.dart:19-20`），浅色强调色见 `lib/ui/app_palette.dart:23-45`；文字按钮直接用 `_p.accent`（如 `lib/ui/pages/trace_sheet.dart:573`）。
- 危险色浅色 `#E0352B`（`lib/ui/app_palette.dart:152`）也用于 12pt 删除/错误文字（`lib/ui/pages/projects_page.dart:672`）。

**实算对比度（WCAG 2.x，前景 on 背景）**

| 场景 | 现状 | 页面 `#F2F2F7` | 卡片 `#FFFFFF` | 结论 |
|---|---|---|---|---|
| 浅色三级灰文字 | `#8E8E93` | 2.92 | 3.26 | 不达标 |
| 浅色二级灰文字 | `#6C6C70` | 4.69 | 5.23 | 达标（可参考） |
| 浅色粉笔黄作文字 | `#B07A00` | 3.34 | 3.73 | 不达标 |
| 浅色系统蓝作文字 | `#007AFF` | 3.60 | 4.02 | 不达标 |
| 浅色墨绿作文字 | `#1F8A3B` | 3.96 | 4.41 | 不达标 |
| 浅色橙作文字 | `#C25900` | 3.98 | 4.45 | 不达标 |
| 浅色危险红作文案 | `#E0352B` | 3.99 | 4.46 | 不达标 |
| 浅色蓝底白字 | `#FFFFFF` on `#007AFF` | — | 4.02 | 不达标 |
| 浅色绿底白字 | `#FFFFFF` on `#1F8A3B` | — | 4.41 | 不达标 |
| 浅色橙底白字 | `#FFFFFF` on `#C25900` | — | 4.45 | 不达标 |
| 浅色黄底深字 | `#1C1C1E` on `#B07A00` | — | 4.56 | 达标 |
| 深色蓝底白字 | `#FFFFFF` on `#0A84FF` | — | 3.65 | 不达标 |

> 深色模式的其余组合均达标：三级灰在纯黑 / 卡片上为 6.44 / 5.22，黄 14.30、绿 10.39、橙 10.22、危险红 6.16 / 4.99、AI 青 13.46。

**建议修复（候选值均已实算，页面 / 卡片均 ≥4.5，白字压在填充上亦 ≥4.5）**

| Token | 浅色候选 | 说明 |
|---|---|---|
| `tertiaryLabel`（浅） | `#6E6E73`（4.54 / 5.07），或直接用 `secondaryLabel` | 三级灰只留给非关键图标/占位；凡是 12pt 说明一律换到达标色 |
| 粉笔黄 | 文字 `#8A5A00`（5.31 / 5.93）；填充保留 `#B07A00` + 深字 `#1C1C1E`（4.56） | 若填充改深，需同步改 `onAccent` |
| 系统蓝 | `#0062CC`（5.20 / 5.80，白字 5.80） | 文字与填充可共用 |
| 墨绿 | `#167331`（5.33 / 5.95，白字 5.95） | 文字与填充可共用 |
| 橙 | `#A64B00`（5.19 / 5.79，白字 5.79） | 文字与填充可共用 |
| 深色蓝底的 `onAccent` | 白字改黑字（5.76）或填充改 `#0071E3` + 白字（4.70） | 任选其一 |
| `danger`（浅） | `#C42B1B`（5.07 / 5.66） | — |

更稳的改法是把「强调色」拆成 `accentText` / `accentFill` / `onAccent` 三个语义 token：亮色继续做选中块、进度、装饰，文字和带字的填充走达标色。HIG 也提醒不要只靠颜色传达信息；颜色选择器已带勾选和读屏标签，这点保持。

**已落地（2026-12-25）**：`AppPalette` 拆出 `accent`（文字/图标/光标/tint）与 `accentFill`（填充）+ `onAccent`；浅色三级灰改 `#6E6E73`、危险色改 `#C42B1B`；浅色强调色文字/填充改为黄 `#8A5A00`/填充 `#B07A00`、蓝 `#0062CC`、绿 `#167331`、橙 `#A64B00`；深色蓝文字 `#0A84FF`、填充 `#0071E3`。发送钮、描摹选项、开关/滑条、强调色色板、涂鸦主按钮已切到 `accentFill`。`test/app_palette_test.dart` 锁定浅/深色 × 四种强调色全部正文、三级灰、危险色与按钮对比度 ≥4.5。

### V2 · 首次进入是纯黑空画布，没有空状态或上手引导 [P1，已修复]

**证据**

- `_hintChip()` 只在有 AI 提示、讲解、工作态或描摹状态时才出现，否则返回 `SizedBox.shrink()`（`lib/ui/home.dart:4351-4362`）。
- 全仓没有首次启动标记 / onboarding 逻辑（`home.dart`、`main.dart` 无相关字符串）；《使用说明》只挂在设置页导航栏的问号按钮上（`lib/ui/pages/settings_page.dart:290-295`）。
- 启动后直接进入黑板，工具坞只有图标与当前粉笔/板擦（`lib/ui/compact_dock.dart`）。

**影响**：新用户和 App Review 第一眼看到的是空黑板 + 一排小图标；不知道可以手写、长按 AI、或从「更多 → 照片描摹」导入。HIG 的视觉层次要求首屏能看出「下一步做什么」。

**建议**

- 空板首次进入时，在画布上放一张**可点掉的轻提示**（不自动消失、不遮住底部落笔区）；三行内说清：手指/Pencil 直接写画 · 点 AI 让它画 · 「更多」导入照片描摹。点一下「知道了」写入本机标记后不再出现。
- 不恢复计时器式引导，不破坏「专注模式无打扰」；只在空板 + 首次条件下出现。
- 若不想改首次启动逻辑，最低限度在「更多」菜单顶部或空板角落常驻一个「怎么用？」入口，直达使用说明。

**已落地（2026-12-25）**：`home.dart` 新增 `_onboardingCard`（`Key('onboarding-hint')`）与持久化键 `kOnboardingHintSeenKey`（本机 `kv`）。仅在空板、非专注模式且未读时悬于画布顶部，不遮底部落笔区；点「知道了」或第一次在画布落笔即收起并记住。`test/onboarding_hint_test.dart` 覆盖首次显示、点掉、落笔收起、已读不再出现与 2.0× 字号。

### V3 · 设置页与使用说明的信息过载、偏开发者文档 [P1，已修复]

**证据**

- 设置页平铺 8 个分组：外观、图片描摹模式、誊写 OCR 语言、笔触粗细、AI 与描摹的笔刷、AI 配置 · 真实模型、意图路由 · JEV（可选）、关于（`lib/ui/pages/settings_page.dart:305,324,376,393,417,435,517,578`）。
- AI 配置里直接暴露端点、API Key、模型、思考、输出上限、测试连接（`:436-516`）；JEV 再一组 Token/模型/测试（`:517-577`）；「关于」里有「引擎 Flutter 3.50 · perfect-freehand」「源码 github.com/...」（`:586-587`）。
- 使用说明 103 行，正文 13pt / 1.6 行高（`lib/ui/pages/guide_page.dart:16`），大量内部术语：`reasoning.enabled=false`、`chat_template_kwargs.enable_thinking=false`、`CORS：OpenRouter ✓ / SiliconFlow ✓ / OpenAI 官方端点 ✗`、`System One / JEV`（`lib/ui/pages/guide_page.dart:81-93`）。

**影响**：一个想画画/让孩子用的普通用户，打开设置首先看到 5 组调试项和一大段技术说明，找不到「外观」「描摹」这类日常选项；也削弱了「专业但不工程化」的产品感。HIG 的渐进披露要求先给常用项，复杂度按需展开。

**建议**

- 主设置只留「外观」「描摹与笔触」「关于」三组；把 AI 端点 / 模型 / 思考 / 输出上限 / JEV 收进一个「高级 · AI 配置」子页（设置页只露一行入口 + 当前状态「已配置 / 未配置」），高级子页里再分组。
- 「引擎」「源码」移进「关于 → 开源许可与技术说明」子页；主设置关于组只留版本、许可、使用说明。
- 使用说明改成任务导向：短句 + 编号步骤（「想描摹照片」「想让 AI 画东西」「换外观/强调色」），把 CORS、JEV、reasoning 参数收进末尾折叠的「技术说明」，或直接只留在 README。
- 与 V2 联动：把使用说明做成可从画布直接进入的普通子页（有清晰返回），而不是只在设置里。

**已落地（2026-12-25）**：主设置收敛为「外观 / 描摹与笔触 / 高级 / 关于」四组；AI 端点、模型、API Key、思考、输出上限、测试连接与 JEV 路由移入 `AiSettingsPage`（`lib/ui/pages/ai_settings_page.dart`，主设置只露一行入口 + 已配置/未配置状态）；「开源许可与技术说明」进 `AboutTechPage`（Arphic 许可、Flutter / perfect-freehand、源码、数据与隐私）；`GuidePage` 重写为 5 个任务分组 + 编号步骤，技术参数默认折叠在末尾；画布「更多」新增「使用说明」直达。回归见 `test/settings_page_test.dart`、`test/guide_page_test.dart`、`test/studio_shell_test.dart`。

### V4 · 自绘控件缺按下反馈，触感不一致 [P2，已修复]

**证据**

- 全仓 `HapticFeedback` 只在 `home.dart`（17 次）、`projects_page.dart`（8 次）、`settings_page.dart`（9 次）出现；`trace_sheet`、`intent_sheet`、`doodle_sheet`、`board_sheet`、`chalk_edit_sheet`、`chalk_tray`、`compact_dock` 均无触感。
- 这些面板里的选项是裸 `GestureDetector`（例如 `trace_sheet.dart:413-435` 风格按钮、`intent_sheet.dart:395-430` 类型分段），没有 `onTapDown` 缩放/高亮或水波态，只有选中后的静态变化。
- 原生导航栏按钮、玻璃 sheet 有系统按压反馈；**同一个 app 内两种手感**。

**建议**：给自绘可点元素统一封装一个最小的 `Pressable`（按下 opacity/scale 或底色变化 + `HapticFeedback.selectionClick()`），至少覆盖 trace / intent / chalk_edit 的选项与 AI 提示卡按钮；并与设置页强调色选择器（已有 `selectionClick`）对齐。

**已落地（2026-12-25）**：新增 `Pressable`（`lib/ui/pressable.dart`：按下 0.97 缩放 + 0.72 透明度，触发时 `selectionClick`、长按 `mediumImpact`）；已覆盖描摹、AI 对话、涂鸦、粉笔编辑、板与模式、粉笔盒、工具坞、AI 工作 / 结果 / 异常卡、操作详情、设置强调色与项目模式选项（工具坞 / 粉笔盒保留调用方触感避免双震）。`test/pressable_test.dart` 锁定按下反馈、恢复与触感。

---

## 三、适配性

### A1 · 固定小字号，未为动态字体（Dynamic Type）做适配 [P1，基础适配已修复]

**证据**

- `lib/ui/**` 共 134 处 `fontSize:`，其中 **56 处 ≤12.5pt**：10pt ×3、10.5pt ×1、11pt ×2、11.5pt ×7、12pt ×35、12.5pt ×8；13–15pt 共 61 处，最小 10。
  - 例子：`lib/ui/pages/trace_sheet.dart:214,254,615,622`（11.5 / 10.5）；`lib/ui/home.dart:4337`（11）、`:4695`（10）；`lib/ui/pages/projects_page.dart:604,695`（11.5）。
- 全仓没有任何 `textScaler` / `MediaQuery.textScalerOf` 处理（grep 无命中）。Flutter 会自动跟随系统文字大小，但这里的布局按固定字号硬编码了高度与单行：`trace_sheet.dart:422`（34）、`intent_sheet.dart:409`（36）、`home.dart:4398-4404`（工作态标题 `maxLines: 1`）、`intent_sheet.dart:417-423`（分段标签单行省略）。
- 原生分段控件宽度按固定 13pt 量文字：`lib/ui/chrome/chrome_veneer.dart:563-571`；系统字号放大或换语言后标签会与量出的宽度不一致。
- 原生导航栏标题/副标题、面板仍有系统组件与固定字号混用（使用说明/设置页用 12–13pt，首页顶栏副标题 12pt：`lib/ui/chrome/chrome_cupertino.dart:130`）。

**建议**

- 在 `appTheme()`（`lib/ui/app_palette.dart:215`）里定义语义字号（正文 15–17、辅助 13、脚注 12 仅用于非关键信息），项目里尽量用语义样式而不是散落数字。
- 正文最小 13pt，说明文字若必须 12pt 必须过对比度；工作态/错误提示等用户必须读懂的单行文本允许换行（去掉/放宽 `maxLines: 1`）。
- `_segmentedWidth` 用 `MediaQuery.textScalerOf(context).scale(13)` 量宽（并加宽度上限/换行策略）。
- 真机在「标准 / 较大 / 最大辅助字号」三档走查：设置行、AI 面板、描摹面板、AI 提示卡不截断、不溢出；固定高度行改为最小高度 + `IntrinsicHeight`/`Flexible`。

**已落地（2026-12-25）**：`lib/ui` 内 <12pt 字号清零（137 处 `fontSize`：12pt 26、12.5pt 4，其余 ≥13，12–12.5pt 多为说明/小标签；首页顶栏、说明页正文 13–14pt）；首页专注把手 / AI 工作、结果、提示卡与顶栏提示，描摹、AI 对话、涂鸦、板与模式、项目模式与重命名弹窗、设置页等固定高度行改为最小高度 + 内边距/可换行；设置页 4 个带分段控件的行改用 `_segmentedRow`（空间不够时折行）；`_segmentedWidth` 改用 `MediaQuery.textScalerOf` 量宽。2.0× 字号回归见 `test/settings_page_test.dart`、`trace_sheet_test.dart`、`sheet_app_test.dart`、`onboarding_hint_test.dart`；**真机「最大辅助字号」与其余面板（粉笔盒、粉笔编辑、项目弹窗）仍待走查**。

### A2 · iPad / 大屏：列表页没有阅读宽度约束；iPad 在目标设备里 [P1 / 可降级，已修复]

**证据**

- `TARGETED_DEVICE_FAMILY = "1,2"`（`ios/Runner.xcodeproj/project.pbxproj:368` 等三处），iPhone + iPad 都支持；iPad 四方向齐全（`ios/Runner/Info.plist:68-73`）且未设 `UIRequiresFullScreen`，即声明支持分屏。
- 做对的部分：画布工具坞 `maxWidth: 520` 居中（`lib/ui/home.dart:4218`）；板列表按宽度算 3 列（`lib/ui/pages/board_sheet.dart:196-198`）；实验页宽屏才分栏（且 release 默认不露出）。
- 未做宽约束的：`SettingsPage`、`GuidePage`、`ProjectsPage` 均为整宽 `ListView` + insetGrouped 卡片（全文件无 `ConstrainedBox(maxWidth:)`）；`IntentSheet` 同样没有最大宽度（`lib/ui/pages/intent_sheet.dart:190-247`）。iPad 竖屏/横屏下 13pt 段落可拉到 900pt+ 行长，阅读和扫视都变差。
- `_RenameDialog` 的内容是固定 `Padding + Column`，没有 `SingleChildScrollView`（`lib/ui/pages/projects_page.dart:744-772`），而同文件的 `_NewProjectDialog` 有（`:653-655`）——横屏 + 键盘或大字号时存在被遮挡/溢出风险。

**建议**

- 在常规宽度（`MediaQuery.sizeOf(context).width >= 600` 或 `LayoutBuilder`）给 Settings / Guide / Projects / IntentSheet 内容套 `Center + ConstrainedBox(maxWidth: 640~720)`；卡片仍可通栏留边，但文本有上限。
- iPad 底部 sheet 用系统 sheet 尺寸（原生路径）时真机确认；Flutter 自绘 sheet 路径需限宽。
- 给 `_RenameDialog` 套 `SingleChildScrollView`，并测横屏 + 键盘。
- **快速上线策略**：如果近期不做 iPad 真机走查，将 `TARGETED_DEVICE_FAMILY` 暂设为 `1`（仅 iPhone）；App Store 只要求 iPhone 截图，可少一整轮 iPad 布局验收。等 v1.1 再恢复 iPad。

**已落地（2026-12-25）**：新增 `ReadableWidth`（`lib/ui/readable_width.dart`，最大 680pt 居中）：`SettingsPage`、`GuidePage`、`ProjectsPage`（含最近删除）、`AiSettingsPage`、`AboutTechPage` 的列表与 `IntentSheet` 面板内容全部限宽；`_RenameDialog` 内容包 `SingleChildScrollView`（`Key('rename-dialog-scroll')`）。`test/responsive_layout_test.dart` 覆盖 1024×768 下设置 / 说明 / 我的黑板 / AI 面板的居中与限宽；`test/projects_page_test.dart` 覆盖 2.0× 横屏重命名错误态。保留 iPad 目标设备；真机 iPad 分屏 / Slide Over 走查仍待做。

### A3 · 本地化声明与文案不一致 [P1，已修复]

**证据**

- `lib/main.dart:159-162`：`supportedLocales = [Locale('zh','CN'), Locale('en','US')]`，并注册了全局 Cupertino / Material / Widgets 本地化；但 app 内所有可见字符串是硬编码中文，无 app 级本地化表。
- 工程 `developmentRegion = en`（`ios/Runner.xcodeproj/project.pbxproj:196`）；`Info.plist` 的 `CFBundleDevelopmentRegion = $(DEVELOPMENT_LANGUAGE)`。
- 影响：英文系统下系统控件（复制/粘贴、权限弹窗按钮）显示英文，界面正文仍是中文：中英混排；App Store 元数据语言与 App 内支持语言也对不上。

**建议**（v1.0 走最短路径）

- 先只声明简体中文：`supportedLocales: const [Locale('zh', 'CN')]`；Xcode `developmentRegion` 与 `Info.plist` 改为 `zh-Hans`；App Store 主语言选简体中文。等英文文案真的完成后再加 `en`。
- 或者在发布前补齐英文文案与 `en` 本地化；不要只加 locale 不加文案。
- **已落地（2026-12-25）**：`lib/main.dart` 与 `lib/ui/sheets/sheet_app.dart` 的 `supportedLocales` 只留 `zh_CN`；`Info.plist` 显式写 `CFBundleDevelopmentRegion = zh-Hans`、`CFBundleLocalizations = [zh-Hans]`；Xcode 工程 `developmentRegion` / `knownRegions` 改为 `zh-Hans`。回归测试：`test/app_localization_test.dart`（en_US 系统语言回落 zh_CN）、`test/sheet_app_test.dart`（面板引擎回落）、`test/app_store_config_test.dart`（配置锁定）。

### A4 · 横屏与键盘 [P2，已修复]

**证据**

- iPhone 支持竖屏 + 左右横屏（`ios/Runner/Info.plist:62-66`）。画布页不接收文字输入，`resizeToAvoidBottomInset: false` 合理（`lib/ui/home.dart:4184`）。
- AI 对话已处理键盘：`AnimatedPadding` + 按 `viewInsets` 限高 + 内部滚动（`lib/ui/pages/intent_sheet.dart:195-211`）；设置页是 `ListView`，输入框聚焦后系统会滚动到可见位置。
- 缺口：`_RenameDialog` 未包滚动（见 A2）；另需在最小支持的 iPhone 上实测横屏 + 键盘下的新建/重命名弹窗、设置页 AI 表单。

**建议**：修 `_RenameDialog` 滚动；真机在横屏与分屏宽度下过一遍输入流程；弹窗输入时不要被键盘盖住确认按钮。

**已落地（2026-12-25）**：`_RenameDialog` 已可滚动；`test/projects_page_test.dart` 验证 844×420 横屏 + 2.0× 字号下弹窗内容可滚动、空名称错误态无溢出。真机横屏 + 键盘逐项走查仍待做。

---

## 四、指南和安全区

### S1 · 浅色模式进入深色画布时，状态栏样式没有切换 [P1，代码已修复，真机确认待做]

**证据**

- 画布子树始终是深色黑板：`chalkTheme(Brightness.dark)`（`lib/ui/home.dart:4128`），页面底色 `ChalkColors.board`（`:4183`）；专注模式也是深色画布（`:4167-4168`）。
- 原生侧只按设置覆盖 `window.overrideUserInterfaceStyle`（`ios/Runner/AppDelegate.swift:35-45`）；全仓没有 `AnnotatedRegion<SystemUiOverlayStyle>`、`SystemChrome.setSystemUIOverlayStyle` 或 `statusBarBrightness`（grep 无命中）。
- 浅色外观下系统状态栏使用深色字形，压在近黑的绿板上（`#1B2620` 量级）会几乎不可读；设置/说明/项目页是浅底，又需要深色字形。

**建议**

- 在画布页（含专注模式）外套 `AnnotatedRegion<SystemUiOverlayStyle>`，值 `SystemUiOverlayStyle.light`（浅色图标）；列表页保持深色图标（浅色外观）或随外观切换。若原生导航栏接管状态栏样式，则在其宿主层按页面切换。
- 修复后在真机切换 浅色/深色 × 画布/设置/专注，四组状态栏图标都要清楚。

**已落地（2026-12-25）**：`lib/ui/home.dart` 在画布页按顶栏亮度套 `AnnotatedRegion<SystemUiOverlayStyle>`（「适配黑板」/ 深色外观 → light；「跟随外观」+ 浅色外观 → dark），专注模式固定 light；`test/canvas_top_bar_test.dart` 锁定三种组合。原生导航栏是否接管状态栏样式仍需真机确认。

**已达标（保留）**

- 画布：顶/底安全区 `_safeTop`/`_safeBottom`/`_topInset`/`_bottomInset`（`lib/ui/home.dart:2065-2075`）；状态条 `statusTop = top + 6`（顶栏下沿）；工具坞 `bottom: _safeBottom + 8`（`:4212`）；粉笔盒在工具坞上方 8pt（`:4255`）；专注把手 `bottom: _safeBottom + 10` 且 44pt 命中（`:4298-4310`）。
- 面板：`ChromeSheetSurface` 消费顶部安全区（`lib/ui/chrome/chrome_veneer.dart:323-336`）；AI 面板处理键盘 inset（`intent_sheet.dart:195-211`）。
- 没有内容贴边或被灵动岛/Home Indicator 遮挡的迹象。

---

## 五、触控目标、读屏与动效

### T1 · 触控目标小于 44pt [P1，已修复]

| 位置 | 当前命中区 | 证据 |
|---|---|---|
| 描摹面板「线条 / 素描」风格按钮 | 高 34pt | `lib/ui/pages/trace_sheet.dart:413-435`（`height: 34` 在 :422） |
| AI 对话「类型」分段 | 高 36pt | `lib/ui/pages/intent_sheet.dart:395-430`（`:409`） |
| AI 对话发送按钮 | 40×40pt | `lib/ui/pages/intent_sheet.dart:495-514`（`:502`） |
| AI 异常提示卡关闭 × | 40×40pt | `lib/ui/home.dart:4554-4563` |
| 粉笔编辑色板圆点 | 40×40pt（间距 6） | `lib/ui/pages/chalk_edit_sheet.dart:448-465` |

**做对的部分**：工具坞、导航栏按钮、面板关闭钮、焦点把手、强调色选择器都已 ≥44pt（例如 `settings_page.dart:644-684` 用 44pt 外框包 28pt 圆点；`compact_dock.dart` 每个按钮 44pt + Semantics）。

**建议**：保留视觉尺寸（28–36pt），外层命中区统一包到 `SizedBox(44×44)` 或 `ConstrainedBox(minWidth: 44, minHeight: 44)`；相邻项间距不足时放大命中区而不是缩按钮。给上面 5 处补 `Key` 级回归测试（点击边缘仍可触发）。

**已落地（2026-12-25）**：5 处命中区全部 ≥44pt——描摹「线条 / 素描」高度 44、AI 类型分段高度 44、AI 发送钮外框 44×44（视觉圆钮仍 40）、AI 异常卡关闭 44×44、粉笔编辑色板外框 44×44（圆点仍 40，视觉间距保持 6）；同时把 AI 对话建议 chips、涂鸦 chips 提到 44pt。`test/touch_targets_test.dart`、`test/chalk_presets_ui_test.dart`、`test/intent_flow_test.dart` 覆盖边缘点击与关闭。

### T2 · 读屏语义覆盖不均 [P2，已修复]

**证据**

- 全 `lib/ui` 只有 38 处 `Semantics(`，`home.dart` 只有 1 处（专注把手）；AI 异常卡关闭钮（`home.dart:4554`）、异常卡动作按钮（`:4588-4612`）、描摹面板文字按钮 `_textButton`（`trace_sheet.dart:561-576`）都没有 `Semantics(button: true, label: ...)`；部分按钮只是普通 `GestureDetector`，VoiceOver 只念文本不报「按钮」。
- Cupertino 兜底路径的导航栏动作没把 `ChromeBarAction.label` 传给读屏：`lib/ui/chrome/chrome_cupertino.dart:146-155` 仅画 `Icon`，没有 `semanticLabel`/`Tooltip`（原生 veneer 路径已用 `NativeBarButton(title: a.label)`，`chrome_veneer.dart:159-190`，iOS 真机没问题，web/兜底受影响）。
- `trace_sheet.dart:561-576` 文字按钮没有 `Semantics`，`intent_sheet` 类型分段没有把结果状态写进 label（只是按钮 + 选中）。

**建议**：统一给自绘可点元素加 `Semantics(button: true, selected: ...)` 和明确 label；图标按钮加 `semanticLabel`；Cupertino 兜底 `_action` 用 `Icon(..., semanticLabel: a.label)`；用 VoiceOver 真机过一遍「画布 → 更多 → 设置 → 使用说明 → 我的黑板 → AI 面板 → 描摹面板」。

**已落地（2026-12-25）**：AI 异常卡关闭钮与动作按钮补 `Semantics(button, label)`；AI 类型分段把「已选中 / 自动识别为某类型」写入读屏 label，并排除子文本重复朗读；AI 工作态中止、操作详情复制 / 关闭、各面板自绘按钮语义补齐；Cupertino 兜底导航动作加 `Icon(semanticLabel: a.label)`。`test/touch_targets_test.dart`、`test/intent_flow_test.dart`、`test/studio_shell_test.dart` 已加对应断言；VoiceOver 真机全流程走查仍待做。

### R1 · 未响应「减弱动态效果」 [P2]

**证据**：`MediaQuery.disableAnimationsOf` 只出现在实验页 `lib/ui/pages/visual_explanation_page.dart:60,140`（release 默认隐藏），首页与各面板的 `AnimatedSwitcher` / `FadeTransition` / `SlideTransition` / `AnimatedPadding` 未检查（例如 `lib/ui/home.dart:4256`、`lib/ui/pages/intent_sheet.dart:203`、`lib/ui/toast.dart:84-92`）。

**建议**：封装一个 `appMotionDuration(context, ms)`：开启「减弱动态效果」时返回 `Duration.zero` 或只保留淡入淡出；toast/工具坞粉笔盒/AI 面板过渡优先接入。

---

## 六、平台考量与提审前置（布局之外，但会挡住上线）

### P0-1 · 缺少隐私清单 `PrivacyInfo.xcprivacy` [P0，已修复]

**证据**

- 仓库 `ios/` 下没有任何 `*.xcprivacy` / `PrivacyInfo.xcprivacy`（find 无结果）。
- 依赖含 `shared_preferences`（UserDefaults，`pubspec.yaml:37`，版本固定 `shared_preferences_foundation: 2.5.0`，`:40`）、`path_provider`（`:27`）、`image_picker`（`:25`）；仓库里没有 Pods 产物可直接核对各 SDK 自带清单。
- 已有权限文案：相机/相册读写用途（`ios/Runner/Info.plist:5-10`）。

**为什么必须做**：App Store 要求申报 Required Reason API（UserDefaults 等）与数据收集/追踪声明；若 Xcode Archive 生成的 Privacy Report 有未申报项，提审会被退回。另外 `UserDefaults` 相关 API 必须在 `NSPrivacyAccessedAPITypes` 中给出 reason（常见为 `CA92.1`，仅访问 App 自身数据）。

**建议**

1. 在 Runner target 新建 `PrivacyInfo.xcprivacy`（并加入 Copy Bundle Resources），内容按实际填写：`NSPrivacyTracking=false`、`NSPrivacyTrackingDomains=[]`、`NSPrivacyCollectedDataTypes=[]`（当前无统计/广告 SDK、无开发者服务端；若后续加统计再补）、`NSPrivacyAccessedAPITypes` 至少核对 UserDefaults → `CA92.1`（若用到文件时间戳等再补对应 category）。
2. 用 Xcode Organizer 的 **Generate Privacy Report**（Archive 后右键）确认 Flutter / plugin 自带的清单是否覆盖其余 API。
3. 真正上架前再对照 App Privacy 问卷逐项核对：应用不内置统计 SDK；「当前板」模式会把板面截图/文字发往用户自己配置的 AI 端点，是否计为「收集」需按 Apple 对第三方处理与实时服务的定义结合实际行为确认（如果默认配置指向你方中转或以后加统计，需如实申报）。
4. **已落地（2026-12-25）**：新增 `ios/Runner/PrivacyInfo.xcprivacy` 并加入 Runner Copy Bundle Resources：`NSPrivacyTracking=false`、`NSPrivacyTrackingDomains=[]`、`NSPrivacyCollectedDataTypes=[]`、app 级 `NSPrivacyAccessedAPITypes` 声明 UserDefaults `CA92.1`（SDK 自带清单仍由 Privacy Report 合并核对）；`test/app_store_config_test.dart` 锁定。

### P1-1 · `ITSAppUsesNonExemptEncryption` 未声明 [P1，已修复]

**证据**：`ios/Runner/Info.plist` 原无此 key。

**建议**：确认只使用系统标准 HTTPS/TLS 后，在 `Info.plist` 增加 `<key>ITSAppUsesNonExemptEncryption</key><false/>`，免去每次上传构建在 App Store Connect 回答加密合规问题。若会自行实现非标准加密，按 Apple 要求走对应申报，不要盲目填 false。

**已落地（2026-12-25）**：`ios/Runner/Info.plist` 已加 `ITSAppUsesNonExemptEncryption = false`；`test/app_store_config_test.dart` 锁定。上传前仍按 Apple 出口合规说明确认。

### P2-1 · 发布配置与文案打磨 [P2]

- `CFBundleName` 仍是 `chalkboard_mvp`（`ios/Runner/Info.plist:23-24`）；`CFBundleDisplayName` 已是「粉笔黑板」。建议 `CFBundleName` 也改为「粉笔黑板」或 `Chalkboard`（避免部分系统界面/诊断信息露出工程名）。
- `CFBundleDevelopmentRegion = $(DEVELOPMENT_LANGUAGE)` + `developmentRegion = en`（`project.pbxproj:196`）；随 A3 改为 `zh-Hans`。
- 启动屏：`LaunchScreen.storyboard` 背景是黑板深绿，但 `LaunchImage` 三张图为空白（无可见图案），启动阶段只是一块纯深绿；可留到 v1.1 加一个极简粉笔笔触/字标，不是提审阻断项。
- 权限文案（`Info.plist:5-10`）只有一句功能描述，可补「只在本机处理、不会上传」——前提是先核实流程确实如此；措辞改成用户收益导向。
- AI 能力依赖用户自填端点与 Key：首次打开 AI 面板若 `modelReady=false`，只显示配置提示和「去设置」按钮（`lib/ui/pages/intent_sheet.dart:223-235`）。App Review 审核员若没有可用模型，会看不到核心卖点甚至判「功能不完整」。建议在 App Review Notes 说明配置方式，或给审核环境准备可用的演示模型；不要把真实生产 Key 塞进客户端。
- 已确认正确：`lab_flags.dart:5` 的 `kLabFeatures` 默认 false，`home.dart:649/660` 的实验/基准入口只在 `LAB` 或 `kIsWeb || kDebugMode` 露出；应用图标 15 个 PNG 覆盖 iPhone / iPad / App Store 全部声明槽位（`Contents.json` 19 条引用、15 个唯一文件，无缺失）且全部 RGB 无 alpha 通道（Pillow 检查）；iPhone + iPad 方向配置完整。

---

## 七、建议修复路线

| 批次 | 内容 | 预计 | 验收 |
|---|---|---|---|
| **第 0 批（提审前必做）** | **P0-1、P1-1、A3 已完成（2026-12-25）；S1 状态栏代码已修复（2026-12-25），真机确认待做** | 0.5–1 天 | Xcode Privacy Report 无未申报项；浅/深色首页状态栏清晰；Archive 通过 |
| **第 1 批（首屏观感）** | **已完成（2026-12-25）**：V1 色板（`accent` / `accentFill` / `onAccent`、三级灰/危险色达标）；A1 最小字号 + Dynamic Type 基础适配（关键面板 2.0× 回归）；V2 首次空板上手提示 | 1–2 天 | 对比度实算全部 ≥4.5；2.0× 面板无溢出；首次进入能看到上手指引；**真机最大辅助字号走查待做** |
| **第 2 批（信息架构与触控）** | **已完成（2026-12-25）**：V3 设置拆「高级 · AI 配置」与「开源许可与技术说明」子页 + 使用说明改写；T1 5 处 44pt 命中区；V4 `Pressable` 按压反馈 / 触感；T2 读屏语义；A2 680pt 阅读宽度（设置 / 说明 / 我的黑板 / AI 面板）；A4 重命名弹窗滚动 | 2–3 天 | 主设置四组；5 处 <44pt 全部修复；2.0× / 1024 宽布局与语义回归通过；**真机 VoiceOver / iPad 走查待做** |
| **第 3 批（打磨）** | R1 减弱动效；P2-1 配置与文案；启动屏品牌元素 | 0.5–1 天 | — |

## 八、提审前真机验收清单

- [ ] 浅色 / 深色 × 粉笔黄 / 系统蓝 / 墨绿 / 橙：首页、设置、使用说明、项目页、描摹面板、AI 面板逐页看对比度；默认强调色（粉笔黄）的浅色文字按钮清楚可读。
- [ ] 系统字号：标准 / 较大 / 最大辅助字号；重点看设置行、AI 对话（含键盘）、描摹面板、AI 工作/结果/异常卡，无截断、无溢出。
- [ ] 状态栏：浅色模式进画布 / 专注模式 / 设置 / 我的黑板，状态栏图标都清晰；深色模式同样过一遍。
- [ ] 横屏 + 键盘：新建/重命名黑板、设置页 AI 表单、AI 面板输入，确认按钮不被键盘挡住。
- [ ] iPad（若保留）：竖/横屏、分屏 1/3、Slide Over；设置/说明/项目列表行长合理；面板宽度与安全区正常。
- [ ] VoiceOver：画布工具坞、顶栏、更多菜单、设置控件、各面板关闭/选项/发送都能读出角色与名称。
- [ ] 减弱动态效果开启后，粉笔盒/面板/toast 不再有位移/缩放类动画。
- [ ] Xcode Organizer → Generate Privacy Report；Archive 上传 TestFlight 无隐私/加密警告。
- [ ] App Store Connect：主语言简体中文，隐私问卷与「AI 端点由用户填写、发送范围仅当前板截图/文字」的实际行为一致；审核备注写明 AI 配置方式。

---

## 附：数据与复算口径

- 对比度：WCAG 2.x 相对亮度公式实算（sRGB 线性化后按 0.2126R+0.7152G+0.0722B 计），四舍五入两位小数；只评估不透明色；半透明文字（如 `0xB8FFFFFF`）未计入表内。
- 字号统计：正则 `fontSize:\s*([0-9.]+)` 扫描 `lib/ui/**/*.dart`，共 134 处；分布：10(3)、10.5(1)、11(2)、11.5(7)、12(35)、12.5(8)、13(22)、13.5(13)、14(8)、14.5(3)、15(15)、16(4)、17(8)、18(1)、21(1)、22(1)、24(1)、28(1)。
- 本轮没有改动业务代码，也没有跑测试（纯审查文档）；以上代码行号对应基线 `764a0f5`。
