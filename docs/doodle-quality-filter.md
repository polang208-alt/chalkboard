# Quick Draw 涂鸦库质量调查与过滤

日期：2026-12-13
范围：`assets/doodles/library.bin` / `index.json`（345 类，随包离线数据）

## 结论

当前库的“参差不齐”不是随机噪声，而是**为凑满每类 80 张而回填了 114 张样本**。
quickdraw_lab 的精选统计（`stats.json`）是 **27,486 张**，其中 8 个类别的合格样本
不足 80；App 库却统一成每类 80，共 **27,600 张**，多出的正好是这 8 类的 114 张。
本次先按原始精选数量删除这 114 张，再人工复核剔除 42 张（13 张长直杂线/双物体 +
29 张不完整/碎片）；随后 JEV 全量复核又删除 198 张；最后按严格三问
（depicts/contour/showable）对每类 top24 取 top12，最终为
**4,140 张 / 176,982 点 / 0.76MB**。

## 现状与抽样口径

- 345 类，原 80 张/类，共 27,600 张，1,234,482 点，5.27MB。
- App 运行时只从每类**前 24 张**里抽样（`DoodleSeed.pickSample`），第 0 张是构建时
  人工 FEATURED；第 24 张之后的样本实际上不会被画到。
- 因此“用户能看到的坏样本”只会来自前 24 张；114 张回填里有 **41 张**位于原始
  前 24，其余 73 张属于不可达尾部。42 张人工剔除则都来自当时的前 24；删后每类
  会从尾部补入同样数量，补入项也已逐一目检。

## 根因：8 个短类别被回填

`quickdraw_lab/stats.json` 记录了每类的 `lines → recognized → pool(640) → kept`。
337 类 `kept = 80`，另外 8 类不足 80：

| 类别 | 精选 kept | App 旧数量 | 回填数 |
|---|---:|---:|---:|
| apple | 72 | 80 | 8 |
| circle | 50 | 80 | 30 |
| door | 72 | 80 | 8 |
| ear | 69 | 80 | 11 |
| lipstick | 77 | 80 | 3 |
| pear | 67 | 80 | 13 |
| square | 55 | 80 | 25 |
| triangle | 64 | 80 | 16 |
| **合计** | **561** | **640** | **114** |

这 8 类正是“简单/容易画重复”的类别：circle / square / triangle 的合格池被去重后
只剩 50 / 55 / 64；apple / pear / ear 去掉多物体和断口后也不足 80。回填样本主要
是重复形状、双物体、断口和杂线，和前 24 张里的坏样本高度重合。

## 过滤方法

脚本：`scripts/filter_doodles.py`；人工剔除清单：`scripts/doodle_manual_drops.json`

1. 解码当前 DQD1 库与 quickdraw_lab 的精选库；
2. 对每个短类别，把当前样本栅格化为 96×96 线稿，计算与精选库样本的对称 chamfer
   距离（对线条粗细、轻微位移不敏感）；
3. 按 `stats.json` 的 `kept` 数量保留距离最近的 N 张；
4. **固定保留原第 0 张 FEATURED**（若它不在最近 N 张内，用 0 替换距离最远的一张）；
5. 保持原始样本顺序，删除其余样本；
6. 对全部前 24 张做“同类参考模板覆盖率”扫描（48×48 栅格、样本膨胀 2px），
   把覆盖率 <0.40 的样本放大到 240–260px 逐张目检；只保留正常极简（line、
   ocean、grass 等），确认删除 29 张缺关键部件/只剩局部的碎片；
7. 综合前两轮人工复核，共 42 张写入 `doodle_manual_drops.json`（索引指过滤前
   的原始库），重建 `library.bin` 并同步 `index.json` 计数。

这不是“按分数重排全部样本”，只在 8 个已知短类别里做**定量裁剪**，再对全库前 24
做**少量、可复核的人工剔除**；其余 337 类不做自动改写。

## 结果

