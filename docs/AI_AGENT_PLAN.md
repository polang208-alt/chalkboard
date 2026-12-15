# AI 画板升级设计稿：SVG 绘画 · 视图/板组动作 · 有界 agent 循环

> 状态：设计稿（未实现） · 2026-12-15
> 范围：`lib/ai/*`、`lib/ui/home.dart` 意图链路；复用 `lib/trace/svg_path.dart`、`svg_to_strokes.dart`
> 原则：模型只给语义与矢量，几何/笔画/校验全部本地执行；不引入第三方 agent 框架，不依赖 function calling。

## 1. 背景与目标

模型的手绘能力已经能画黑板报级内容，而 Quick Draw 是猜词游戏的速写，数据上限低（线少、断、比例随意），平均质量差。当前 AI 模块还有三处天花板：

1. **画物体**只能走 Quick Draw 的 345 类简笔画；
2. **视野只有一块板、一个可见矩形**，不能切板、不能调整视图（无限画布缩放/平移）；
3. **一次性计划**：不能执行一步、看结果、再决定下一步。

目标：

| # | 目标 | 交付 |
|---|---|---|
| G1 | AI 画物体改为「模型出 SVG path → 本地粉笔化」 | `draw_svg` 动作 + 评测 |
| G2 | Quick Draw 降级为离线兜底（AI 不可用 /「画一张涂鸦」） | 主路径不再调用 |
| G3 | 给 AI 画板信息与视图/板组操作 | `ProjectObservation` + 4 个意图级动作 |
| G4 | 单轮 pipeline 升级为有界 agent 循环 | 循环控制器 + 每步结果回传 + 预算 |

非目标：不做无限自主；破坏性动作（清空、删板、删项目、改设置）永不进入动作集；不改渲染与手势；不依赖端点是否支持 tool calling。

## 2. 现状（依据）

```
_planIntent(text, enhance)                        home.dart
  ├─ BoardObservation.build(doc, area, image)     单板：截图 + 簇 + BoardSnapshot + OCR 标注
  ├─ HttpIntentTransport.planFor(IntentRequest)   45s 超时；格式重试 1 次；放大重读 1 次
  ├─ validateIntentPlan + _checkReadback          一致性闸门 + readback/OCR 交叉验证
  ├─ _avoidExisting → IntentLayout.placeAll       空位避让（write/draw）
  └─ IntentExecutor.resolve                        write→TextStrokes；draw→DoodlePlayer；
                                                   move/box/underline/arrow/divide→BoardTransform
_commitIntent(outcome)                             beginBatch → 移动 → 装饰 → 逐笔写入 → endBatch
```

- 记忆：`IntentHistory`（最近 3 轮，`intent_history.dart`）。
- 视图状态在壳层：板组 `_page`/`PageView`、无限画布 `_infinite.camera`（`panBy`/`zoomAt`/`scale`/`visibleWorld`）。
- 约束：`_commitIntent` 绑定 `_activeDoc`；`beginBatch/endBatch` 是单文档的；`_addBoard` 无上限。

## 3. 目标架构

```
用户的话
   │
   ▼
┌──────────────────────────────────────────────────────────────┐
│ AgentLoop（有界：maxSteps / maxDuration / 可取消）            │
│                                                              │
│  observe()  → ProjectObservation（当前板截图+簇；项目/相机摘要）│
│  plan()     → IntentPlan（goal + actions，JSON 契约不变）      │
│  guard()    → validateIntentPlan + readback 校验 + 权限检查   │
│  execute()  → IntentExecutor → 视图动作 / 内容动作（按序）      │
│  feed()     → StepReport 写入历史 → 下一步 / 终止              │
└──────────────────────────────────────────────────────────────┘
   │ 终止：done | 空 actions | 预算耗尽 | 用户停 | 全步失败
   ▼
状态条（第 k/N 步 · 可停）+ 每步一个撤销单元
```

单轮请求的旧路径 = 循环只跑 1 步。模型不输出新动作时行为与现在一致（向后兼容）。

## 4. 观察层：ProjectObservation

新增 `lib/ai/project_observation.dart`：

