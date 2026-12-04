# 粉笔黑板 · 模式1+2+3（解耦架构版）

AI 黑板应用：灵感碰撞 / 草稿 / 演算。
- **模式1**：板组——多块黑板、双指快滑切换
- **模式2**：无限拼接黑板——平移 + 捏合缩放
- **模式3**：AI 整板助理——右下角浮钮 → 粗稿整理 / 粗稿美化（真实多模态模型或离线演示）

## 交互（v0.2）

工具浮层（顶部菜单栏 + 粉笔盒）**初始不可见**：

- **双指轻点**呼出/隐藏：两指同落（间隔 ≤150ms）· 每指位移 <10pt · 快速抬起（≤300ms）
- 5 秒无操作 → ~260ms 淡出；任何指针活动（书写 / 点工具按钮 / 导航）都会推迟淡出
- web/桌面：**右键** 呼出/隐藏；`?ui=1` 强制呼出（自动化验收用）

| 模式 | 书写 | 双指拖动 | 双指捏合 | 双指轻点 |
|---|---|---|---|---|
| 板组 | 单指 / Pencil | 切换黑板 | — | 呼出工具 |
| 无限画布 | 单指 / Pencil | 平移 | 缩放 | 呼出工具 |

- 导航（切板/平移/缩放）在任一指位移超过 ~12pt 后才**武装**，武装瞬间以当前位置为
  基线——**画布零跳动**；双指轻点期间画布完全不动（不满足轻点条件也不会误导航）
- 笔书写时手掌触摸全部忽略（手掌防误触）；首笔 <16px 时落第二指 → 弃笔转双指
- 板擦 = 矢量局部擦除（v0.7）：刷过之处的笔画按几何拆段——擦中间断成两截，
  整条被盖住才整条删（无黑色擦除痕）；撤销一次性还原本次手势的全部拆分
- 粉笔盒 = 7 支预设粉笔（颜色 × 粗细）+ 刷子 + 📷 图片导入（选图→自动描摹
  为粉笔笔迹：**临摹**（骨架化）或**誊写**（OCR→板书笔顺重写，无字体依赖）；
  iOS/Android 临摹默认应用内 ONNX 推理（离线，INT8 模型随包，
  flutter_onnxruntime 插件；端点可在设置自定义）；
  顶部菜单 = 项目 · 模式切换 · 撤销 ·
  清板 · 基准 · 设置（设置为 AI 配置 + 描摹服务 + 关于）
- 左下角 **AI 浮钮**（常驻）：单击弹菜单 → 粗稿整理 / 粗稿美化；AI 改过板子后
  菜单里出现「撤销 AI 修改」（原子撤销这一轮全部移动 + 装饰）。
  **按住浮钮**兼手势助手（v0.7）：无限画布模式下，另一根手指拖画布 = 平移、
  再落一根手指可捏合缩放（按住期间画布触点不落笔）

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
lib/ui/*                            壳：模式切换/工具栏/AI 助理浮钮（只做路由）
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

- 活跃笔画：每帧矢量重绘（模式2为 1 次相机变换 + drawPath）
- 模式1抬笔：`PictureRecorder → toImageSync` 增量烘焙进整屏位图
- 模式2提交：相交 chunk 失效 → 下帧懒重建（每帧预算 2 块，超出矢量兜底，
  **性能下限 = 朴素矢量渲染**，稳态 = 纯 blit）
- 撤销/清空：全量重放（模式2为 chunk 全失效）
- 粉笔质感：实心底 + ImageShader 颗粒两遍；**矢量擦除**：板擦抬起时删除整条被碰到的
  笔画（不依赖任何混合模式——Impeller 对离屏位图 dstOut 的支持有缺陷，会画出黑块，
  v0.2.0 真机翻车点，v0.2.1 修复）；撤销擦除 = 恢复被删笔画（操作栈 LIFO）
- 笔迹几何：vendored [perfect-freehand-dart](https://github.com/steveruizok/perfect-freehand-dart)（MIT）

## 运行

```bash
flutter pub get
flutter run -d chrome        # 或 macos / ios
flutter test                 # 引擎/文档/相机/AI 机制单测
```

web 预览查询参数（自动化验收）：
- `?ui=1` 强制呼出工具浮层
- `?settings=1` 直达设置页（AI 配置表单）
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
lib/ui/studio_mode.dart           模式枚举
lib/ui/overlay_controller.dart    工具浮层可见性（5 秒无操作淡出）
lib/ui/top_bar.dart               顶部菜单栏
lib/ui/chalk_tray.dart            粉笔盒（7 预设 + 刷子）
lib/ui/pages/…                    项目列表 / 设置（占位页）
lib/ui/…                          壳：home / board_page / painter / bench
test/…                             engine / document / camera / ai / chunk / overlay 测试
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
自动化验收：`?traceimg=testimg/testimg.jpg`（同源图直接走管线；
serve_web.py 把 `/testimg/` 前缀映射到 `test/web_images/`，不随构建打包）。
引擎：visioncortex/vtracer 1.0（MIT），自建包装 crate `vtracer-web`
（RGBA + JSON 参数 → SVG），wasm-pack web target 编译。

## 已知边界（诚实清单）

- iOS 出包需 macOS（Codemagic / GH Actions macos runner）
- 缩放 >2× 后 chunk 位图上采样（粉笔颗粒随缩放变大——"实体粉笔"语义，
  暂不重铺纹理）；<0.15× 有 chunk 数保护
- AI 写入与用户执笔的并发互斥简化为"AI 等笔"（40ms 轮询，最多等 8 秒）
- 真实 AI 通道 `HttpAiTransport` 已实现：截图 → chat/completions → 变换指令
  JSON（区域级坐标，容错解析；不接受图片的端点自动退化为纯文本请求）
- 整理/美化的"分组判定"按区域交集 ≥55% 认领笔画；内容严重重叠时可能漏分组
- 无持久化（`snapshot()` 口径已定，随时可接文件/后端）；项目/设置为占位页
- 双指翻板在 web 鼠标环境不可用（右键呼出工具 + 滚轮缩放代替）
