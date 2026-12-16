# AI 绘画路径规范与截断审计

日期：2026-12-16
范围：`lib/ai/*`、`lib/ui/home.dart`、`lib/trace/svg_sketch.dart`、`lib/trace/svg_path.dart`
状态：审计与规范整理；2026-12-16 已落地预算/compact/usage/SVG 拒绝、400 降档缓存、提示词瘦身、IntentPlan v2、诊断日志（代码已改，测试已过；未提交）

## 0. 结论

“AI 输出被截断，正在加大预算重试…”不是解析器的单点问题，而是三件事叠加：

1. **输出预算不够/不稳定（改造前）**：默认 `max_tokens=8192`（思考模式），截断重试只加到 `16384`；推理模型的思维链也吃这份预算。
2. **有些端点根本没收到预算字段**：方言降级链最后一档是 `MaxTokensField.none`。一旦缓存学会“无预算”方言，后续请求和“加大预算重试”都不会发送 `max_tokens` / `max_completion_tokens`，提示语却仍说“加大预算”。
3. **提示词/输出契约偏重**：系统提示包含 345 类目录、完整目标枚举、动作表、示例、场景规范；模型被允许输出最多 8 个动作、每段 SVG 最多 8192 字符，还要写 `understanding`、`note`、`warnings`、`readback`、`targets`。复杂场景很容易超过 16K 输出。

最有效的修复不是继续调解析器，而是：**保证预算字段一定发出 + 首轮直接给足 32K + 截断后做“精简重试”（少动作、短 SVG、省略可选字段，不再递增预算）+ 用 usage 兜底识别静默截断**。以上 1–3 已在本轮落地，下面保留审计证据。

### 关于“14K 提示词”的实测

`prompt.txt` 的原始大小是 17,075 字节 / 14,795 字符，但：

| 指标 | 数值 |
|---|---:|
| 文件字符 | 14,795 |
| 行尾空白 | **12,134** |
| 非空白字符 | **2,354** |
| 去掉空行/行尾空格后的语义字符 | **2,641** |
| 加上 345 类目录、opening/coord/示例后的渲染估算 | **约 7,094 字符（约 3.5K tokens）** |
| 其中 345 类目录 | 4,243 字符（约 2.1K tokens） |

所以“提示词 14K”主要是**行尾空格填充**，不是 14K 的有效指令。提示词仍可精简（尤其目录和可选字段），但它不是输出截断的主因；输出预算是独立的 `max_tokens`。

### 0.1 345 类涂鸦库到底用在哪

先回答“AI 还会不会用 345 类涂鸦数据集”：

| 路径 | 是否使用涂鸦库 | 实际行为 |
|---|---|---|
| AI 正常绘画（有模型） | **否** | 模型输出 `draw_svg`，本地 `SvgSketch` 采样成粉笔笔画；`IntentExecutor` 默认 `allowQuickDraw=false`，模型即使给 `draw` 也会被跳过并告警 |
| AI 请求的 system prompt | **否** | 普通请求 `includeCatalog=false`，不再带 345 类目录；`home.dart` 也不再为普通请求加载 `DoodleRouter`/`DoodleLibrary` |
| AI 不可用的本地兜底 | **是** | 只有传输失败且目标可本地兜底时，才加载 router/library，并用 `allowQuickDraw=true` 画 Quick Draw |
| 空板“随机发挥”的本地兜底 | **是** | 仅当模型不可用、且抽到“直接画场景”时走本地 `DoodleScenePlanner` |
| 手动涂鸦面板 | **是** | 用户主动打开涂鸦面板时按类别检索/抽样 |

结论：**AI 主路径已经是自由 SVG 作画，不再从 345 类涂鸦库取笔画**。涂鸦库现在只服务本地兜底和手动涂鸦面板；之前每次请求都带 4.2KB 目录、并加载 router/library，属于历史遗留，已在本轮去掉。

## 1. 端到端绘画路径