```dart
class ProjectObservation {
  final StudioMode mode;          // paged / infinite
  final int boardCount;
  final int currentBoard;         // 0-based
  final List<BoardBrief> boards;  // 每块板：region 数、是否含 AI 笔迹、内容包围盒（轻量摘要）
  final BoardObservation board;   // 当前板：沿用现有截图 + 簇 + BoardSnapshot + OCR
  final double zoom;              // 无限画布：相机缩放；板组恒 1
  final Rect? visibleWorld;       // 无限画布：可见世界矩形；板组 null
  final Rect contentBounds;       // 当前板内容全局包围盒（可能超出可见区域）
}
```

- **只截当前板**（与现状同成本）；其他板只给文字摘要，不截图。
- 无限画布把 `contentBounds` 与 `visibleWorld` 一起给模型，解决「可见区域外还有内容」的盲区。
- 板面快照的 `revision` 每步重新取：模型改动后旧 region id/标注失效（`BoardAnnotationCache` 按 revision 清空）。

## 5. 动作契约扩展（`IntentKind`）

| 动作 | 参数 | 语义 | 权限 |
|---|---|---|---|
| `write`（已有） | `text, rect, color` | 写字（TextStrokes） | 默认 |
| `draw_svg`（新） | `svg, rect, color, label` | 模型直接出矢量轮廓 | 默认（评测通过后） |
| `draw`（降级） | `category, rect, color` | Quick Draw 笔顺 | 仅离线兜底 |
| `move/box/underline/arrow/divide`（已有） | 同现状 | 板面变换 | 默认 |
| `switch_board`（新） | `index` | 切到第 index 块板 | 默认 |
| `add_board`（新） | — | 新增一块空板并切过去 | 默认（上限 12 块） |
| `focus_region`（新） | `rect` | 把世界矩形居中原点/视野（仅无限画布） | 需开「允许 AI 调整视图」 |
| `fit_board`（新） | — | 适配当前内容到视野（仅无限画布） | 需开「允许 AI 调整视图」 |

- **禁止清单**（永不进入动作集）：清空、删板、删项目、改设置。
- 同一轮动作仍按顺序执行、上限 `kMaxIntentActions = 8` 不变；`write` 字符上限不变。
- goal 扩展：`drawObject` 的 allowed 加 `draw_svg`；新增 `navigate`（allowed：`switch_board/add_board/focus_region/fit_board`）；`enhance` 的 allowed 加全部新动作。
- 视图动作在板组模式：`focus_region`/`fit_board` 是 no-op + 一条 warning；`switch_board`/`add_board` 在两种模式都有意义（板组切板/加板）。

## 6. `draw_svg` 设计

### 6.1 契约

```json
{"type":"draw_svg","label":"猫",
 "svg":"M 12 40 C 20 10 45 10 48 38 L 52 60 L 10 60 Z",
 "rect":[120,180,200,200],"color":"黄"}
```

- `svg` 是一个或多个以 `M` 开头的子路径（`M/L/H/V/C/S/Q/T/Z/A` 全部支持）。
- 模型**仍不输出笔画点坐标**：只出矢量轮廓，粉笔化在本地。
- `rect` 是截图像素坐标里的目标区域（与现有 `write`/`draw` 同一套坐标映射）。

### 6.2 本地管线（复用现成）

```
parseIntentPlan → IntentAction(svg)                    坐标夹取 + 映射世界坐标
IntentExecutor.resolve                                 svg → SvgPathParser.parse(d, sampleStep: 4)
                                                       → SvgToStrokes.convert(...) 或直接
                                                         PathPolyline → AiStrokeSpec（压感按弧长模拟）
_avoidExisting / IntentLayout                          只挪 rect，保持整组相对位置
_writeIntentStrokes                                    逐笔写入、可取消、让用户笔、批次撤销
```

- `SvgPathParser.parse`：`lib/trace/svg_path.dart:28`，全套命令采样成折线。
- `SvgToStrokes.convert`：`lib/trace/svg_to_strokes.dart:53`，转 `AiStrokeSpec`（粉笔色、粗细）。
- 若 `SvgToStrokes` 的配色/自适应与 `AiStrokeSpec` 契约不合，新增 `SvgSketch.toSpecs(svg, rect, color, strokeSize)`（同一套解析，输出世界坐标 → `AiStrokeSpec`），不改描摹路径。

