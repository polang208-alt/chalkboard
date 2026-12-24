# 粉笔黑板 · 模式1+2+3（解耦架构版）

AI 黑板应用：灵感碰撞 / 草稿 / 演算。
- **模式1**：板组——多块黑板、双指快滑切换
- **模式2**：无限拼接黑板——平移 + 捏合缩放
- **模式3**：AI 整板助理——右下角浮钮 → 粗稿整理 / 粗稿美化（真实多模态模型或离线演示）

## 交互（A · 工作室器物感）

画布是主角：默认只保留顶栏与一条 56pt 工具坞，创作时 chrome 约占 13%：

- 顶栏只保留三层：黑板柜 / 标题+板信息 / 更多。板号、缩放、模式收进标题 sheet。
- 底部工具坞：当前粉笔（点开粉笔盒）+ 毡面板擦 + 撤销 + 专注 + AI。
- 七支粉笔默认收起；点当前粉笔或工具坞左侧展开粉笔盒，选完自动收起，
  点画布空白也收起——不把创作节奏交给计时器。
- 「更多」收分享 / 照片描摹 / **画一张涂鸦** / 设置 / 渲染基准 / 清空当前板。
- AI 菜单从工具坞右侧向上弹出，点画布空白收起。
- **显式专注**：点工具坞的展开图标，隐藏顶栏与工具坞，只留底部一个小「专注」把手；
  点把手恢复。无计时器、不自动退出，创作节奏完全由用户掌握。
- 板号/缩放/模式与「适合画面」都在标题 sheet（「黑板与模式」）。
- web/桌面：无限画布滚轮缩放保留。

| 模式 | 书写 | 双指拖动 | 双指捏合 | 双指轻点 |
|---|---|---|---|---|
| 板组 | 单指 / Pencil | 切换黑板 | — | 无 |
| 无限画布 | 单指 / Pencil | 平移 | 缩放 | 无 |

- 导航（切板/平移/缩放）在任一指位移超过 ~12pt 后才**武装**，武装瞬间以当前位置为
  基线——**画布零跳动**；双指轻点期间画布完全不动（不满足轻点条件也不会误导航）
- 笔书写时手掌触摸全部忽略（手掌防误触）；首笔 <16px 时落第二指 → 弃笔转双指
- 板擦 = 矢量局部擦除（v0.7）+ **实时生效**（v0.9.12）：刷过之处的笔画按几何拆段——
  擦中间断成两截，整条被盖住才整条删（无黑色擦除痕）；**擦到哪消到哪，不必等抬笔**；
  整次手势仍合并为一次撤销（撤销一次性还原本次手势的全部拆分）
- 粉笔盒 = **用户预设粉笔**（颜色 × 粗细档位，1~12 支，可增删改，持久化在
  `chalk.presets.v2`；名字按「色系 + 深浅 + 档位」推导，如 `浅紫65`、`深红100`，
  改颜色/改档位名字必跟着变；也可填「备注名」覆盖）+ 刷子 + 📷 图片导入（选图→自动描摹
  为粉笔笔迹：**临摹**（骨架化）、**誊写**（OCR→笔画重写；汉字用 Make Me a Hanzi 笔顺，
  英文/数字/ASCII 标点用内嵌 Hershey 单线字形，不依赖系统字体）或**线稿**
  （照片 / 画作 → 线条（Canny 边缘检测）或素描（XDoG 手绘线条 + 网点明暗）；
  纯 Dart，原生端与 web 都能用）；面板里还有**自动**档：按图片内容在临摹 / 誊写 / 线稿里
  选一档并显示选择结果；
  iOS/Android 临摹默认应用内 ONNX 推理（离线，INT8 模型随包，
  flutter_onnxruntime 插件；端点可在设置自定义）；
  顶部菜单 = 项目 · 模式切换 · 撤销 ·
  清板 · 基准 · 设置（设置为 AI 配置 + 描摹服务 + 关于）
- **画一张涂鸦**（纯离线）：更多 → 输入一句中文（如「小猫」「房子」「山」）或点快捷词
  → 本地别名路由到 345 类 Quick Draw 手绘库 → 按**原始人类笔顺**逐笔写成粉笔笔画。
  数据随包 `assets/doodles/library.bin`（0.76MB / 4,140 样本 / CC BY 4.0），
  只解析 DQD1、不搬 Canvas2D 渲染器；粉尘/颗粒由现有 stroke_renderer 提供。
  每类保留严格评分 top12，抽样在这 12 张里做并跳过最近画过的（原精选样本若仍在 top12 会置顶），
  每次打开 sheet 换一批种子，seed 可复现；
  「画到当前板」是**追加**（不清空用户笔迹）；「换一张」只**替换刚画的那张**，
  不会叠成一团；整组算**一次撤销**，用户一落笔替换权即失效。
  全程零网络请求，也不调用模型。