```
用户输入 / 长按 AI
  └─ Home._runIntent                         home.dart:1929
       └─ IntentLoop（最多 6 步、90s）         intent_loop.dart:70
            └─ Home._planIntent               home.dart:2012
                 ├─ BoardObservation/ProjectObservation
                 │   截图 + 簇 + BoardSnapshot + OCR + 项目/相机摘要
                 ├─ IntentRequest
                 │   userText / categories(345) / image / bounds /
                 │   structure / history / projectSummary / stepFeedback /
                 │   palette / thinkingOverride / maxTokensOverride
                 ├─ HttpIntentTransport.planFor   intent_transport.dart:165
                 │   ├─ AiDialect 方言降级（schema→object→none）
                 │   ├─ buildIntentBody           intent_transport.dart:296
                 │   │   system prompt + user content + image data URL
                 │   │   + response_format + max_tokens + thinking
                 │   ├─ extractAssistantText     http_ai_transport.dart:109
                 │   │   content / reasoning / finish_reason
                 │   └─ parseIntentPlan          intent_plan.dart:425
                 │       extractJsonBlock → repairJson → goal/actions
                 ├─ 格式失败 → _planIntent 内重试一次（预算不变）
                 │   reasoningOnly → 关思考 + repair + compact
                 │   truncated     → repair + compact
                 │   budgetMissing → 直接报端点不支持预算
                 │   其它格式失败  → repair
                 ├─ validateIntentPlan + readback/OCR 交叉验证
                 ├─ _avoidExisting / IntentLayout.placeAll
                 └─ IntentExecutor.resolve      intent_executor.dart:106
                      ├─ write    → TextStrokes（真实笔顺字形）
                      ├─ draw_svg → SvgSketch（SVG path → AiStrokeSpec）
                      ├─ draw     → DoodlePlayer（仅本地兜底；AI 默认禁用）
                      └─ move/box/underline/arrow/divide → BoardTransform
                 └─ commit（每步一个撤销单元）
```

### 1.1 绘画主路径

| 路径 | 输入 | 本地执行 | 说明 |
|---|---|---|---|
| `draw_svg` | 模型给的 SVG path `d` + `rect` | `SvgSketch.toSpecs` → `AiStrokeSpec` | **AI 绘画主路径**；模型不输出笔画点 |
| `write` | 文本 + `rect` | `TextStrokes.write` | 真实汉字/假名/拉丁字形笔顺，不走 SVG |
| `draw` | 类别名 + `rect` | `DoodlePlayer` / Quick Draw | **仅本地兜底**；`allowQuickDraw=false` 时模型输出 `draw` 会被跳过（`intent_executor.dart:119,181`） |
| `move/box/underline/arrow/divide` | 区域/点 | `BoardTransform` + `TransformPlan` | 不改内容笔画 |
| `switch_board/add_board/focus_region/fit_board` | 视图参数 | 壳层导航/相机 | 不进撤销栈 |

> 代码注释里仍写“画物体 → DoodlePlayer”（`intent_executor.dart:100`），但主路径已经是 `draw_svg`。这是需要同步的文档/注释漂移。

## 2. 提示词定义

### 2.1 系统提示 `intentSystemPrompt`

位置：`lib/ai/intent_plan.dart` 的 `intentSystemPrompt`。

| 段落 | 内容 | 作用/风险 |
|---|---|---|
| opening | 普通请求只说明“用户正在写画”；长按“智能完善”说明长按语义 | 用户原话只在 user message 出现一次（见 2.2） |
| coord | 有截图用图片像素坐标；无截图用世界坐标 | 坐标契约 |
| enhanceNote | 智能完善的目标固定 `enhance`、必须先 `readback` | 输出可能很长 |
| goal 枚举 | draw_object / write_text / continue_work / answer / emphasize / reorganize / correct / navigate / unclear / enhance / done | 模型需先选目标 |
| action 表 | write / draw_svg / move / box / underline / arrow / divide / switch_board / add_board / focus_region / fit_board | 动作契约 |
| 颜色 | 只能从用户粉笔盒色板选 | 避免低对比度 |
| draw_svg | 标准 SVG path，坐标 0~100；不要输出 strokes/points | 主绘画格式 |
| 数学/文字 | LaTeX 子集、竖式、坐标系、几何图 | 写字路径 |
| 场景 | 天空靠上、地面靠下、近大远小、最多 6 个主要元素 | 构图规范 |
| 多步 | 可只给当前一步；完成输出 `done` | 与 IntentLoop 配合 |
| 约束 | actions ≤ 8；write ≤ 60 字；避开已有内容；读不清才反问 | 输出上限 |
| 示例 | 最小 v2 enhance / continue_work / navigate | 模型会模仿示例长度；示例已去掉可选字段 |

