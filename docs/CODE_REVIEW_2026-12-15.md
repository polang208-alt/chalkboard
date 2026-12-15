# 代码审查报告（2026-12-15）

> 范围：全项目 `lib/`（118 个 Dart 文件 / 27,752 行，不含 vendored `freehand`）。
> 方法：三个子系统并行只读审查（核心引擎/存储、AI 与绘画链路、UI 壳层与交互），主审对全部 HIGH 项逐条回读代码核验；本轮未修改生产代码。
> 基线（丢弃涂鸦未提交改动后，HEAD `c77e467`）：`flutter test` **611 项通过**（1 项跳过）；`flutter analyze` 无 error。
> 标注「已核验」= 主审读过对应源码；其余为子审查按代码链路判断，未逐条复现。

## 一、必须修（HIGH）

| # | 问题 | 位置 | 依据 / 影响 | 建议 |
|---|---|---|---|---|
| 1 | **SVG path 在 `Z` 后出现数字会让解析器死循环**（同步卡死 UI） | `lib/trace/svg_path.dart:104-118`、`300-307` | 已核验：`Z` 分支 `continue` 后 `cmd` 仍是 `Z`；若下一个 token 是数字，进 `switch` 的 `default`，`_argCount('Z') == 0` → `i += 0; continue` 原地循环；模型输出不可信路径（如 `…Z 0`）即可触发，`SvgSketch` 的 try/catch 捕不到 | 保证循环每轮至少消费一个 token（default 里 `i = math.max(i + 1, i + _argCount(C))`），或 `Z` 后把 `cmd` 清空；另加 token 数上限 |
| 2 | **自动保存：落盘期间的新编辑被 `_dirty=false` 覆盖丢失；失败后不重试** | `lib/session/project_session.dart:267-305` | 已核验：`capture()/_drainAll()` 后 `await repo.save/appendJournal`，期间新落笔会置 `_dirty=true` 并把事件放进 doc 的 `_pendingEvents`；await 返回后 295-296 行无条件清 `_dirty/_firstDirty`，下次 `_doFlush` 因 `!_dirty && _pendingJournal.isEmpty` 直接 return → 停笔后杀进程丢笔迹。catch 里只置 `_dirty=true` 没有重新挂定时器，「将重试」未实现 | 记录写入前的文档 revision，只有期间无新变更才清脏；落盘后再检查 `drainEvents` 是否有新事件并重新标脏；catch 中 `Timer(退避, _fireFlush)` 重挂 |
| 3 | **一个损坏的孤儿目录让整个项目仓库打不开** | `lib/storage/project_store.dart:238-253` | 已核验：`reconcile` 对孤儿目录 `await _metaOfOrphan(name)` → `load(id)`，`project.json` 损坏/版本未知时抛 `ProjectStoreException` 且此处无 try/catch → `open()` 失败；`SessionController.start` 重试 3 次后放弃，所有正常项目都不可访问 | 孤儿解析包 try/catch，坏目录跳过或移入隔离区，不阻断 `open` |
| 4 | **DPR 变化时直接丢弃旧 ChunkCache，其中的 `ui.Image` 未释放** | `lib/infinite/infinite_engine.dart:40-45` | 已核验：`setViewport` 在 `cache!.renderDpr != dpr` 时直接 `cache = ChunkCache(...)`，旧缓存没有 `invalidateAll()`；最多泄漏 48 张 chunk 位图（`dispose()` 里有 `invalidateAll`，这里是漏的） | 替换前 `cache?.invalidateAll()`；给 `ChunkCache` 加 `dispose()` |
| 5 | **切项目后 350ms 内缩略图会写到旧项目** | `lib/ui/home.dart:1169-1185` | 已核验：`_onSessionSaved(rec)` 延时 350ms 后取**当前** `_firstNonEmptyDoc()`，却写入 `rec.meta.id`（旧项目 id） | 延时前捕获与 `rec` 对应的文档快照，或写入前校验 `rec.meta.id == _session?.currentId` |
| 6 | **`beginImport/endImport` 在 `await` 期间用可变的 `_page` / `_mode`，收尾可能打到错误引擎** | `lib/ui/home.dart:1231,1263`、`2592,2623` | 已核验：`_applyTraceResult` / `_writeIntentStrokes` 开始时 `_engines[_page].beginImport()`，`finally` 里重新按当前 `_page`/`_mode` 调 `endImport()`；写入期间翻板/切模式 → 原引擎永远 `_importing=true`（之后只节流烘焙）、画布残留旧栅格 | 进入时固定 `final engine = _mode == StudioMode.paged ? _engines[_page] : null;`，`finally` 用同一引用 |
| 7 | **设置页「测试连接」`await` 后直接 `setState`，无 `mounted` 检查** | `lib/ui/pages/settings_page.dart:119-130` | 已核验：`_test()` 在 `await HttpAiTransport(cfg).ping()` 后 121、127 行直接 `setState`，只有 finally 判了 `mounted` —— 请求返回前返回上一页会 `setState() called after dispose()` | 121、127 行前加 `if (!mounted) return;` |
| 8 | **`SessionController.start()` await 后无 disposed 检查；`home.dispose` 未调用 `_sessionCtl.dispose()`** | `lib/ui/controllers/session_controller.dart:66-67,92-102` + `lib/ui/home.dart:245` | 已核验：State 在启动/重试窗口内销毁后，`onRestore` 仍会给新文档挂监听并起自动保存计时器，永不释放；`_retry` 的 2s 延时也不可取消 | 加 `_disposed` 标志（start/retry 回调入口短路）；`home.dispose()` 调用 `_sessionCtl.dispose()`；`onRestore` 先查 `mounted` |

