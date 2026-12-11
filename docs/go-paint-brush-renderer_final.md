# go_paint 笔刷渲染器调研：把渲染器做成可配置项 + 增加一支「粉笔感」笔刷

> go_paint 0.2.1 有 4 个实现同一接口 `render(Canvas, Stroke)` 的渲染器（顺滑墨水、几何轮廓墨水、石墨铅笔、蜡笔）；铅笔的「三遍叠加 + 纸纹孔隙着色 + 轮廓法向扰动」最接近粉笔的干介质手感。本项目只有一条渲染路径，所以「渲染器可配置」只需在 `StrokeStyle` 上加一个随笔画持久化的字段、在 `paintStroke` 里分派，所有调用方零改动；粉笔感笔刷建议借鉴其算法自行实现，不引入这个 0.x 早期依赖。

## 1. go_paint 是什么

| 项 | 事实 | 依据 |
|---|---|---|
| 最新版 | 0.2.1（2026-11-30）；序列 0.1.0 → 0.2.0-dev → 0.2.0 → 0.2.1 | pub 包 API |
| 许可 | MIT | pub 页面 |
| 依赖 | 仅 Flutter SDK，无第三方依赖 | pubspec（归档源码） |
| 平台 | Android / iOS / Web / Windows / macOS / Linux，WASM 兼容 | pub 页面 |
| 发布者 | 无认证发布者（unverified uploader） | pub 包 API |
| 热度 | 0.1.0 时期页面数据：160/160 pub points、78 次下载、0 like | pub score 页 |
| 仓库 | github.com/Dean0502/go_paint | README |
| 节奏 | README 承诺月底发布、提前一个月预告 changelog | README |

本环境直读 pub.dev 页面被工具策略拦截；以上来自搜索摘要与 pub 包 API，实现细节全部以官方归档包 `go_paint-0.2.1.tar.gz` 的源码为准。

## 2. 四个渲染器

接口只有一条方法，另有一个可选的清缓存接口：

```dart
abstract class StrokeRenderer { void render(Canvas canvas, Stroke stroke); }
abstract class CacheableStrokeRenderer implements StrokeRenderer { void clearCache(); }
```

| 渲染器 | 画法（0.2.1 源码） | 依赖的输入 |
|---|---|---|
| BasicInkRenderer | 中点二次贝塞尔 + 圆头圆角，恒定线宽 | 位置、基准宽 |
| OutlineInkRenderer | 中心线 → 闭合轮廓多边形 → 纯色填充；可选诊断线 | 位置、宽度剖面 |
| PencilRenderer | ① 轮廓按弧长做高频法向扰动（0.65px / 波长 3.2px）② 纸纹 shader 填充（`srcIn` 着色成笔色）③ 沿中心线的低透明度「粉尘晕」描边 ④ 沿中心线的实色「铅芯」描边；不透明度 = 基准 ± 速度项 ± 压力项（夹在 0.25~0.95） | 位置、压力、速度 |
| CrayonRenderer | 轮廓低频法向扰动（0.65px / 波长 18px）→ 1px 边缘羽化描边（25% 透明度）→ 纯色主体填充；不透明度夹在 0.35~1.0 | 位置、压力、速度 |

支撑它们的共同设施：

- **几何**：`StrokeGeometryBuilder` 把「中心线 + 逐点半径」变成一条闭合轮廓（圆头、圆角），返回 `StrokeOutline`（path、左右边界、中心线、包围盒）。
- **宽度剖面**：铅笔、蜡笔各一套。半径 = 基准宽 × 速度因子 × 压力因子，再做指数平滑和起收笔渐细。铅笔默认值：慢 1.20×、快 0.80×（100~1000 px/s），轻 0.65×、重 1.35×，起笔 4 点渐细到 0.70×。
- **轮廓扰动**：沿「左边界 → 端帽 → 右边界 → 起帽」走一圈，按**弧长**取确定性 hash 噪声沿法向位移，所以增量绘制和一次性重画的结果一致。
- **纸纹**：`PaperGrainTexture` 程序化生成 128px 无缝贴图（纤维团 280 + 短纤维 500 + 齿峰 1400 + 亮点 600，环面包裹），做成世界坐标重复的 `ImageShader`，用 `ColorFilter.mode(color, srcIn)` 着色——效果是「有孔隙的干介质」，不是叠加颗粒。
- **缓存**：每个渲染器一份增量缓存，已完成笔画按 id 缓存（changelog 写明 LRU 上限 500），活跃笔画增量更新。

## 3. 与本项目的差距

| | go_paint | 本项目 |
|---|---|---|
| 采样点 | 位置 / 时间戳 / 压力 / 倾斜 / 方向 / 宽度 / 速度 | 位置 / 压力 |
| 速度来源 | 输入管线 `KinematicsTracker`（px/s） | 没有 |
| 持久化 | `Stroke` 在 0.2.1 里没有 JSON 序列化（README 说「可序列化」，源码里没有） | `BoardCodec` fmt 2：`id/c/w/e/t/s/p/a/pts(dx,dy,pressure)` |
| 渲染入口 | 控制器 + 画布组件 + 双层合成 | 纯函数 `StrokeRenderer.paintStroke(canvas, stroke, complete)` |
| 调用方 | 它的画布 | 实时笔画、模式 1 全量烘焙、模式 2 chunk、缩略图、AI 截图、编辑器预览、基准测试 |
| 现有笔刷 | 4 种 | 1 种：perfect_freehand 轮廓 + 实心底（alpha 205）+ 128px 颗粒 shader 两遍；板擦不画笔迹（矢量擦除） |

结论：接管 go_paint 的画布和控制器既不现实也没必要；它的渲染器是「纯绘制函数」，可以借鉴，也可以用适配器调用。