**已落地精简**（2026-12-16）：

- 普通请求不再注入 345 类目录；只有显式 `includeCatalog=true` 才带（约 4.2KB / 2.1K tokens）。
- 用户原话只在 user message 出现一次，system 不再重复。
- `understanding/note/targets/warnings` 改为明确“可省略”；`readback` 仍按 goal 必填。
- 示例改为最小 v2，去掉 `targets`、`warnings`、长说明。
- 实测普通 system prompt 从约 7.1K 字符降到约 2.6K 字符（不含截图/板面结构）。

### 2.2 用户消息 `buildIntentBody`

位置：`lib/ai/intent_transport.dart` 的 `buildIntentBody`。

用户消息包含：

- `用户的话：…`（system 不再重复，避免双份）
- 是否有截图、是否局部放大
- `板面结构：…`
- 上一轮结果（多步循环）
- 最近 3 轮操作摘要
- 项目摘要（板数、当前页、相机/可见区域）
- 板面快照 `rev`、区域数、区域标注
- 重述模式提示（`repair`）
- 有截图时追加 `image_url` data URL

请求字段：

| 字段 | 规则 |
|---|---|
| `response_format` | schema → object → 不带（方言降级） |
| `max_tokens` / `max_completion_tokens` | 按方言；**`none` 时完全不发** |
| `temperature` | repair=0.0，其它=0.2；方言可关 |
| thinking | off 发 `thinking.type=disabled` + `reasoning.enabled=false` + `chat_template_kwargs.enable_thinking=false`；auto 不发；on 发启用 |
| 图片 | `data:image/png;base64,...`；截图已经是压缩后的板面 |

### 2.3 输出契约与本地上限

| 项 | 值 | 位置 |
|---|---:|---|
| 目标枚举 | 11 个 goal | `intent_plan.dart:18-101` |
| 动作种类 | 12 种 | `intent_plan.dart:144-171` |
| 单轮动作上限 | 8 | `intent_plan.dart:413` |
| 单段 write 上限 | 60 字 | `intent_plan.dart:416` |
| 单段 SVG 字符上限（解析前） | 8192 | `intent_plan.dart:419` |
| SVG 采样上限 | 64 子路径 / 4000 点 | `svg_sketch.dart:33-40` |
| SVG 最短子路径 | 4 世界单位 | `svg_sketch.dart:36` |
| 循环步数/时长 | 6 步 / 90 秒 | `intent_loop.dart:70-78` |
| 单次 HTTP 超时 | 45 秒 | `intent_transport.dart:150` |
| 默认输出预算 | config.maxOutputTokens ?? 32768 | `buildIntentBody` |
| 端点 400 预算过大 | 32K → 16K → 8K，成功值缓存 | `planFor` / `AiBudgetCache` |
| 截断重试 | compact（预算不变） | `_planIntent` |

> `kMaxSvgChars=8192` 是**字符**，不是 token；模型输出 8K 字符的 SVG 约 2K tokens。8 个动作 × 8K 字符 ≈ 64K 字符，已经远超 16K token 的输出预算。当前提示词没有总 SVG/总输出字符预算。

### 2.4 固定输出结构与代码转换边界

### 固定的是“语义层”，不是让模型直接出画板点

模型输出固定为一个 **IntentPlan v2 JSON**，而不是自由文本/多套别名。`intentPlanJsonSchema` 已改为 `version:2` + `oneOf` 判别式 action：

```json
{
  "version": 2,
  "goal": "draw_object | write_text | continue_work | answer | emphasize | reorganize | correct | navigate | unclear | enhance | done",
  "actions": [
    {"type": "draw_svg", "rect": [0, 0, 100, 100], "svg": "M ...", "label": "猫", "color": "白"},
    {"type": "write", "rect": [0, 0, 100, 40], "text": "..."}
  ],
  "readback": "仅 continue/answer/enhance/correct 需要",
  "question": "仅 unclear 需要",
  "note": "可选，一句话说明"
}
```

约束原则：