## 二、应修（MEDIUM）

| # | 问题 | 位置 | 影响 / 建议 |
|---|---|---|---|
| 9 | 取消状态不贯穿重试 / 二阶段 | `lib/ui/controllers/ai_intent_controller.dart:139-143`、`lib/ai/intent_transport.dart:159` | `requestCancel` 只取消当前 transport；Home 仍会持局部 transport 发起「关思考重试 / 重述 / 放大重读」，`planFor` 首行还重置 `_cancelled=false`；截图/OCR 阶段取消无效。建议每次 run 一个不可重置的取消令牌，Home 每次请求前检查 |
| 10 | `clear()` 运行中复位 `cancelRequested` 且不取消传输 | `lib/ui/controllers/ai_intent_controller.dart:145-150` | 正在跑的循环读到 `isCancelled()==false` 会继续；`busy` 变 false 还能并发启动第二个 run。建议先 `requestCancel()` 再用 runId 让旧闭包失效 |
| 11 | HTTP 200 但响应非 JSON 被当成「模型格式错」 | `lib/ai/http_ai_transport.dart:105-108`、`lib/ai/intent_transport.dart:229` | 代理 HTML/错路径时走重述 → 再失败 → `IntentRejected`，连画物体走本地兜底的机会也被拒绝。建议把响应解析失败归为传输异常（`AiHttpException`），走「AI 不可用」分支 |
| 12 | 循环进度判定失真 | `lib/ai/intent_loop.dart:144,152-156` | `viewChanged` 只看 `navigation.isNotEmpty`（板组被忽略的 focus/fit、越界切板也算进展）；纯 move 无 label 时 `strokesWritten=0` 被算成无进展，连续两次即错误终止循环。建议 commit 返回结构化进展 |
| 13 | `commit` 异常未捕获；控制器无 try/finally | `lib/ai/intent_loop.dart:135`、`ai_intent_controller.dart:110-135` | Home 用 `unawaited(_runIntent(...))` 调用，异常成为未处理异步异常且状态不复位。建议 try/catch + trace「落笔失败」，控制器 finally 复位 |
| 14 | 多种非法动作静默丢弃，违反「绝不静默丢弃、告警必须展示」契约 | `lib/ai/intent_plan.dart:614-638`、`497` | move / box / underline / arrow / divide 缺字段或尺寸不足直接 `return null` 无 warning；非 Map 元素也无告警。建议逐分支 `warnings.add` |
| 15 | `_repairJson` 不区分字符串内外，全局替换中文引号 | `lib/ai/intent_plan.dart:686-695` | readback/note 中的 “…” 被换成 `"`，修复后的 JSON 仍解析失败或文本被篡改。建议字符串感知的修复，或不改引号只去尾逗号 |
| 16 | `LocalOcr` 原生图形资源泄漏 | `lib/trace/local_ocr.dart:422-426,429-436` | `_imageFromRgba` 的 buffer/descriptor/codec 与 `_transformRgba` 的 Picture 均未 dispose；每次识别逐行累计。建议 try/finally 逐级 dispose |
| 17 | 本地兜底/场景路由把否定词抹掉 | `lib/draw/doodle_router.dart:186-202` | `_normalize` 直接删「不要/别画/没有」→「画猫不要狗」会把猫和狗都画出来。建议按否定词切分并加入排除集 |
| 18 | `switchTo` 无法感知 flush 失败/跳过 | `lib/session/project_session.dart:194-208` | `_doFlush` 吞掉异常且板擦进行中会推迟；切换后 `watch()` 清空 `_pendingJournal` → 旧项目待写事件丢失。建议 flush 返回成功与否，`watch` 不丢弃未持久化事件 |
| 19 | 重入 `beginBatch()` 覆盖批次状态 | `lib/document/board_document.dart:259-265` | 批量期间提交的 AI 笔画失去撤销记录；`_applyTraceResult` 与 `_commitIntent` 的异步等待可能交错。建议嵌套计数或先结算 |
| 20 | `InfiniteEngine.dispose` 无条件 dispose 注入的 doc/camera | `lib/infinite/infinite_engine.dart:150-163` | 外部注入共享时会被一并销毁（与 `BoardEngine` 只摘钩子的所有权语义相反）。建议记录 `_ownsDoc/_ownsCam` |
| 21 | 颜色 shader 静态缓存无上限、永不释放 | `lib/engine/textures.dart:8-51` | HSL 滑条每拖出唯一颜色就永久保留一张 128×128 `ui.Image` + `ImageShader`。建议 LRU 上限 + 淘汰 dispose，或按 alpha 复用单张纹理 |
| 22 | web 端 localStorage 超预算静默放弃写入 | `lib/storage/web_project_store.dart:78-94` | Future 正常完成 → 会话清 `_pendingJournal`/`_dirty`，刷新后该次及后续保存全丢且无提示。建议抛 `ProjectStoreException` |
| 23 | `applyEvents` 重建笔画但不触发引擎钩子 | `lib/document/board_document.dart:670-687` | 位图 / ChunkCache 不会失效（当前 lib 内只有定义未被调用，属潜在雷）。建议补 `onCleared`/`onStrokesRestored` |
| 24 | `watch()` 清 `_pendingJournal` 不同时标脏 | `lib/session/project_session.dart:59-82` | 加板（`_addBoard`）只 `_rewatchSession`，不置 `_dirty`，新板数要等下次落笔才落盘 |
| 25 | 项目页 `_reload()` 无 try/catch | `lib/ui/pages/projects_page.dart:90-98` | 磁盘异常 → 未捕获异步异常且 `_loading` 永远 true |
| 26 | 涂鸦 sheet 回落路径 pop 后立刻 open intent sheet | `lib/ui/home.dart:635-640` | 两层 modal 叠加（原生路径已做等待，回落路径没有，违反本文件自己的约束） |
| 27 | `if (kIsWeb && …)` 嵌套在 `if (!kIsWeb)` 内，永假死分支 | `lib/ui/home.dart:1608-1612` | web 选韩文时的提示永不显示，且继续走远程 OCR |
| 28 | 启动窗口只切模式/翻板会被回退 | `lib/ui/home.dart:1107,1140-1145` | `StartupInk.hasInk` 只看笔画；`pending!=null` 时其它现场状态被磁盘记录覆盖 |
| 29 | 原生面板 `intent.openSettings` 路由时序 | `lib/ui/home.dart:1931-1936` + `lib/ui/sheets/sheet_app.dart:225-229` | 主 app 在 sheet 仍呈现时 push 设置页，随后 sheet 才关——两步路由交错；与回落路径（先 pop 再 push）不一致 |
| 30 | 助手模式第二指落下会重置宿主拖板基线 | `lib/ui/gestures/pointer_arbiter.dart:183-188` + `home.dart:965-971` | `down()` 未排除 `_assistActive`，每根新触点都再次 `onAssistDown`，`_assistDragX/_assistDragPage` 被清零 |