- **让 AI 接过画笔**（AI 浮钮 → 说一句话）：一句话 → AI 看整板截图 →
  **先给目标再给动作**（goal-first 契约）→ 本地四只「手」落笔：
  文字走 `TextStrokes`（中英日韩 + 数学符号真实笔顺）、物体走 Quick Draw 人类笔顺、
  装饰与移动走既有 `StrokeLibrary` / `BoardTransform`。
  - 物体抽样**每次执行换一批**（同一句连发也不会拿到同一张），并与「画一张」共享
    「最近画过」表，两条路径互相避开。
  - 目标分类（封闭枚举）：`draw_object` / `write_text` / `continue_work` / `answer` /
    `emphasize` / `reorganize` / `correct` / `unclear`。
  - **一致性闸门**：goal 与 actions 类型必须匹配；读板类目标
    （续写/解答/纠错）**必须带 `readback`**（AI 把它读到的内容原文写出来，
    状态条展示）；`unclear` 不许带动作，改为反问一句。不自洽就**整份拒绝、不落笔**。
  - **坏计划不落本地**：JSON/goal 不对、校验不过 → 明说「无法执行（未落笔）」；
    只有**传输层失败**（网络/超时/HTTP）才算「AI 不可用」。
  - **兜底矩阵**：只有「画物体」有本地兜底（`DoodleScenePlanner`）；
    续写/解答/纠错/强调/整理/写字在 AI 不可用时**明说需要模型**，
    不许拿物体库顶替。
  - **受限循环**：读板类目标且模型指出了目标区域时，做**一次**局部放大重读
    （`BoardCapture.captureRegion`），修订不合法或失败则保留首版。
  - **感知层**：截图范围 = 允许落笔的区域（**同一个矩形**，坐标系统一）；
    随请求附**板面结构摘要**（`BoardObservation`：笔画聚类成簇，
    给出包围盒/笔数/作者/书写先后，坐标为截图像素坐标）；
    原生端还会跑一次**本地 OCR**，把识别行按位置归属到区域，作为
    `RegionAnnotation` 提示（只作提示、不作事实；未加载/超时/无文字时静默跳过，
    web 端没有本地 OCR）。
  - **消歧策略**：单轮消歧优先——除「读不清板面」外不许反问，
    模型选最可能理解、在 `understanding` 写明假设后直接画；
    `unclear` 只留给读不清的场景。
  **落笔前本地空位规划**（`IntentLayout`）：模型给的位置只是「想画在哪」，真正落笔前
  按已有笔迹包围盒（含 AI 上一轮的笔迹）把新内容推到空位，优先零重叠、同等条件离原位最近，
  放不下才缩小（1.0→0.8→0.62）；实在放不下**告警而不静默叠**。装饰与移动指向用户已有内容，
  不会被挪动。「画一张涂鸦」同样走这套避让。
  **一步交互**：填需求 → 交给 AI → **弹窗立刻关闭**，AI 自己看板面、规划、落笔，
  不再有「卡片 + 落笔」二次确认。过程与结果都在顶部状态条：规划中可点状态条取消、
  落笔中可点状态条停笔，写完显示 AI 自报的理解 + 逐条清单 + 做不到的地方
  （`warnings` 不静默丢）；整组登记为一次「撤销 AI 修改」。
  端点由用户在设置里自配（无默认端点）；**未配置时不发任何请求**，
  失败/超时**只落本地规则**（`DoodleScenePlanner`）并在卡片上明示「已改用本地规则」。
- 左下角 **AI 浮钮**（常驻）：单击弹菜单 → 粗稿整理 / 粗稿美化 / 说一句话；AI 改过板子后
  菜单里出现「撤销 AI 修改」（原子撤销这一轮全部移动 + 装饰）。
  **按住浮钮**兼手势助手（v0.7）：无限画布模式下，另一根手指拖画布 = 平移、
  再落一根手指可捏合缩放（按住期间画布触点不落笔）

## 导出分享（v0.9）

- 顶栏「更多」→ 分享（原生为系统 `UIActivityViewController`，web 走 Web Share API）：
  - **当前板 / 画布 PNG**（2048 长边，含 AI 笔画）
  - **透明背景 PNG**：去掉黑板底色，方便贴到文档/幻灯片；PNG 保留 alpha
  - **全部板**：多张 PNG 一次分享（空板自动跳过）
  - **PDF**：全部非空板合成一份，一板一页、零边距、页尺寸随内容比例
    （`pdf` 纯 Dart 合成，无原生依赖，web 同样可用）
  - **存入「照片」**（仅 iOS/Android，add-only 权限）