- **actions 用 discriminated union**：每种 `type` 只允许自己的字段；`draw_svg` 必有 `svg+rect`，`write` 必有 `text+rect`，`move` 必有 `from+to`。
- **可选字段最小化**：`understanding`、`warnings`、`targets` 由本地派生或可选；模型不需要复述整块板的内容。
- **parser 仍保留兼容别名**（`draw`/`draw_object`、`around`/`from`、中文 key 等），但只作为容错层；提示词只教 canonical 格式。
- **禁止模型输出 `strokes/points`**；prompt 已写明，parser 也不接收。
- **版本号**：`version:2`；无 version 的输出按 v1 兼容解析，未来版本直接拒绝。schema 的 `oneOf` 只允许 `write/draw_svg/move/box/underline/arrow/divide/switch_board/add_board/focus_region/fit_board`，不再把 `draw` 教给模型。

### 代码层转换链

模型的结果不应直接落成“画板路径点”，而是先变成语义动作，再由本地代码转换为笔画：

```
IntentPlan JSON
  └─ parseIntentPlan                        intent_plan.dart:425
       ├─ goal/actions 归一化、坐标夹取、rect/point 容错
       └─ IntentExecutor.resolve            intent_executor.dart:106
            ├─ draw_svg → SvgSketch.toSpecs  trace/svg_sketch.dart:52
            │               SVG path → 采样折线 → AiStrokeSpec
            ├─ write    → TextStrokes.write  trace/text_strokes.dart
            │               文本 → 真实笔顺字形笔画
            ├─ draw     → DoodlePlayer      仅 allowQuickDraw=true 的本地兜底
            └─ move/box/underline/arrow/divide
                            → TransformPlan → BoardTransform
  └─ BoardDocument / 渲染器
```

这条链已经是现状，规范上要明确三层边界：

1. **模型层**：只出语义 + SVG path / 文本 + 区域，不出最终画板坐标点。
2. **转换层**：`SvgSketch` 负责 SVG path 采样、等比缩放、笔宽/压感；`TextStrokes` 负责字形笔顺；两者都输出 `AiStrokeSpec`。
3. **落板层**：`IntentLayout` 避让 + `BoardDocument` 写入；模型给的位置只是“想画在哪”。

### 提示词精简结果

| 区块 | 改造前 | 现在 |
|---|---|---|
| 345 类目录（约 2.1K tokens） | 每轮都带 | 普通请求不带；仅显式 `includeCatalog=true` 时带 |
| goal/action 枚举 | 11 goal + 12 action 全量散文 | 保留目标说明，action 用 schema `oneOf` 固定形状 |
| 示例 | 2 段长示例 | 1 段最小 enhance + 1 段最小 continue_work + 1 段 navigate |
| 可选字段 | understanding/note/warnings/targets 都提 | 明确都可省略；readback 按 goal 必填 |
| 重复规则 | 用户话在 system/user 各一份 | 只保留 user message 一份 |
| 目标长度 | 约 7.1K 字符（含目录） | 实测约 2.6K 字符（不含截图/板面结构） |

## 3. 截断与重试状态机

### 3.1 判定

`AssistantText`（`http_ai_transport.dart:87-106`）：

- `reasoningOnly`：content 为空、reasoning 非空。
- `truncated`：`finish_reason == 'length'`；或 `finish_reason` 缺失但 `usage.completion_tokens ≥ 预算 × 98%`（兜底识别端点不返回 finish_reason 的静默截断）。

`HttpIntentTransport._attempt`（`intent_transport.dart:210-253`）：

- `reasoningOnly` → `IntentOutputError(reasoningOnly)`（若 `finish_reason=length` 带说明）。
- `truncated` → `IntentOutputError(truncated)`。
- 其它 → `parseIntentPlan`；JSON 不完整会落到 `noJson` / `badJson`。

### 3.2 Home 的重试

位置：`home.dart` 的 `_planIntent` 重试块（`intent_plan.dart` 的 `kMaxIntentActions` 同一轮）。

```
planFor 内部：32K 方言链 → 400/422 预算过大 → 16K → 8K → 成功值缓存
  └─ 若“无预算字段”变体先成功，deferred 到降档都失败后再用
第一次 planFor
  ├─ budgetMissing
  │    → 直接 IntentRejected：端点没接受预算字段，重试也不会“加大”
  ├─ reasoningOnly 且 cfg.thinking != off
  │    → 关思考 + repair + compact，预算不变
  │       └─ 再失败 → IntentRejected
  ├─ truncated
  │    → repair + compact，预算不变（不再 8K→16K）
  │       └─ 再失败 → IntentRejected
  └─ 其它格式失败
       → repair，预算不变
          └─ 再失败 → IntentRejected
```

