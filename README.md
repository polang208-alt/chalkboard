# 粉笔黑板 · 模式1+2+3（解耦架构版）

AI 黑板应用：灵感碰撞 / 草稿 / 演算。
- **模式1**：板组——多块黑板、双指快滑切换
- **模式2**：无限拼接黑板——平移 + 捏合缩放
- **模式3**：AI 实时参与——管线已通（Mock 传输），正式接模型时换 transport 即可

## 解耦架构（本次的核心设计）

```
lib/engine/stroke.dart           ┐
lib/engine/stroke_renderer.dart  ├ 核心层：世界坐标笔画模型 + 渲染纯函数
lib/engine/textures.dart         ┘ （谁都可以用，不依赖任何人）
lib/document/board_document.dart    事实源：笔画提交/撤销/空间查询/快照
lib/document/camera.dart            世界↔屏幕变换（只有模式2用）

lib/engine/board_engine.dart        模式1引擎 = 文档 + 恒等相机 + 全量烘焙位图
lib/infinite/*                      模式2引擎 = 文档 + 可动相机 + 分块缓存
lib/ai/ai_collaborator.dart         模式3 = "另一个执笔者"（transport 可换）
lib/ui/*                            壳：模式切换/工具栏/AI 状态（只做路由）
```

**四条耦合规则：**

1. **模式之间零感知**——`board_engine.dart` 与 `infinite/` 互不 import；
   切模式 = 壳层换 surface widget，两套指针状态机各自独立
2. **文档是唯一事实源，栅格只是缓存**——模式1全量烘焙、模式2分块缓存
   （256 世界单位一块、2 的幂分桶、LRU、每帧渲染预算+矢量兜底），
   都能随时从笔画列表重建
3. **AI 不 import 任何引擎/渲染代码**——它通过 `BoardDocument` 公共 API
   （与人类粉笔同一组 begin/extend/end）逐笔写入；实时动画、chunk 失效、
   烘焙全部自动发生。引擎不知道 AI 存在
4. **换 AI 模型 = 实现 `AiTransport`**（Mock 已验证整条管线；
   `HttpAiTransport` 是留好的桩，端点可配，零结构改动）

文档变更通过钩子（`onStrokeCommitted` 等）通知引擎层失效缓存——
文档不 import 引擎，依赖单向。

## 性能模型（手感地基，两模式共享）

- 活跃笔画：每帧矢量重绘（模式2为 1 次相机变换 + drawPath）
- 模式1抬笔：`PictureRecorder → toImageSync` 增量烘焙进整屏位图
- 模式2提交：相交 chunk 失效 → 下帧懒重建（每帧预算 2 块，超出矢量兜底，
  **性能下限 = 朴素矢量渲染**，稳态 = 纯 blit）
- 撤销/清空：全量重放（模式2为 chunk 全失效）
- 粉笔质感：实心底 + ImageShader 颗粒两遍；板擦 = `dstOut`（背景层独立）
- 笔迹几何：vendored [perfect-freehand-dart](https://github.com/steveruizok/perfect-freehand-dart)（MIT）

## 运行

```bash
flutter pub get
flutter run -d chrome        # 或 macos / ios
flutter test                 # 引擎/文档/相机/AI 机制单测
```

web 预览查询参数（自动化验收）：
- `?mode=infinite` 进入无限画布（预置三簇涂鸦 + 适配缩放）
- `?bench=1` / `?bench=2` 跑模式1/模式2渲染基准
- `?ai=1` 1.5 秒后自动触发 AI 圈注（Mock）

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
lib/ai/ai_collaborator.dart       模式3协议/传输/AI 协作者
lib/ui/…                           壳：home / chalk_tray / board_page / painter / bench
test/…                             engine / document / camera / ai / chunk 机制测试
```

## 已知边界（诚实清单）

- iOS 出包需 macOS（Codemagic / GH Actions macos runner）
- 缩放 >2× 后 chunk 位图上采样（粉笔颗粒随缩放变大——"实体粉笔"语义，
  暂不重铺纹理）；<0.15× 有 chunk 数保护
- AI 写入与用户执笔的并发互斥简化为"AI 等笔"（40ms 轮询）
- Mock 传输只做圈注演示；`HttpAiTransport` 留桩，正式轮接多模态模型
- 无持久化（`snapshot()` 口径已定，随时可接文件/后端）
- 双指翻板在 web 鼠标环境不可用（板码点代替）；无限模式 web 用滚轮缩放
