# 黑板架构 v2（0.10 收口）

## 为什么要有这一层

过去的迭代在「一张笔画列表 + 整份快照 + 截图喂模型」上不断加功能：
首启保存、AI 读数学、导出、擦除语义都只能在同一层加特例，补丁必然越打越多。
v2 的目标不是再修一个 bug，而是让**下一个能力不需要改核心文档**。

## 分层与不变量

1. **Document Core**
   - `Stroke.id`：稳定身份，跨保存/重启不变；擦除拆段生成新 id。
   - `BoardDocument.revision`：内容/撤销栈变化即 +1，作为语义缓存与 journal 的失效依据。
   - 编辑事件日志（下一批）：`add / remove / replace / transform / clear / restore`，
     内存中可回放；持久化用「快照 + journal」。
   - 不变量：文档只暴露笔画与事件，不依赖 UI/AI/存储。

2. **Persistence**
   - v2 snapshot：`project.json` 的 `fmt=2`，每块板带 `rev`，每条笔画带 `id`。
   - v1 读取无损：缺 id 现场补、rev=0，下次保存写 v2。
   - 下一批：`journal.jsonl` 追加事件；启动 = 最近快照 + 回放 journal；
     快照按事件数/字节数压缩，避免全量重写。
   - 启动合并：会话就绪前用户已落的笔迹，恢复时合并并立即落盘（已实现）。

3. **BoardSemantics**
   - `BoardRegion`：由笔画簇派生，id 为成员笔画 id 集合的稳定散列；
     成员变化才换 id。
   - `BoardSnapshot`：`revision + area + regions`；AI 请求与后续 OCR/公式标注共用。
   - 下一批：区域级 OCR/数学标注作为缓存挂到 region 上，按 revision 失效；
     区域裁剪用于低置信度重读。

4. **AI 契约**
   - `IntentRequest.board` 携带 `BoardSnapshot`；摘要中出现 region id。
   - VLM 负责理解/规划，不负责坐标与 OCR；坐标仍来自笔画/区域。
   - 下一批：数学读板一致性检查（readback 与落笔矛盾 → 区域裁剪重读）。

5. **UI 边界**
   - Home 里仍是 God State（2775 行）；下一批拆成
     `DocumentSessionController / AiIntentController / ExportController`，
     sheet 只做视图，不再直接改文档。

## 已完成

- Stroke 稳定 id；BoardDocument revision（所有变更路径）。
- Codec v2（id + rev）与 v1 无损读取；ProjectData 带 revision。
- BoardRegion / BoardSnapshot；摘要带 region id；区域 id 稳定性测试。
- IntentRequest 带 BoardSnapshot，prompt 写明修订号/区域数。
- 启动恢复合并 + 重试；失败可见提示。
- **Document 事件日志**：add/remove/replace/transform/clear，内存回放。
- **journal.jsonl**：增量追加 + 启动回放 + 按快照 rev 过滤 + 完整保存时清理；
  web 端同协议（localStorage 信封）。
- **首启真根因修复**：空仓库 `listAll()` 对 `const []` 排序会抛异常，
  导致 bootstrap 失败、整场不保存；已加空仓库回归测试。
- **数学读板守卫**：readback 只有数字没有运算符 / 用“两个数字”描述时，
  自动触发逐字符局部重读（strict hint），不再直接执行。
- **导出编排** 已从 Home 抽到 `ui/controllers/export_controller.dart`（渲染/命名/分享/相册）。
- **`SessionController`**：仓库打开、bootstrap、启动笔迹合并、失败重试收进控制器；Home 只注入回调。
- **区域标注缓存**：`RegionAnnotation` 挂 `BoardRegion`，按 revision 整体失效；快照/prompt 可带标注文本。
- **`AiIntentController`**：规划/落笔/取消/传输句柄从 Home 移出；Home 不再直接持有这 4 个字段。
- **AI 意图取消**收进控制器（transport 断开 + 取消永远生效）；规划/执行流程仍在 Home。
- **AI 一步式流程**（规划/取消检查/落笔）已搬进控制器；`_planIntent/_commitIntent` 作为服务回调保留在 Home。
- **数学区域裁剪**：重读按真实区域（笔画簇）裁剪，不再用模型矩形；AI readback 写入区域标注，下一轮 prompt 复用。
- **本地 OCR 区域标注生产者**：整板一次 OCR（反相后识别），按行归属到区域，
  写成 `RegionAnnotation(source: local_ocr)`；只作提示、按 revision 失效；
  打开 AI 输入框时预热模型，未就绪/超时/无文字则跳过，不阻塞主流程。
- **性能收口**：painter 直接监听引擎（不再逐 pointer 事件重建 widget）；
  ImageShader 按颜色缓存；会话恢复推迟到首帧之后；OCR 预热避开弹窗动画；
  缩略图渲染延迟到静默期；无限画布低倍缩放跳过逐块噪点贴图。
  `PerfTrace` 输出 `main → storageReady → runApp → initState → firstFrame →
  session.restored → raster.done`，用于真机/网页定位启动瓶颈。
- 395 个测试通过。

## 下一批（同一里程碑，不插新功能）

1. Home 拆 3 个 controller（先会话与导出，再 AI）。
2. 数学区域裁剪 + 读板一致性检查。
3. Home 拆 controller：导出 → `ExportController`；会话生命周期 → `SessionController`（重试/合并/落盘）；AI 状态与一步式执行流程已收进 `AiIntentController`；Home 只注入 plan/commit/trace。
4. 内置涂鸦/画图质量、本地 OCR 对中文以外的语种覆盖。

## 明确不做（本阶段）

- 不引入本地 UniMERNet/大型数学 OCR；不把 VLM 当 OCR 用。
- 不为「区域分类」再加一个本地大模型；区域提案由笔画簇提供。
- 不在核心未稳定前继续加导出/答题等功能补丁。