- `HttpIntentTransport` **不会**因为截断自动重试；它只在 400/415/422/501 时做方言降级。
- 重试是**同端点**，不换服务。
- 两次都失败 → `IntentRejected`，不走本地兜底（避免画用户没要求的东西）。
- 传输失败（超时/网络/HTTP 非 200）→ `drawObject` 可落 Quick Draw 本地兜底；其它目标 `IntentNeedsModel`。

### 3.3 用户看到的文案

| 文案 | 触发 | 位置 |
|---|---|---|
| `AI 输出被截断，正在精简重试…` | `truncated` 的第一次重试 | `home.dart` `_planIntent` |
| `模型输出被截断（32K 上限仍不够或端点忽略预算）——请减少场景元素/拆分步骤，或换支持更大输出的模型` | 第二次仍是 `truncated` | `home.dart` `_planIntent` |
| `端点没有接受输出预算字段（max_tokens / max_completion_tokens）；请在设置里换一个支持输出预算的端点或模型` | `budgetMissing` | `home.dart` `_planIntent` |
| `模型只给了推理，正在关闭思考并精简重试…` | `reasoningOnly` | `home.dart` `_planIntent` |
| `模型只返回了推理过程、没有正文…` | 关思考后仍 reasoningOnly | `home.dart` `_planIntent` |

注意：现在文案已分因（截断 / 预算字段缺失 / 只推理 / 其它格式失败），不再把所有失败都说成“思考用尽”。

## 4. 根因分析

| 优先级 | 根因 | 证据 | 影响 | 建议 |
|---|---|---|---|---|
| P0 | 方言 `MaxTokensField.none` 会让预算字段完全消失 | `ai_dialect.dart:109-140`；`intent_transport.dart:379-385` | “加大预算重试”在部分端点上**是空操作**；每次都按端点默认预算，可能一直截断 | 预算字段绝不静默丢弃；`none` 时明确报“端点不支持输出预算”，或在重试时再试一次已知字段 |
| P0（已改） | 默认 8192 / 重试 16384 对推理模型偏低 | `intent_transport.dart:365`；`home.dart:2150-2170` | 思维链 + JSON/SVG 共用预算；复杂场景两次都截断 | 已改 32K 首发；截断 compact，不递增 |
| P1（已改） | `finish_reason` 缺失时无法识别截断 | `http_ai_transport.dart:105` 只认 `'length'` | 半截 JSON 被归为 `badJson`，重试仍用 8192，越试越糟 | 已读 `usage.completion_tokens`，接近预算（≥98%）判 `truncated` |
| P1 | 提示词/输出契约过重 | `intent_plan.dart:798-916`；`kMaxIntentActions=8`；`kMaxSvgChars=8192` | 模型倾向输出长 `understanding/note/readback` + 多条长 SVG | 增加 compact 重试；正常轮次也限制 3-4 动作 / 短 SVG |
| P1（已改） | 没有“精简重试” | `home.dart:2150-2170` | 16K 仍截断时没有降级方案 | 已改 compact：≤3 动作、省略可选字段、SVG ≤1200 字符 |
| P1（已改） | 本地 SVG 截断可能切坏路径 | `intent_plan.dart:614`；`svg_sketch.dart:67` | 超长 SVG 被直接 `substring`，可能切在命令中间 → 解析失败 | 已改为拒绝该动作并提示，不切半条 path |
| P2 | 45s 超时 + 90s 循环预算 | `intent_transport.dart:150`；`intent_loop.dart:76-77` | 长推理/重试可能撞总时长；状态像“失败”而非截断 | 重试预算纳入循环时长；或对重试单独计时 |
| P2 | 用户话重复 + 345 类目录 | `intent_plan.dart:825-826` + `intent_transport.dart:308`；catalog 4.2KB | 输入膨胀、首 token 延迟；不是截断主因 | 去重；目录按需给（常见 60 类）或只在“能画什么”时给 |
| P2 | 错误文案过度归因“思考” | `home.dart:2296` | 用户/开发者误判；无法定位端点/预算问题 | 分因：思考耗尽/输出过长/端点未收预算/端点忽略预算 |
| P2 | Quick Draw 注释漂移 | `intent_executor.dart:100` 说 draw→DoodlePlayer，但 `allowQuickDraw=false` | 维护者误以为主路径是 Quick Draw | 注释改为“draw 仅本地兜底；AI 主路径 draw_svg” |