## 三、低风险 / 建议（LOW）

| # | 问题 | 位置 |
|---|---|---|
| 31 | `board_capture` 的 `rec.endRecording()` Picture 未 dispose | `lib/ai/board_capture.dart:108,151` |
| 32 | `AiConfig.fromJson` 任一字段类型异常会丢弃整份配置 | `lib/ai/ai_config.dart:88-93,97-104` |
| 33 | `_traceTimer` 创建后未在 `dispose()` 取消；`_restoreProject` 未先摘旧 `_watchedDoc` 监听 | `lib/ui/home.dart:110,1202-1205` |
| 34 | 项目页缩略图 `FutureBuilder(future: readThumb(id))` 每次 setState 重新读盘并闪占位 | `lib/ui/pages/projects_page.dart:459-470` |
| 35 | `appendJournal` 先写 journal 再写 index（index 失败重试会重复追加，虽已有按 id 幂等）；导入坐标无界会让网格键爆炸 | `lib/storage/project_store.dart:343-351`、`lib/storage/board_codec.dart:43-70` |

## 四、建议修复顺序

1. **数据安全**：#2（自动保存丢编辑）、#3（孤儿目录锁死仓库）、#4（图片泄漏）、#6（import 收尾错引擎）、#5（缩略图写错项目）
2. **卡死 / 崩溃**：#1（SVG 死循环，几行即可修）、#7（setState after dispose）、#8（会话启动竞态）
3. **AI 链路**：#9 / #10（取消失效）、#11（HTTP 非 JSON 误归因）、#12 / #13（循环进展与异常）、#14 / #15（静默丢弃 / repairJson）
4. 其余 MEDIUM / LOW 按迭代处理

## 五、已检查且未发现问题的部分

- `lib/ui/gestures/pointer_arbiter.dart` 主体状态机（除 #30 的助手重入）与对应 10 项单元测试一致；`intent_plan.dart` 的 goal/动作白名单与校验闸门自洽（除 #14/#15）。
- `lib/engine/board_engine.dart` 的烘焙钩子与 `BoardDocument` 的提交/撤销契约一致；`intent_loop.dart` 的 6 步 / 90 秒 / 无进展预算逻辑有 8 项单测覆盖。
- `lib/ui/chrome/*`、`lib/ui/sheets/sheet_app.dart` 的面板预热/重取逻辑（前几轮已修并加测试）未发现回归。
