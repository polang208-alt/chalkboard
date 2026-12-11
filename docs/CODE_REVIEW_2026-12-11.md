# 代码审查报告（2026-12-11）

> 范围：`7c6f47d..b09a55c`（本次会话改动，57 文件 / +3329 −212）及周边系统。
> 方法：三个独立视角并行审查（板擦实时擦除 / 粉笔预设与命名 / 迁移与工程面），
> 再由主审逐条回读代码核验；其中 #1、#2 用临时测试跑出了复现。
> 基线：`flutter test` 450 项通过；`flutter analyze` 19 条 info + 1 条 warning，均为既有问题。
> 本轮为只读审查，未改动任何生产代码。

## 一、必须修（数据正确性）

| # | 问题 | 位置 | 证据 |
|---|---|---|---|
| 1 | **近失擦除也占撤销栈、留擦除轨迹、写 journal**：单元在命中判定之前就建立 | `lib/document/board_document.dart:675 / 776 / 885` | 已复现：板擦从线旁 30 单位划过（真实阈值 17.5，候选查询外扩 60）→ `strokes=1 canUndo=true trails=1 events=1` |
| 2 | **一条坏预设让整份预设被丢弃** | `lib/ui/chalk_presets.dart`（`fromJson` / `normalizeChalkGrade` / `_parse`） | 已复现：3 条中 1 条 `grade: 1e400`（溢出为 Infinity）→ `.round()` 抛异常 → `_parse` 整体 catch → 回到默认 7 支 |
| 3 | **journal 重复追加 → 重启后擦除/撤销擦除的笔画重复**（既有，但严重） | `lib/session/project_session.dart:274 / 289` + `lib/storage/project_store.dart` `appendJournal`（`FileMode.append`）+ `lib/document/board_event.dart:74-80` | 代码链路核验：append 分支不清 `_pendingJournal`，下一次落盘把旧事件再追加一遍；`replayStrokes` 对 `StrokesReplaced` 无幂等（`StrokesAdded` 有 id 去重、`Removed`/`Transformed` 幂等，所以只影响擦除类事件） |
| 4 | **存储预载失败 → 整个会话不落盘**（本次引入） | `lib/ai/ai_storage_stub.dart` | `_loaded = true` 即使失败、`write` 在 `!_pluginOk` 直接 return；改动前每次写都会重试，现在一次冷启动失败 = 本次会话所有配置只驻内存 |

修法方向：

1. 命中判定（`_erasedFlags != null`）之后再建立单元；或在 `_finishErase` 里过滤掉「未拆分」的单元。
2. `_parse` 逐条 try/catch；`normalizeChalkGrade` 对非有限值先夹紧再取整。
3. append 成功后清 `_pendingJournal`；并给 `replayStrokes` 的 `StrokesReplaced` 加幂等（已存在的 id 不再插入）——历史 journal 里可能已有重复行，幂等是必须的。
4. 预载失败不置 `_loaded`（允许重试），或写入时做一次惰性重试；区分 `MissingPluginException`（永久不可用，保持内存语义）与其它异常。

## 二、应修（体验与稳健性）

| # | 问题 | 位置 |
|---|---|---|
| 5 | **粉笔盒默认状态「添加」按钮被裁**：390pt 可用 334px（390−16×2−12×2），7 支 + 「＋」= 8×44 = 352px → 溢出 18px；375pt 只剩 11px | `lib/ui/home.dart` `_chalkTrayPopup` + `lib/ui/chalk_tray.dart:124 / 173` |
| 6 | **模式1 帧末回调在 dispose 后仍执行**：无 disposed 标志，页面退出同帧擦除时可能 "used after disposed"，release 下还会多分配一张全视口位图 | `lib/engine/board_engine.dart:171-184` vs `dispose():263` |
| 7 | **工具坞标签被 ellipsis 吃掉档位数字**：390pt 文字预算 ≈44px vs「深红100」≈50px，且 ellipsis 正好截掉档位（字宽需真机确认） | `lib/ui/compact_dock.dart:162-174` + `home.dart` 工具坞定位 |
| 8 | **编辑器粗细读数常态被截断**：给 96px，文案「100 档 · 24.0 画布单位」≈121px | `lib/ui/pages/chalk_edit_sheet.dart:350` |
| 9 | **二次确认只在改颜色时解除**：点过一次「删除」后去改档位/改备注，再点一次就直接删 | `lib/ui/pages/chalk_edit_sheet.dart:72-73` |
| 10 | **饱和度拖到 0 再拖回会丢色相**：HSL 从 8 位色反推，灰阶时 hue 变 0 | `lib/ui/pages/chalk_edit_sheet.dart`（`chalkHsl(_color)` 每次重算） |
| 11 | **v1 迁移误删用户自定义名**：v1 从不落盘 `#RRGGBB`（那只是显示兜底），存储里出现的 6 位十六进制名一定是用户自己填的，却被当自动名丢弃 | `lib/ui/chalk_presets.dart` `_isV1AutoName` |
| 12 | **短标签丢深浅 → 同档深浅色同名**：「浅蓝40」「深蓝40」都显示「蓝40」；12 色板恰好同时有浅蓝/深蓝、浅绿/深绿 | `lib/ui/chalk_presets.dart` `shortLabel` |
| 13 | **模式2 擦除按整条笔画包围盒失效 chunk**：长斜笔近乎整板，而每帧预算只有 2 块 | `lib/infinite/infinite_engine.dart` `_onReplaced` / `_invalidateStrokes` |
| 14 | **每个 pointer 事件排序用 `indexOf`**：比较器里两次全表扫描，n=5000 / k=20 时量级 ~86 万次身份比较 | `lib/document/board_document.dart:669 / 681 / 711` |