## 5. 建议的绘画路径规范

### 5.1 预算规范

| 场景 | 首轮预算 | 重试预算 | 说明 |
|---|---:|---:|---|
| thinking=off | 32768 | 32768 | 端点接受就首轮给满 |
| thinking=auto/on | 32768 | 32768 | 思维链与正文共用，首轮给满 |
| compact 重试 | 32768 | — | 不加大，只减动作/短 SVG/省略可选字段 |
| 端点已知上限更小 | 取端点上限 | 同上 | 如 16K/8K；成功值缓存 |
| 端点不支持预算字段 | 明确报错 | — | 不要把“没发预算”伪装成“加大预算” |

#### 5.1.1 为什么“8K→16K→32K 递增”对截断是反模式

- `max_tokens` 是**上限**，不是预扣费用；大多数端点按实际输出 token 计费。首轮给 32K，输出 3K 就只算 3K，不会因为上限高而多花钱（少数端点会按预留容量限流，需单独确认）。
- 首轮 8K 被截断，再重试 16K：首轮已经生成/计费了 8K 的截断内容，第二轮再生成完整内容，**多一轮延迟 + 多一轮 token**。
- 如果真实输出在 16K–32K，16K 重试仍会截断，而当前逻辑没有第三轮，直接失败；用户看到的正是这种情况。
- 因此正确策略不是“截断后再加预算”，而是：
  1. **首轮直接用端点允许的最大值**（目标 32K；端点拒绝再降档并缓存）。
  2. **截断后不加大预算**，而是 **compact 重试**（同预算、少动作、短 SVG、省略可选字段）；32K 仍不够就明说“需要拆步/换模型”。
  3. **重试只用于非预算问题**：reasoningOnly 关思考、badJson 做 repair、网络/方言降级。
- 重试逻辑原本的目的：兼容未知端点的输出上限、处理推理模型“只思考不输出”、修复 JSON 格式。它把“截断”也塞进“加大预算”分支，才产生了现在这种浪费。

#### 5.1.2 推荐的首发/降档流程

```
首轮：max_output = min(端点已知上限, 32768)
  ├─ 400/422 提示 max_tokens 过大 → 16384 → 8192，成功值缓存
  ├─ reasoningOnly → 关思考，预算不变（仍用当前上限）
  ├─ truncated → compact 重试（预算不变，≤3 动作/短 SVG/省略可选字段）
  └─ badJson → repair，预算不变
```

端点完全不接受预算字段（`MaxTokensField.none`）时，32K 也发不出去；
这时应明确报“端点不支持输出预算”，而不是继续显示“加大预算重试”。

已落地：`planFor` 先按 32K 的方言链试；遇到 400/422 的“max_tokens 过大”才降 16K/8K，成功值写 `AiBudgetCache`。如果“去掉预算字段”的变体先成功，会先记为 deferred，继续尝试更小预算，避免被无预算成功短路。

#### 5.1.3 计费语义：远端截断 vs 客户端截断

| 情况 | 远端是否继续生成 | 计费 | 客户端看到 |
|---|---|---|---|
| 请求 `max_tokens=32768`，模型想输出 50K | 远端在 32K 停止（`finish_reason=length`） | 按实际生成计费，约 32K output（推理模型的思考 token 是否计入看端点） | 32K 截断内容 |
| 请求未设上限，模型输出 50K，客户端 `substring` 到 8K | 远端已生成 50K | 按 50K 计费 | 本地只用 8K |
| 请求 32K，模型只输出 3K | 正常结束 | 按 3K 计费 | 完整 3K |

结论：

- **远端 `max_tokens` 是生成上限**；到上限就停，不会生成 50K 再让客户端截。
- **客户端本地截断发生在计费之后**，不会退钱；`kMaxSvgChars=8192`、`kMaxWriteChars=60`、`kMaxIntentActions=8` 都是本地渲染/安全上限，**不是成本控制**。
- 想控成本，应该控制**远端上限**或减少输入/输出，而不是收到后再 `substring`。
- 多数 OpenAI 兼容端点按 `usage` 的实际 output token 计费；少数代理可能按预留容量限流/计费，需以账单为准。