- 导出统一复用 `BoardThumb` 的渲染管线，所以誊写/描摹/AI 落笔与实际画面一致。

## AI 助理（v0.5）

- **粗稿整理**：识别内容块 → 归拢为分区、拉开不同主题间距、加分隔线
- **粗稿美化**：识别重点 → 框选 / 下划线 / 箭头连接，统一视觉强调
- 分工：模型只输出**区域级语义指令**（`move/box/underline/arrow/divide`），
  几何（分组判定、平移量、装饰笔画）全部由本地执行——框歪 10pt 无影响
  （v0.3 的手绘标记识别因真机失败率过高已移除）

## 真实 AI 配置（v0.4 起）

设置 → AI 配置：OpenAI 兼容 chat/completions 端点 + API Key + 多模态模型名，
保存后 AI 助理走真模型（请求附整板离屏截图 BoardCapture，模型以图片像素坐标
返回**变换指令 JSON**，解析后映射回世界坐标、本地执行几何）；未配置则离线演示。
web 端浏览器直连需端点支持 CORS（OpenRouter ✓ / SiliconFlow ✓ / DeepSeek ✓；
OpenAI 官方 ✗），配置存本设备（web = localStorage）。

## 解耦架构（本次的核心设计）

```
lib/engine/stroke.dart           ┐
lib/engine/stroke_renderer.dart  ├ 核心层：世界坐标笔画模型 + 渲染纯函数
lib/engine/textures.dart         ┘ （谁都可以用，不依赖任何人）
lib/document/board_document.dart    事实源：笔画提交/撤销/空间查询/快照
lib/document/camera.dart            世界↔屏幕变换（只有模式2用）

lib/engine/board_engine.dart        模式1引擎 = 文档 + 恒等相机 + 全量烘焙位图
lib/infinite/*                      模式2引擎 = 文档 + 可动相机 + 分块缓存
lib/ai/ai_collaborator.dart         模式3 = 整板任务协作者（transport 可换）
lib/ai/ai_task.dart                 任务定义 + 变换指令模型（模型↔本地契约）
lib/ai/board_transform.dart         指令执行：分组平移 + 装饰生成 + 原子撤销
lib/ai/stroke_library.dart          本地装饰笔画库（框/下划线/箭头/虚线）
lib/ui/*                            壳：顶栏/紧凑工具坞/按需粉笔盒/AI 菜单（只做路由）
```

**四条耦合规则：**

1. **模式之间零感知**——`board_engine.dart` 与 `infinite/` 互不 import；
   切模式 = 壳层换 surface widget，两套指针状态机各自独立
2. **文档是唯一事实源，栅格只是缓存**——模式1全量烘焙、模式2分块缓存
   （256 世界单位一块、2 的幂分桶、LRU、每帧渲染预算+矢量兜底），
   都能随时从笔画列表重建
3. **AI 不 import 任何引擎/渲染代码**——它通过 `BoardDocument` 公共 API
   批量变换/逐笔写入（与人类粉笔同一组 begin/extend/end）；实时动画、chunk
   失效、烘焙全部自动发生。引擎不知道 AI 存在
4. **换 AI 模型 = 实现 `AiTransport`**（Mock 已验证整条管线；
   `HttpAiTransport` 为 OpenAI 兼容实现，端点可配，零结构改动）

文档变更通过钩子（`onStrokeCommitted` 等）通知引擎层失效缓存——
文档不 import 引擎，依赖单向。

## 性能模型（手感地基，两模式共享）

- 重绘链路：`BoardPainter/Infinite*Painter` 直接 `repaint: engine`，
  pointer 事件只触发重绘，不再逐事件重建 widget/painter；
  粉笔 ImageShader 按颜色缓存（不再每帧新建）
- 活跃笔画：每帧矢量重绘（模式2为 1 次相机变换 + drawPath）
- 模式1抬笔：`PictureRecorder → toImageSync` 增量烘焙进整屏位图
- 模式2提交：相交 chunk 失效 → 下帧懒重建（每帧预算 2 块，超出矢量兜底，
  **性能下限 = 朴素矢量渲染**，稳态 = 纯 blit）