### 8 个短类别

| 类别 | 旧 | 精选回填删除 | 人工复核删除 | 最终 |
|---|---:|---:|---:|---:|
| apple | 80 | 8 | 1 | 71 |
| circle | 80 | 30 | 2 | 48 |
| door | 80 | 8 | 1 | 71 |
| ear | 80 | 11 | 5 | 64 |
| lipstick | 80 | 3 | 1 | 76 |
| pear | 80 | 13 | 0 | 67 |
| square | 80 | 25 | 2 | 53 |
| triangle | 80 | 16 | 6 | 58 |
| **合计** | 640 | **114** | **18** | **508** |

### 其他有人工剔除的类别

| 类别 | 旧 | 新 | 删 | 类别 | 旧 | 新 | 删 |
|---|---:|---:|---:|---|---:|---:|---:|
| asparagus | 80 | 79 | 1 | marker | 80 | 79 | 1 |
| axe | 80 | 79 | 1 | nail | 80 | 79 | 1 |
| baseball bat | 80 | 79 | 1 | octagon | 80 | 79 | 1 |
| drill | 80 | 79 | 1 | pencil | 80 | 79 | 1 |
| finger | 80 | 78 | 2 | potato | 80 | 79 | 1 |
| fork | 80 | 79 | 1 | rifle | 80 | 77 | 3 |
| hockey puck | 80 | 79 | 1 | skateboard | 80 | 79 | 1 |
| leg | 80 | 79 | 1 | trumpet | 80 | 78 | 2 |
| lollipop | 80 | 78 | 2 | wine bottle | 80 | 78 | 2 |

第二轮后全库：345 类 / **27,444 张** / **1,230,421 点** / 5,255,035 B。

说明：删除后每类会从尾部补同样数量的样本进前 24；本轮 29 张 “不完整/碎片”
都来自当时的前 24，删除后又对补入的 29 张尾部样本逐一目检，确认没有新的
明显碎片后才收敛。

## 目检结论

逐类渲染 80 张并按“与精选库距离”排序后人工检查，删除项以以下问题为主：

- **双物体/重复**：apple #20/#26、ear #2/#25/#37、pear #9/#12、triangle #76、
  circle #72/#54/#50、square #71/#22；
- **断口/破形**：door #30、triangle #24/#15、apple #10/#30、pear #55；
- **乱线/涂改**：square #60、pear #30、ear #7/#11、lipstick #13/#15；
- 也删除了少量**本身可用但重复**的样本（如 circle #11/#23/#55、square #14/#19），
  因为目标是恢复到精选数量，而不是保留所有可接受变体。

第二轮把 8 类最终前 24 张放大到 240px 复核，又确认并删除了 13 张：

- **长直杂线**：apple #16、door #17、ear #9/#15/#19、lipstick #17、square #35、
  triangle #18/#21/#23/#25；
- **双物体/断口**：ear #26/#29、triangle #25。

第三轮用“同类参考模板覆盖率”扫全库前 24，低覆盖率（<0.40）逐张放大，确认
删除 29 张真正不完整的碎片；典型如：

- **只剩局部/缺关键部件**：trumpet #2/#8、rifle #0/#1/#17、leg #12、
  fork #10、finger #10/#11、axe #17、wine bottle #6/#14、baseball bat #13；
- **主体外的孤立碎块/双物体**：lollipop #10/#11、skateboard #8、marker #12、
  hockey puck #14、nail #16、pencil #9；
- **主体过小/开口**：circle #17/#18、triangle #15/#23、square #13、octagon #12、
  asparagus #2、potato #3、drill #2。

低覆盖率里也有大量**正常极简**样本被刻意保留：line、ocean、river、grass、
animal migration、rainbow、stairs、snake、string bean 等；它们本来就不该有
封闭轮廓，不能按覆盖率一刀切。