#### 5.1.4 预算是否该放设置

- **硬上限有必要**：防止模型失控生成、保护延迟/费用上限；也是 `finish_reason=length` 可诊断的前提。
- **8K→16K→32K 的自动递增没必要**：对截断只会多花一轮；应改成 32K 首发 + 400 降档 + 截断 compact。
- **可以放设置，但应是高级项，默认“自动”**：
  - `自动（推荐）`：按模型/端点能力取 32K 或端点上限；
  - `8K / 16K / 32K`：用户明确知道自己在控成本/延迟时选择；
  - 端点不支持预算字段时显示“端点不支持”，不要假装加大。
- 不建议把“预算”做成首屏主设置：多数用户不知道 token 与截断的关系，选小了会频繁截断，选大了也可能被端点拒绝。
- 已落地设置项“输出上限”，选项 `自动 / 8K / 16K / 32K`；“自动”当前等于 32K。端点拒绝 32K 时，`planFor` 会按 32K → 16K → 8K 自动降档，并把成功值写入 `AiBudgetCache`，下次直接使用。



### 5.2 提示词规范

1. **先目标，后动作**：保留现有 goal 枚举，但每个 goal 只列允许动作，减少模型自由发挥。
2. **输出最小化**：`understanding`/`note`/`warnings`/`targets` 改为可选；`readback` 只在 continue/answer/enhance/correct 必填，且限制长度。
3. **动作预算**：正常 ≤4 个动作；compact 重试 ≤3 个；场景类优先“少而准”，不要十几个细节动作。
4. **SVG 预算**：每条 `draw_svg` 建议 ≤1200–2000 字符；只画轮廓，不画阴影/纹理/重复描边；复杂物体拆成下一步。
5. **多步优先**：复杂黑板报/场景用 IntentLoop 分步，不要一次输出 6 个元素。
6. **精简重试专用提示**：
   - “这是预算不足后的精简重试；只输出最关键的 1–3 个动作；省略可选字段；SVG 只给轮廓；不要解释。”
7. **目录按需**：345 类目录只在用户问“能画什么”或需要 Quick Draw 兜底时提供；普通 draw_svg 不需要全目录。
8. **去重**：system 的 opening 与 user 的“用户的话”二选一。

> 1–8 已落地；目录默认关闭，system 与 user 去重，示例改为最小 v2。

### 5.3 解析/执行规范

- `draw_svg` 超长：**拒绝该动作 + warning**，不要 `substring` 切半条路径。
- `draw`（Quick Draw）只允许本地兜底路径；模型输出 `draw` 时明确提示改用 `draw_svg`（现状正确，注释同步）。
- `readback` 与 OCR 不一致：只 warning，不阻断（现状正确）。
- 格式失败：`truncated` 用 compact 重试（**不加预算**）；`reasoningOnly` 关思考；`badJson` 先 repair。
- 第二次仍失败：给出分因文案 + “换非推理模型/换端点/减少场景元素”的可操作建议。

### 5.4 诊断规范

每次失败至少记录：

```
endpoint/model
dialect (json/temperature/thinking/maxTokensField)
budget sent? (field + value)
finish_reason
usage.prompt_tokens / completion_tokens / total_tokens
content length / reasoning length
intent output kind
retry # / maxTokensOverride
```

已落地：`IntentDiagnostics` 在每次 HTTP 尝试前打印端点/模型/方言/thinking/预算字段与值/compact/system+user 字符数；响应打印 `finish_reason`、usage 三项、正文/推理长度、outcome/动作数；失败打印状态码、`IntentOutputKind`、`budgetMissing`。端点会去掉 query/fragment/userInfo，不打印 API Key；正文不落日志。

## 6. 测试覆盖与缺口

已有覆盖（`test/intent_transport_test.dart` 等）：