### 6.3 容错与上限

| 项 | 规则 |
|---|---|
| 语法坏 | `FormatException` → 跳过该动作 + warning，不阻断整份计划 |
| 长度 | `svg` ≤ 8 KB；超长截断并 warning |
| 点数 | 采样后总点数 ≤ 4000（超出均匀抽稀） |
| 路径数 | 单个 `draw_svg` ≤ 64 条子路径 |
| 区域 | `rect` 必须有效（≥ 8×8）；缩放到 `rect` 时保持等比 |
| 颜色 | 同现有 `ChalkPalette`（粉笔盒色板），色板外 → 默认色 + warning |

### 6.4 Quick Draw 的去留

- **保留**：`assets/doodles/`、`DoodleRouter`、`DoodleLibrary`、`DoodlePlayer`、`DoodleScenePlanner`——「画一张涂鸦」与 AI 不可用时的本地兜底继续用（零网络）。
- **退出 AI 主路径**：`IntentExecutor` 的 `IntentKind.draw` 只在本地兜底（`fromLocal`）时解析；模型输出 `draw` 时返回 warning + 提示改用 `draw_svg`。
- **切换开关**：设置项「AI 绘画引擎：SVG / Quick Draw（离线兜底）」，评测通过后默认 SVG，回退可一键切回。

### 6.5 评测（先测再切）

- 主题集 16 个：猫、狗、房子、树、太阳、汽车、鱼、鸟、花、杯子、书、黑板报（标题+图案）、流程图、坐标图、几何图、自由。
- 对比：同一主题分别用 Quick Draw（现有 345 类路由）与 `draw_svg` 产出，按「可辨识 / 构图 / 线条质量」1–5 分人工或视觉模型打分。
- 通过线：平均分 ≥ Quick Draw + 1.0，且失败率（空笔画/语法错）< 10%。

## 7. 视图 / 板组动作

| 动作 | 本地执行 | 不进撤销栈的副作用 |
|---|---|---|
| `switch_board(index)` | `_jumpBoard(index)`（clamp 到 0..n-1）；越界 → warning | 当前页变化 → 下一步观察/落笔目标跟着变；写历史 + 状态条「AI 切到第 k 块」 |
| `add_board()` | 复用 `_addBoard()`（建议加上限 12 块）；新板成为当前板 | 同上 |
| `focus_region(rect)` | 仅无限画布：`InfiniteEngine` 算相机使 `rect` 居中且适配视野（用 `panBy`/`zoomAt`，不跳变） | 写历史；状态条提示 |
| `fit_board()` | 仅无限画布：按 `doc.contentBounds` 适配视野 | 同上 |

- **执行顺序**：同一轮 `actions` 按序执行；`execute` 逐动作解析「当前板」（`_engines[_page]` / `_activeDoc`），所以 `switch_board → write` 是合法的。
- **状态条可读**：每个视图动作都要在状态条写明结果（「切到第 2 块」「聚焦到 [x,y,w,h]」），避免用户迷失。
- **可选**：记录视图动作前的 `_page`/相机，状态条提供一次「回到原处」。

## 8. 有界 agent 循环

### 8.1 状态机

```
idle → observing → planning → validating → executing → feeding ─┬→ observing（下一步）
                                                                └→ done / failed / cancelled
```

- 每个状态可用现有 `_setTrace` 更新状态条：「第 k/N 步 · 正在看板面 / 落笔中…（点此取消）」。
- 取消沿用 `_aiIntent.cancelRequested` + `transport.cancel()`；正在执行的步在下一笔前停笔（已有）。

### 8.2 预算与终止

| 预算 | 值 | 说明 |
|---|---|---|
| `maxSteps` | 6 | 循环最多 6 步（含第 1 步） |
| `maxDuration` | 90s | 从第 1 步开始计时；到点不再发起新步 |
| 单次请求超时 | 45s（现有） | 不变 |
| 无进展终止 | 连续 2 步动作全跳过 / 无落笔且无视图变化 | 防打转 |
| 终止语义 | 模型输出 `done`（或 goal=done / 空 actions） | 正常收工 |
| 用户停 | 状态条点停 | 立即停当前笔，保留已写部分 |