- 撤销/清空：全量重放（模式2为 chunk 全失效）
- 粉笔质感：实心底 + ImageShader 颗粒两遍；**矢量擦除**：板擦每前进一段就把命中的笔画
  就地拆段/删除，画布下一帧就看不到被擦的部分（不依赖任何混合模式——Impeller 对离屏
  位图 dstOut 的支持有缺陷，会画出黑块，v0.2.0 真机翻车点，v0.2.1 修复）；
  模式1 把一帧内的多次拆段合并成一次全量重放（帧末 post-frame），模式2 只失效相交 chunk；
  撤销擦除 = 恢复被删笔画（操作栈 LIFO，整次手势一个单元）
- 启动：会话恢复排在首帧之后（首帧不读盘、不 JSON 解码）；恢复前落的
  笔迹照常合并，不会被磁盘记录覆盖
- OCR 预热：只在 AI 输入框打开且弹窗动画结束后触发，不占首帧；
  打开设置/画布不会加载 OCR 模型
- 缩略图：保存后延迟 350ms，用户正在落笔时跳过，避免书写中途抢 GPU
- 笔迹几何：vendored [perfect-freehand-dart](https://github.com/steveruizok/perfect-freehand-dart)（MIT）

## 运行

```bash
flutter pub get
flutter run -d chrome        # 或 macos / ios
flutter test                 # 引擎/文档/相机/AI 机制单测
```

web 预览查询参数（自动化验收）：
- `?settings=1` 直达设置页（AI 配置表单）
- `?tracesheet=/testimg/testimg.jpg` 打开描摹任务 sheet（只预览，不写入）
- `?mode=infinite` 进入无限画布（预置三簇涂鸦 + 适配缩放）
- `?bench=1` / `?bench=2` 跑模式1/模式2渲染基准
- `?ai=1` 自动跑一次「粗稿整理」（未配置真实 AI 时为 Mock）

## 文件地图

```
lib/engine/freehand/       vendored perfect-freehand（MIT，见 LICENSE.md）
lib/engine/stroke.dart     笔画数据模型
lib/engine/textures.dart   粉笔颗粒/背景噪点纹理
lib/engine/stroke_renderer.dart  渲染纯函数（所有路径共用）
lib/engine/board_engine.dart     模式1：视口 + 全量烘焙位图
lib/document/board_document.dart 事实源：笔画/空间网格/快照/钩子
lib/document/camera.dart          世界↔屏幕相机
lib/infinite/chunk_cache.dart     分块栅格缓存（LRU/预算/失效）
lib/infinite/infinite_engine.dart 模式2引擎（编辑转发+缓存失效）
lib/infinite/infinite_view.dart   模式2视图（手势机+双 painter）
lib/ai/ai_collaborator.dart       模式3协议/传输接口/AI 协作者
lib/ai/ai_task.dart               两类任务定义 + 变换指令数据模型
lib/ai/board_transform.dart       指令→几何执行 + AI 编辑撤销记录
lib/ai/stroke_library.dart        本地装饰笔画库（框/下划线/箭头/虚线）
lib/ai/ai_config.dart             真实 AI 配置（端点/密钥/模型，本机持久化）
lib/ai/board_capture.dart         黑板离屏截图（AI 的“眼睛”，防自指）
lib/ai/http_ai_transport.dart     OpenAI 兼容真实通道（纯函数可测）
lib/ui/chalk_theme.dart            A 方案色板（单一真源）
lib/ui/chalk_presets.dart          粉笔预设模型 / 档位映射 / 命名推导 / 持久化与 v1 迁移
lib/ui/studio_mode.dart            模式枚举
lib/ui/compact_dock.dart           紧凑工具坞（当前粉笔 / 板擦 / 撤销 / 专注 / AI）
lib/ui/chalk_tray.dart             按需粉笔盒（用户预设粉笔，选完收起；长按编辑 / ＋新增）
lib/ui/pages/board_sheet.dart      「板与模式」sheet（板导航 / 模式 / 适合画面）
lib/ui/pages/chalk_edit_sheet.dart 粉笔编辑 sheet（自绘调色板 + HSL / 粗细 / 改名 / 删除）
lib/ui/pages/trace_sheet.dart      照片描摹 sheet（自动/临摹/誊写/线稿 · 线稿风格 · 预览 · 放到当前板）
lib/ui/pages/doodle_sheet.dart     「画一张」输入 sheet（本地类别路由 / 换一张）
lib/draw/doodle_library.dart       DQD1 紧凑库解析（按需单样本）
lib/draw/doodle_router.dart        中文别名 → 类别 + 可复现 seed
lib/draw/doodle_player.dart        样本 → AiStrokeSpec（taper 压感 / 镜像 / 微旋转）
lib/draw/doodle_scene.dart         本地场景规划（一句 → 多元素 + 槽位，AI 兜底）
lib/ai/intent_plan.dart            意图计划契约（write/draw/装饰/移动）+ 归一化告警
lib/ai/intent_transport.dart       意图通道（可取消；失败只落本地，不重试远程）
lib/ai/intent_executor.dart        意图执行器：语义动作 → 本地四只手
lib/ai/intent_layout.dart          落笔前空位规划（避开用户笔迹与上一轮 AI 笔迹）
lib/trace/math_strokes.dart        数学符号单线字形（× ÷ √ ² ³ ≤ ≥ ≠ ≈ ± π ∑ ∫ ∞ ° ％）
lib/trace/math_layout.dart         数学式二维排版（LaTeX 子集：\frac/^/_/\sqrt，盒模型）
lib/ai/board_observation.dart      板面观察：截图 + 笔画簇结构摘要
lib/ui/pages/intent_sheet.dart     「说一句话」输入 / 清单卡片 / 落笔确认
lib/trace/latin_extended.dart      重音/特殊拉丁字母（NFD 分解 + 手绘记号）
lib/trace/japanese_*.dart          假名/常用汉字笔顺（Hershey + KanjiVG）
lib/trace/hangul_*.dart            韩文音节笔顺（hangul-writer）
lib/trace/ocr_language.dart        誊写 OCR 语言偏好
lib/trace/sketch_edges.dart         线稿掩码（Canny 线条 / XDoG 手绘线条）、网点明暗、双边去噪、纸上墨线判定、文字框剔除
lib/trace/sketch_pipeline.dart      线稿管线：下采样 → 掩码（去噪 + 剪碎边 + 剔文字框）→ 骨架化 → 粉笔笔画（线条 / 素描）+ 文字框原位重写（图文混排）
lib/trace/trace_route.dart          描摹分流：档位 + 是否线稿图 + 是否 web → 管线（线稿档一律走线稿管线）
lib/trace/trace_guess.dart          自动档判定规则（纯函数）：照片画作→线稿；像线稿的图按 OCR 文字够不够 → 誊写 / 临摹
lib/ui/pages/projects_page.dart    项目柜（双列缩略图 / 底部新建 / 回收站）
lib/ui/pages/settings_page.dart    设置（描摹 / 笔宽 / AI）
lib/ui/…                           壳：home / board_page / painter / bench
test/…                             engine / document / camera / ai / chunk / 项目柜与紧凑工具坞测试
lib/trace/…                        v0.6 图片描摹：SVG path 解析 → 粉笔笔画 + VTracer WASM 桥
web/vtracer/…                      VTracer 1.0 WASM 产物（426KB，MIT）
web/vtracer_glue.js                wasm 加载胶水（window.vtracerVectorize / vtracerReady）
```

## web demo 部署（shumu）

```bash
ssh 后运行: /data/home/bin/deploy-demo.sh
```
⚠️ 构建会生成 0 字节 flutter_service_worker.js **覆盖 web/ 的自毁 SW**——
部署脚本末尾会重新拷贝并校验（自毁 SW 是旧缓存用户的逃逸通道，勿删此步）。

## v0.6 图片即时描摹（VTracer WASM）

粉笔盒 photo 图标 → 选图 → 本地 WASM 描摹（毫秒~秒级，零服务器）→ 色块轮廓
逐笔写成粉笔笔画。参数：poster 预设 + spline + simplify 1.2 + max_colors 5。
自动化验收：`?traceimg=testimg/testimg.jpg`、`?qa_text=你好|Hello`（文本直接走字形管线；
serve_web.py 把 `/testimg/` 前缀映射到 `test/web_images/`，不随构建打包）。
引擎：visioncortex/vtracer 1.0（MIT），自建包装 crate `vtracer-web`
（RGBA + JSON 参数 → SVG），wasm-pack web target 编译。

## 线稿：照片 / 画作 → 线条 / 素描（纯 Dart）

描摹面板第三档「线稿」，下设两档风格（面板里切换，设置里改默认，记在 `trace.sketch_style`）。
两档共用同一条管线 `sketchStrokes`（`lib/trace/sketch_pipeline.dart`）：原图先下采样到 768 以内
→ 掩码 → `SkeletonTrace.trace`（`inkMask`）骨架化、追踪成中心线笔画；统一白粉笔，按整幅图
等比映射（保留构图），不删长直线（地平线、边框是画面本身）。线稿档一律走这条管线
（`trace_route.dart` 的 `routeTrace`），不再因为「原图像线稿」退回骨架化——此前那条捷径会让
临摹 / 线条 / 素描三个档位的预览一模一样、笔画数也相同。

- **线条**：`sketchEdgeMask` 做 Canny 边缘检测（灰度 → 可分离高斯模糊 → Sobel 梯度 →
  非极大值抑制 → Otsu + 下限的滞后阈值）。照片直接做梯度会满屏毛发、布纹的碎线，所以先
  `bilateralSmooth` 双边滤波（保边、压纹理），再 `dropSmallMaskComponents` 剪掉面积不到整图
  0.03% 的孤立碎边（实测：猫照 451×300 从 179 笔降到 68 笔，房子+车 512×512 从 325 笔降到
  98 笔，湖景 325 → 82 笔）。原图本来就是纸上墨线（`looksInkLines`：纸底亮、墨迹暗且细）时
  不做 Canny——每条墨线会被描成两条空心边——改用 `inkLineMask`（Otsu 墨迹）直接骨架化成
  一条条中心线。
- **素描**：`xdogLineMask`（XDoG，Winnemöller 等 2012：D = G(σ) − τ·G(kσ) + 软阈值；τ = 1、
  ε 为负，只在边缘暗侧出线，粗而连贯的手绘线条；σ = 2.0，同样先去噪、剪碎边）叠加
  `screentoneDots` 网点明暗（45° 旋转方格、间距 10，半径 r = period·√(t/π)，越暗网点越大；
  没有任何邻点的孤点不出）。

![线稿两档对比：左原图，中线条，右素描](docs/sketch_styles.png)

上图由 `test/sketch_compare_tool_test.dart` 生成（合成场景，无外部图片）：
`SKETCH_COMPARE=1 flutter test test/sketch_compare_tool_test.dart`，可用 `SKETCH_COMPARE_IN` /
`SKETCH_COMPARE_OUT` 换图。真实照片上的表现：线条档轮廓清楚、碎线少；素描档偏「网点版画」，
网点跟着暗部铺，笔画数明显更多（实测 451–512px 的照片约 1000–1700 笔，一个网点一笔）。
参数（sigma / 阈值 / 网点间距与上限 / 去噪强度）暂不开放给用户。
彩色照片与油画在原生端也能导入——此前这类图只能走 web 专属的 VTracer 色块描边。

### 图文照片：剔除 OCR 文字框

杂志页、海报、带图笔记这类照片里，文字在「线条」档会被描成碎线、在「素描」档糊成网点。
线稿档现在会先跑本地 OCR（`LocalOcr`，仅原生端；web 不擅自发远程请求），把文字框
换算到下采样坐标、向外放宽一点（短边 1%，至少 2px），再从掩码里清零（`maskOutRects`，
被框切断留下的碎段按原门槛再剪一次）、网点只留框外格点（`screentoneDots(exclude:)`）。
文字区不再描线、也不再铺网点；认出的文字够不够誊写决定文字区的去向：够 → 下一节「图文混排」
原位重写，不够（零散标注、未支持文字）→ 留白。原图本来就是墨线（手写、线稿照片、板书）
时文字就是画面本身，不剔除、也不为此跑 OCR（`_traceSketch`：`looksLikeLineArt || looksInkLines`
为真就跳过）。自动档判定时已经跑过的 OCR 结果会复用给线稿档，不重复识别。

![图文页剔除文字框前后：第一行 原图（红框为 OCR 文字框）| 线条·剔除前 | 线条·剔除后；第二行 原图 | 素描·剔除前 | 素描·剔除后](docs/sketch_text_exclude.png)

上图用 `ocr-trace-demo` 样张（AI 生成的杂志页 + ppocrv6 的 28 个文字框）经对比工具生成：
`SKETCH_COMPARE=1 SKETCH_COMPARE_IN=page.jpg SKETCH_COMPARE_TEXT=ocr.json SKETCH_COMPARE_OUT=out.png flutter test test/sketch_compare_tool_test.dart`
（`SKETCH_COMPARE_TEXT` 接受 ppocrv6 的 ocr.json 或 `[[x0,y0,x1,y1],…]`）。同一张图：
线条 40 → 23 笔、素描 1477 → 1340 笔，标题与正文的碎线 / 网点消失，页边、照片框、照片区还在。
代价：照片类图片进线稿档会先跑一遍本地 OCR（耗时随设备，样张 PC 上 ppocrv6 约 0.9s）。

### 图文混排：文字框走誊写，图片区走线条 / 素描

线稿档的 OCR 认出文字行（不再要求过誊写档的 4 字门槛——原位重写不重排，「NEW」这样的
短词也该写成粉笔字），且至少一行写出了字时，结果标为「图文混排 · 线条 / 素描」：

- **文字框**：`sketchTextStrokes` 把每行文字按与骨架 / 网点完全相同的整图等比映射换算成
  世界坐标，交给 `TextStrokes.layoutInBoxes` 原位写进自己的框：先按框高排一遍量出这行
  墨迹的包围盒，再整体**等比**缩放到墨迹高约框高 88%（上下各留 6% 防邻行粘连，且不超过
  框宽，字形不变形）；高度受限的宽框（木块上的 NEW）把剩余宽度平均加到字间距上，整行
  从框左边铺到框右边——位置与大小才和原图对得上（旧实现左对齐、不补字距，Hershey 字形
  又窄，NEW 会缩在左边一小块）。笔宽跟最终字格走（`cell × 0.055`，0.5–2.4）。字形与誊写
  共用 `TextStrokes.charSpecs`（汉字笔顺 medians、ASCII Hershey、标点自绘、假名 / 韩文）；
  个别未收录字符跳过并记录，整行画不出来、一半以上画不出来或与已写行重叠时整行留白。
- **OCR 框合并**：同一行被 OCR 拆开 / 重叠识别的框先经 `mergeOcrLines` 合并——同行按
  左边界排序，重叠部分去掉重复字符；对不上重复字但后框伸出了已合并框的当相邻字拼上
  （木块上的 N / E / EW 或 N / E / W → 一行「NEW」），否则会在同一位置叠写两遍字。
- **图片区**：照旧 `sketchStrokes`——文字框从掩码和网点里剔掉，其余走线条（Canny）或
  素描（XDoG + 网点）。

不重排、不放大字号：文字留在原图的位置与大小（整页缩到手机屏宽后正文很小，放大画布可读）。
普通誊写档（整页重排成板书字号）不受影响；一行都写不出来时仍是上一节的「只剔除留白」。

誊写档也放行「醒目的短文字」（`TranscribeGate.allowsOcr`：行高 ≥ 图高 8%、置信度 ≥ 0.8、
至少 1 个可誊写字且未支持 ≤2）——木块上的「NEW」不再因为只有 3 个字母就退回临摹；
工程图上的小标注（R10、PCB）字号小，仍不改写。重排后的文字块包围盒内不再叠画涂鸦，
框外涂鸦照旧临摹（否则报纸堆上的 NEW 会被报纸线条穿过）。

![图文混排对比：第一行 原图（红框）| 线条·剔除前 | 线条·仅剔除 | 线条·图文混排；第二行 原图 | 素描·剔除前 | 素描·仅剔除 | 素描·图文混排](docs/sketch_mixed.png)

同一张样张加 `SKETCH_COMPARE_MIXED=1` 生成（命令同上，`SKETCH_COMPARE_OUT=docs/sketch_mixed.png`）。
实测：线条 23 → 3177 笔、素描 1340 → 4494 笔（多出的 3154 笔/档是 28 行文字的誊写笔画：
标题、正文、底部期号均在原红框位置；页边、照片框、照片区与「仅剔除」一列一致）。

## 描摹自动档（规则版）

设置里「描摹方式」选**自动**（新装默认；也可在面板里点「自动」）。进面板时先判定、再按判定
结果生成，面板说明行显示「已自动选为「…」」（线稿档还会写线条 / 素描），随时可点其他档位手动改：

- 不像线稿（照片 / 画作 / 彩色图），或只是被 `looksLikeLineArt` 宽松阈值扫到的灰度照片
  （报纸堆、木块字这类，既不是纸上墨线也不是深底板书；`autoSketchFirst`）→ **线稿**
  （判定不跑 OCR；生成线稿时原生端会跑一次本地 OCR：认出文字行 → 图文混排，一行都
  写不出 → 只剔除文字框留白）；
- 真正的纸上墨线（`looksInkLines`）或深底板书照（`isDarkBoardPhoto`）→ 本地 OCR
  （`LocalOcr`，PP-OCRv6 small det+rec，离线）：`TranscribeGate.allowsOcr` 认出够誊写的
  文字（≥4 个可誊写字，或行高 ≥ 图高 8%、置信 ≥ 0.8 的醒目短文字如 NEW）→ **誊写**，
  否则 → **临摹**；OCR 不可用 / 失败 → 临摹；
- web 端没有本地 OCR（不擅自发起远程 OCR）：像线稿时判临摹。

判定规则是纯函数 `guessTraceMode`（`lib/trace/trace_guess.dart`）；图片特征与 OCR 在主 app 里算
（`_guessTraceMode`），判成誊写时这份 OCR 结果直接给紧接着的生成复用，不跑两遍。原生面板经
`trace.guess` 取判定结果（payload 的 `auto` 决定打开时是否停在自动档）。

## 已知边界（诚实清单）

- iOS 出包需 macOS（Codemagic / GH Actions macos runner）
- 缩放 >2× 后 chunk 位图上采样（粉笔颗粒随缩放变大——"实体粉笔"语义，
  暂不重铺纹理）；<0.15× 有 chunk 数保护
- AI 写入与用户执笔的并发互斥简化为"AI 等笔"（40ms 轮询，最多等 8 秒）
- 真实 AI 通道 `HttpAiTransport` 已实现：截图 → chat/completions → 变换指令
  JSON（区域级坐标，容错解析；不接受图片的端点自动退化为纯文本请求）
- 整理/美化的"分组判定"按区域交集 ≥55% 认领笔画；内容严重重叠时可能漏分组
- 本机持久化已实现（项目柜 / 回收站 / 自动保存）；没有云同步，也不会上传内容。
- 双指翻板在 web 鼠标环境不可用；滚轮缩放保留（工具坞常驻，粉笔盒按需展开）
- 模式是项目级数据：新建时二选一，切换会写入当前项目；旧记录没有 mode 时沿用全局偏好。
  模式切换不转换笔迹，两种模式各自保存画面。
- 誊写语言：中文（Make Me a Hanzi 笔顺）、英文/数字/标点（Hershey 单线 +
  重音分解合成）、日文（Hershey 单线假名 + KanjiVG 常用汉字笔顺）、
  韩文（hangul-writer Jamo medians + 11172 音节组合）。
  设置页可切换 OCR 语言：默认模型覆盖中/英/日，韩文用随包 PP-OCRv5 韩文模型。
  西里尔、阿拉伯、印地、泰文尚未支持，检测到会跳过并记录（不伪造）。
- 涂鸦仅移植了实验的「数据 + 回放」，没有移植 WebView / `serve.py` /
  environment/primitives / 视觉复查；多物体场景走 AI 意图通道（每个物体一条
  draw 动作 + 场景排版约束），AI 不可用时落本地网格规划；默认不联网。
- 数学：符号字形 + **二维排版**（`$...$` 内支持 `\frac{}{}`、`^{}`、`_{}`、
  `\sqrt{}`、`\sqrt[n]{}` 与符号宏），与普通文本按基线混排；
  **竖式**支持 `\vadd{}{}` / `\vsub{}{}` / `\vmul{}{}` / `\vdiv{}{}`
  （非负整数：右对齐、自动算分积/余数，横线与长除法的厂字括号由排版层绘制）；
  **坐标系** `\axes{xmin}{xmax}{ymin}{ymax}`（必须含 0；整数刻度，范围 ≤12 才标数字）；
  **几何图** `\circle{r}`、`\triangle{a}{b}`（直角三角形，带直角记号）、`\square{s}`。
  子集之外的宏会**降级为普通文本并告警**。仍不支持：竖式小数、坐标点/函数曲线、
  带标注的任意三角形/角。
- **擦除轨迹只在本次会话有效**：文档保留最近 32 次擦除手势（不写磁盘，撤销擦除会同步移除），
  AI 观察摘要单列「已擦除区域」并提示不要主动复原；重启后板面就是最终的干净状态。
- **板擦手势进行中不落盘**：实时擦除期间文档正被改写，而替换事件要等抬笔才产生，
  中途存盘会让「快照 + journal」错位，所以自动保存推迟到抬笔之后；
  代价是擦到一半被系统杀掉时，这段擦除不会保存。
- **粉笔预设的边界**：1~12 支；粗细是 1-100 的档位（步长 5，几何映射到 2~24 画布单位，
  5 号最细、100 号最粗）；备注名 ≤12 字。名字默认**推导不存储**：色系（红 橙 黄 黄绿 绿 青 蓝 紫
  品红 + 白/灰/黑 + 粉）+ 深浅（浅/无/深/暗）+ 档位；粉笔盒短标签只显示「色系单字 + 档位」。
  旧 `chalk.presets.v1` 会在首次启动时迁移：size 吸附成档位，旧自动名（默认中文名与 `#RRGGBB`）
  丢弃改用推导名，用户自己起的名字保留为备注名。还没有拖拽重排与导入/导出预设。
- 结构摘要只看**包围盒**：簇是「外接矩形相交」的粗聚类，一个字被拆成两簇、
  或两个字被并成一簇都可能发生。
- 拉丁/假名以字体单线字形为骨架：多元笔画按手写习惯重排（i/j 先竖后点、
  7/T 先横、a/d 先圈后竖），**单线字形仍保持字形方向**，不是逐笔的教学笔顺；
  中文（Make Me a Hanzi）与日文汉字（KanjiVG）使用有来源的书写笔顺，
  韩文使用 hangul-writer 的标准笔顺中心线。