- `finish_reason=length` + 空正文 → `reasoningOnly`
- `finish_reason=length` + 半截 JSON → `truncated`
- `reasoningOnly` 识别
- max_tokens 默认 32K / override
- 方言降级与思考字段
- `finish_reason` 缺失 + `usage.completion_tokens` 到顶 → `truncated`
- `MaxTokensField.none` + 输出截断 → `budgetMissing`
- compact 重试 prompt 包含“≤3 动作 / 短 SVG / 省略可选字段”
- `draw_svg` 超长拒绝而不是切半条路径
- 设置页“输出上限”默认自动、选 32K 后保存
- `AiConfig.maxOutputTokens` 的默认值 / JSON roundtrip / 旧配置兼容
- 400 预算过大 → 32K→16K，并在第二次请求直接用 16K
- 非预算 400 不降档，避免 schema 错误多打请求
- 普通请求不带 345 类目录；`includeCatalog=true` 才带
- system 不再重复用户原话
- `IntentPlan` v2 版本解析；无 version 按 v1 兼容；未来版本拒绝
- json_schema 含 `version/const` 与 actions `oneOf`

剩余缺口：

1. Home 级重试状态机（目前主要测 transport / prompt，UI 重试路径缺测试）。
2. 第二次重试仍截断 → 文案分因、是否落本地的端到端测试。
3. 345 类目录/长 board summary 对首 token 延迟的影响（可做基准）。

## 7. 文件地图

| 文件 | 角色 |
|---|---|
| `lib/ui/home.dart:1929,2012,2129` | 意图入口、重试、落笔提交 |
| `lib/ai/intent_transport.dart:165,296` | 请求、提示词组装、方言/预算 |
| `lib/ai/intent_plan.dart:388,413,425,798` | 输出类型/上限/解析/系统提示 |
| `lib/ai/http_ai_transport.dart:87,109` | content/reasoning/finish_reason 提取 |
| `lib/ai/ai_dialect.dart` | 输出预算字段/方言降级 |
| `lib/ai/ai_budget.dart` | 端点实际可用输出上限缓存 |
| `lib/ai/intent_diagnostics.dart` | dialect/budget/usage/finish_reason 诊断日志 |
| `lib/ai/intent_executor.dart` | 动作 → 本地笔画（draw 仅本地兜底） |
| `lib/trace/svg_sketch.dart:33` | SVG 采样上限 |
| `lib/trace/svg_path.dart` | SVG path 解析 |
| `lib/ai/intent_loop.dart:70` | 多步循环预算 |
| `lib/draw/doodle_scene.dart` | 本地场景兜底（Quick Draw） |

## 8. 落地状态

已落地（2026-12-16，工作区未提交）：

1. 默认输出预算 32K；`AiConfig.maxOutputTokens` 可在设置页选 自动/8K/16K/32K。
2. 截断不再递增预算，改为 compact 重试（≤3 动作、短 SVG、省略可选字段）。
3. `budgetMissing`：端点没接受预算字段时直接给可操作提示，不再空重试。
4. `finish_reason` 缺失但 `usage.completion_tokens` 接近预算 → 判 `truncated`。
5. `draw_svg` 超长拒绝，不再 `substring` 切半条路径。
6. 400 预算过大 → 32K → 16K → 8K 自动降档，`AiBudgetCache` 记住实际可用上限；无预算变体成功会 deferred，避免短路。
7. 提示词瘦身：普通请求不再带 345 类目录；system/user 去重；可选字段最小化；system 实测约 2.6K 字符。
8. `IntentPlan v2`：`version:2` + actions `oneOf` 判别式 schema；parser 兼容 v1、拒绝未来版本。
9. 诊断日志：端点/模型/dialect/budget field+value/finish_reason/usage/content+reasoning 长度/outcome，正文与 Key 不落日志。
10. AI 主路径不再加载涂鸦 router/library；仅本地兜底与手动涂鸦面板使用。

代码位置：`lib/ai/ai_config.dart`、`lib/ai/ai_budget.dart`、`lib/ai/intent_transport.dart`、`lib/ai/intent_plan.dart`、`lib/ai/http_ai_transport.dart`、`lib/ai/intent_diagnostics.dart`、`lib/ai/intent_executor.dart`、`lib/ui/home.dart`、`lib/ui/pages/settings_page.dart`、`lib/trace/svg_sketch.dart`。

验证：`flutter test` 的 8 个相关文件共 125 项通过（intent_transport / intent_flow / intent_plan / intent_executor / http_ai_transport / settings_thinking / thinking_mode / draw_svg）；`flutter analyze` 仅剩既有 info 级提示。

剩余只影响增强，不影响本轮四项：

1. Home 级重试状态机端到端测试。
2. 第二次仍截断的文案/落本地端到端测试。
3. 345 类目录/长 board summary 的首 token 延迟基准。