## 三、既有债务（非本次引入）

- **撤销擦除的结构假设可越界 / 多吃一条**（`board_document.dart:359-371`）：AI `removeStrokes` 缩短列表后 `strokes[u.index]` 可能 RangeError；块中间被删时结构校验仍通过，会多删一条且不失效缓存、不记 journal。
- **flush 的 `await` 期间完成的新编辑会被 `_dirty = false` 覆盖**（`project_session.dart:273-293`），这次编辑在下一次编辑前不会落盘。
- `lib/ui/home.dart` 2848 行 God 类（`docs/ARCH_V2.md` 已列为「下一批」）。
- 预设侧小问题：`sanitizeChalkPresets` 无调用点；删除后 `_chalk` 只 clamp 不前移；12 支时选中项可能在屏幕外（无 `ScrollController`）；100 档粉笔高度溢出 72px 按钮框；三条注释与实现不符（「迁移前后默认粗细一致」「坏 JSON 一律回退默认」、`deadIds` 注释）。
- 工程面：`pubspec.yaml` 缺 `flutter: ">=3.47.0"`（`cupertino_ui` 要求）；8 个文件全量导入 `package:flutter/material.dart` 但只用 5 个符号。

## 四、已检查且未发现问题

- **cupertino_ui 迁移**：lib/ 与 test/ 零残留 `package:flutter/cupertino.dart`，无同文件混用；`main.dart` 本地化委托类型自洽（现代 Cupertino + SDK Material/Widgets）；自有代码无 legacy Cupertino 控件，不加 `CupertinoUiCompatibilityBridge` 是对的。
- **档位映射**：20 档 size 两两不同、`g → size → g` 恒等、越界夹紧正确。
- **命名推导**：色相分桶与 12 色板结果复算与单测一致。
- **撤销/重做下标数学**：多组推演（含擦空、拆两段、幻影单元）成立；9 个打断入口都先结算手势。
- **风险扫描**：无硬编码密钥/端点、无 `print` 残留、仅 1 处空 catch（`project_store.dart:286` 临时文件清理，best-effort）、TODO 仅 vendored freehand 1 处。

## 五、需要真机 / 人工确认

- 工具坞标签与粉笔盒在 375 / 390 / 430pt 的真实字宽与裁切；
- `CupertinoApp` 下 Material 控件（`home.dart:2374 Material` / `2447 InkWell`）的主题回退观感；
- 第三方插件是否向 widget 树插入 legacy Cupertino 控件；
- 无障碍：`Semantics` 未提供 `onTap` / `onLongPress` 语义动作（全项目既有写法）。

## 六、遗留物

核验用的临时测试 `test/_review_tmp_test.dart` 被工具保护、未能删除，目前是未跟踪文件，
且它断言「BUG 存在」——**全量测试会因此失败**。应删除，或在修复 #1 / #2 时改写成正式回归测试。

## 修复状态（2026-12-11，A→D 四批）

| 批次 | 条目 | 状态 | 回归测试 |
|---|---|---|---|
| A 数据正确性 | #1 近失擦除占撤销栈 | 已修（命中后才建单元） | `erase_live_test`：近失不占撤销栈/不留轨迹/不写事件 |
| A | #2 一条坏条目丢整份预设 | 已修（逐条 try/catch + 非有限档位拒绝） | `chalk_presets_test`：坏条目只丢自己 |
| A | #3 journal 重复追加 | 已修（append 后清待落盘队列 + 回放对 `rp` 幂等） | `project_session_test`：两次落盘各 1 条；`board_event_test`：重复回放结果一致 |
| A | #4 预载失败整个会话不落盘 | 已修（瞬时失败可重试 + 写入惰性重试；`MissingPluginException` 不重试） | 无自动化（需注入失败），代码保证 |
| B 可见性/生命周期 | #5 「添加」被裁 | 已修（「＋」固定右侧不滚动 + 边距 16→8） | `chalk_presets_ui_test`：375/390 宽下「添加」完整可见 |
| B | #6 帧末回调在 dispose 后执行 | 已修（`_disposed` 标志） | `engine_test`：擦除后立即 dispose 再 pump 不抛 |
| C 编辑器与命名 | #7 工具坞标签截断 | 已修（`FittedBox` 缩放代替省略号） | `chalk_presets_ui_test`：长名字完整落在 chip 内 |
| C | #8 粗细读数截断 | 已修（读数宽度可配，档位行 132px） | 目视（文本存在性已覆盖） |
| C | #9 二次确认误触发 | 已修（任何编辑动作解除 + 4 秒自动解除） | `chalk_presets_ui_test`：armed 后改备注名再点不删 |
| C | #10 饱和度拖到 0 丢色相 | 已修（HSL 三值存 State） | `chalk_presets_ui_test`：拖到 0 再拖回仍是蓝系 |
| C | #11 v1 误删用户自定义名 | 已修（仅「颜色+粗细+名字」全中预置才算自动名） | `chalk_presets_test` / `chalk_presets_ui_test` 各 1 条 |
| C | #12 短标签同名 | 已修（两层消歧：补深浅 → 追加序号） | `chalk_presets_test`：3 条 |
| D 性能 | #13 模式2 失效范围过大 | 已修（钩子带擦除区域，只失效该区域） | 随全量回归 |
| D | #14 每事件排序 O(k·log k·n) | 已修（单趟按文档序取候选 + 位移累加，带防御回退） | 随全量回归 |

全量 `flutter test` 466 项通过；`flutter analyze` 19 条 info + 1 条 warning（均为既有问题）。
未修（不在 1–14 范围）：第三节「既有债务」中的撤销结构假设、flush 期间脏标记覆盖、home.dart God 类等。