### 8.3 每步结果回传（`StepReport`）

```dart
class StepReport {
  final int step;                 // 1-based
  final IntentGoal goal;
  final String understanding;
  final List<String> summary;     // 人话清单
  final List<String> warnings;    // 跳过/告警/权限拒绝
  final int strokesWritten;       // 实际落笔数
  final bool viewChanged;         // 是否切板/加板/动相机
  final bool cancelled;
}
```

- 下一步请求的 user 文本追加「上一轮结果」：`第 k 步：做了什么 → 写了几笔 / 跳过原因 / 视图变成什么`。
- 与 `IntentHistory`（turn 级）合并：turn 记录整次用户请求，`StepReport` 记录循环内各步；下一轮用户请求仍只带 turn 摘要（上限 3 轮）+ 本步内的最近 1 步。

### 8.4 撤销

- **每步一个撤销单元**（沿用 `beginBatch/endBatch`）；跨步/跨板不合并。
- 状态条写明「共 k 步，每步可单独撤销」；视图动作不进撤销栈。

### 8.5 交互

- 仍是「填需求 → 交给 AI → 弹窗关闭」；用户看状态条走完多步，可点停。
- 不每步弹窗确认（视图动作在状态条可读；破坏性动作本来就不在动作集）。

## 9. 安全与兼容

- 每步都过 `validateIntentPlan` + `_checkReadback` + 动作权限检查；权限被拒的动作进 warning，不执行。
- 破坏性动作永不进动作集；`add_board` 上限 12；`kMaxIntentActions`/`kMaxWriteChars` 保持。
- 旧模型/端点：不输出新动作 → 循环只跑 1 步、行为与现在一致。
- 开关（设置页）：「多步自主（实验）」「允许 AI 调整视图」；`draw_svg` 评测通过后默认开，可回退。
- Prompt 增量：系统提示加 `draw_svg` 示例、视图动作说明、`ProjectObservation` 摘要段；`max_tokens` 评估 3072→4096（SVG 比简笔画长）。

## 10. 分期与验收

| 阶段 | 内容 | 验收 |
|---|---|---|
| **1** | `draw_svg` 契约 + 执行 + 容错 + 单测；Quick Draw 退出 AI 主路径（保留离线兜底） | 新增 `draw_svg` 单测 ≥ 10 项；现有 600 项全绿；评测通过线 |
| **2** | `ProjectObservation` + 4 个视图/板组动作（先单轮内顺序执行） | 视图动作单测；切换板后落笔目标正确；状态条可读 |
| **3** | 有界循环 + `StepReport` + 预算 + 状态条多步显示 + 开关 | 循环预算/终止/防打转单测；假 transport 多步集成测试；全量绿 |

每期独立可上线、可开关回退；不一次性推翻现有单轮路径。

## 11. 测试计划

- 单元：`draw_svg` 解析/容错/上限/等比缩放；`ProjectObservation` 摘要；视图动作几何（`focus_region` 相机、越界）；`StepReport` 注入；循环预算（步数/时长/无进展/取消）。
- 集成：`intent_flow_test.dart` 用假 transport 脚本化多步（切板→写→结束）。
- 回归：现有 600 项（readback、layout、history、doodle、intent_flow 等）。

## 12. 风险与未决问题

| 风险/问题 | 处理 |
|---|---|
| 多步延迟与成本（每步 45s + 截图） | 总时长 90s 预算；步数 6；先单步路径稳定再开循环 |
| 跨板撤销复杂 | 每步一个撤销单元，不跨步合并 |
| `add_board` 无上限（现状） | 加 12 块上限 |
| 视图动作让用户迷失 | 状态条逐条写明；可选「回到原处」 |
| SVG 输出 token 变长 | `max_tokens` 4096；路径长度 ≤ 8 KB |
| 模型输出语法坏/幻觉坐标 | 容错解析 + 上限 + 夹取 + warning，不阻断整份计划 |
| 板组没有相机 | `focus_region`/`fit_board` 在板组 no-op + warning |
| 未决 | `focus_region` 是否也要支持板组（无缩放能力，建议不支持）；`draw_svg` 是否保留 `draw` 作为模型可选项（建议否，仅本地兜底） |