没有发现被删样本是“该类唯一正确画法”的情况；8 个短类别仍保留 48–76 张，最终
前 24 已逐类目检，并对删后补入的 29 张尾部样本再次目检。

## 2026-12 JEV 全量复核（最终）

在 27,444 张上跑 `jev-latest` 全量复核，得到 202 张 delete 建议：

- 用户确认 51 张 P1/P2 全部删除；
- 其余 151 张中删除 147 张，保留 2 张（The Eiffel Tower #8、crocodile #69），
  另 2 张待定（The Eiffel Tower #0、compass #69）；
- 合计再删除 **198 张**，最终 **27,246 张 / 1,223,291 点 / 5,224,349 B**；
- 删后最小类别为 circle 46、square 53、triangle 57，无空类别；
- 2 张原 FEATURED #0（lobster、stop sign）被删除，新 #0 为原第二张；
- 2 张保留 + 2 张待定仍留在库内。

## 2026-12 严格三问 top12（最终）

在每类前 24 张（8,280 张）上跑严格三问：

- `depicts`：是否清晰画的是该物体，而不是乱线/别的东西；
- `contour`：closed / minor_gap / major_missing / scribble；
- `showable`：是否干净完整到可以作为成品涂鸦展示。

综合分 `0.5×depicts + 0.3×contour + 0.2×showable`，每类取 top12：

- 8,280/8,280 完成，0 失败；
- 选出 **4,140 张 / 176,982 点 / 764,445 B**；
- 均分 0.638，最低 0.145；
- top12 中仍有 `depicts<0.5` 581 张、`scribble` 33 张、`major_missing` 22 张；
- 205/345 类的 top12 全部过硬门槛（depicts≥0.5 且非 scribble/major_missing）；
- 7 类（ocean、snowflake、keyboard、blueberry、camouflage、police car、pool）
  top12 均未过硬门槛，但 ocean/snowflake 等属于正常极简/抽象，保留以免类别为空；
- 原 FEATURED #0 仍在 top12 的 168 类会置顶，其余类别的 #0 为评分最高样本。

## 验证

- DQD1 全量回读：345 类 / 4,140 张 / 176,982 点，目录长度、样本数、坐标范围
  全部闭合，0 错误；
- `index.json` 的 `samples` 与二进制逐类一致；
- 保留样本与过滤前**逐字节一致**，只删不重编码内容；
- 8 个短类别的第 0 张 FEATURED 均保留；
- 聚焦测试：`flutter test test/doodle_library_test.dart`（断言 345/4140/176982、
  8 类计数及 rifle/trumpet/leg/finger 的人工剔除结果）。

## 残余风险

- chamfer 距离只是“与精选集形状接近”的代理；覆盖率也不是语义模型，正常极简和
  真碎片之间没有硬边界。本轮只删 <0.40 中逐张确认的 29 张，保守保留边界样本。
- `octagon` 等简单多边形仍有手绘开口（八边形尤其明显）；本次只删了最明确的
  octagon #12，没有把整类开口样本清空。若需要更严格，可对简单多边形加
  “凸包边覆盖率”规则，或提高 `DoodlePath.closeTol` 让渲染端闭合更大的缺口。
- 其余 337 类没有逐张重审，仍可能有零星碎片；人工清单是索引制的，原始库再次
  变更时需要重新核对。
- 后续若想再补到 80/类，应从 quickdraw_lab 的 640 recognized 池里重新过一遍
  原有筛选，而不是直接回填尾部样本。

## 复现

```bash
python scripts/filter_doodles.py \
  --reference-library "C:/Users/Administrator/Documents/涂鸦数据/quickdraw_lab_data/library.bin" \
  --reference-stats   "C:/Users/Administrator/Documents/涂鸦数据/quickdraw_lab_data/stats.json" \
  --manual-drops      scripts/doodle_manual_drops.json \
  --report .box-agent-scratch/doodle_filter_report.json
```

`--dry-run` 只打印变更；`--report` 输出每个类别的删除序号与距离。