## 4. 需求一：渲染器做成可配置项

推荐设计：

1. `StrokeStyle` 增加 `BrushKind brush`，默认 `chalk` = 现有渲染，行为完全不变。
2. `StrokeRenderer.paintStroke` 按 `stroke.style.brush` 分派；因为所有路径都走这一个函数，调用方零改动。
3. 持久化：`BoardCodec` 笔画加一个短字段（例：`b`），缺省 = chalk；旧项目和 journal 回放不受影响。
4. 配置粒度：
   - **A（推荐）每支粉笔预设一个笔刷**：`ChalkPreset.brush` + 编辑器加一排选择器；预览本来就走 `paintStroke`，自动跟着变。同一块板可以混用不同笔刷。
   - **B 全局设置**：只影响新笔画（笔刷写在笔画上）。可以作为 A 的默认值来源。
5. AI 落笔、描摹、涂鸦：用固定默认，或跟随当前预设（待定）。
6. 板擦不受影响。

```mermaid
flowchart LR
  P[粉笔预设<br/>颜色·档位·笔刷] --> S[StrokeStyle.brush]
  S --> C[BoardCodec 字段 b<br/>缺省 = chalk]
  S --> R[paintStroke 分派]
  R --> R1[chalk 现有两遍]
  R --> R2[粉笔感 新]
  R --> R3[铅笔 / 蜡笔 / 墨水 可选]
```

## 5. 需求二：粉笔感笔刷

| 粉笔在黑板上的特征 | 做法 | 借鉴对象 |
|---|---|---|
| 边缘毛糙 | 轮廓法向扰动：高频（波长约 3px）+ 低频（约 18px）两层叠加 | 铅笔、蜡笔的 `buildBatchVisualContour` |
| 石板孔隙、干介质空隙 | 用「孔隙」纹理 shader 填充，而不是在实色上叠加颗粒 | `PaperGrainTexture` + `srcIn` 着色 |
| 轻重影响浓淡和宽窄 | 压力 → 半径与不透明度；速度作为可选项 | `PencilWidthProfile`、`computeOpacity` |
| 起收笔干刷 | 起收笔渐细，低压力段降低覆盖 | `taperPoints`、`endTaperFactor` |
| 粉尘晕 | 沿中心线的低透明度宽描边 | 铅笔的 halo |
| 沿笔向的条纹 | 现有 shader 是各向同性的；先不做，或用多条细描边近似 | 无 |

两条实现路径：

- **路径 1（推荐）自行实现**：一个新渲染器约 150 行，复用现有的 perfect_freehand 轮廓，在 `ChalkTextures` 旁加一张「孔隙」贴图。MIT 允许借鉴，保留许可声明即可。
- **路径 2 引入 go_paint + 适配器**：把本项目 `Stroke` 转成 go_paint `Stroke`（速度填 0 或按点距估算），调用铅笔 / 蜡笔渲染器。代价是引入 0.x 早期依赖、数据模型不匹配、按 id 的缓存失效要接，而且新笔画的轮廓风格与现有粉笔不同。

## 6. 风险与注意

- **纯函数 + 世界坐标是硬约束**：模式 1（全量烘焙）与模式 2（chunk）要求像素级一致；噪声必须按弧长或世界坐标确定，不能依赖屏幕空间或绘制顺序。
- **性能**：多遍绘制加 shader 在实时笔画上要实测；烘焙路径每笔只画一次。
- **缓存**：go_paint 按 stroke id 缓存，本项目每次烘焙和重建都重画，收益有限，撤销和擦除后还要失效。
- **迁移**：笔刷字段进 codec 和 journal；默认 chalk 保证旧数据观感不变。
- **速度效果缺数据**：本项目不存时间戳和速度；要「快笔变淡」得改数据模型，或按点距估算。

## 7. 建议阶段

- 阶段 0：渲染器注册表 + `StrokeStyle.brush` + codec 迁移 + 测试（行为不变）。
- 阶段 1：粉笔感笔刷 + 预设编辑器选择器 + 预览。
- 阶段 2（可选）：铅笔 / 蜡笔 / 墨水。

## 8. 待你决定

1. 配置粒度：每支粉笔预设（推荐），还是全局设置？
2. 是否引入 go_paint 依赖（推荐不引入，只借鉴算法）？
3. 粉笔感要不要「速度」效果（需要改数据模型）？
4. AI 落笔、描摹、涂鸦用哪种笔刷？

## 来源

- [go_paint 包主页（pub.dev）](https://pub.dev/packages/go_paint)
- [go_paint 0.1.0 版本页（内置笔刷与自定义笔刷示例）](https://pub.dev/packages/go_paint/versions/0.1.0)
- [go_paint changelog](https://pub.dev/packages/go_paint/changelog)
- [go_paint score](https://pub.dev/packages/go_paint/score)
- [go_paint license](https://pub.dev/packages/go_paint/license)
- [go_paint API 文档](https://pub.dev/documentation/go_paint/latest/go_paint/)
- [PencilRenderer.render 源码（0.1.0 文档）](https://pub.dev/documentation/go_paint/0.1.0/go_paint/PencilRenderer/render.html)
- pub.dev 包 API：`https://pub.dev/api/packages/go_paint`（版本列表、归档地址）
- 归档源码：`https://pub.dev/api/archives/go_paint-0.2.1.tar.gz`（本轮核对实现用）
- 本项目源码：`lib/engine/stroke_renderer.dart`、`lib/engine/textures.dart`、`lib/engine/stroke.dart`、`lib/engine/board_engine.dart`、`lib/infinite/chunk_cache.dart`、`lib/storage/board_codec.dart`、`lib/ui/chalk_presets.dart`、`lib/ui/pages/chalk_edit_sheet.dart`
