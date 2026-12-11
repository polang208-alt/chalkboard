# 研究计划：go_paint 笔刷渲染器 → 本项目「渲染器可配置 + 粉笔感笔刷」

> 立项：2026-12-11　执行：主 Agent 单人（范围小，不委派）

## 一、用户需求

1. 调查 pub.dev 包 `go_paint`（用户给的链接）里的几个笔刷渲染器实现。
2. 目标 A：把「笔刷渲染器」做成用户可配置项。
3. 目标 B：在本项目现有笔刷之外，增加一支「有粉笔书写感觉」的笔刷。
4. 本轮只要研究（"你研究下"），不改代码。

## 二、假设（未经用户确认，按现状推断）

- 「本项目的几种笔刷」= 粉笔（颜色 × 粗细预设，最多 12 支）+ 板擦；项目里只有一种渲染风格。
- 交付物是调研报告 + 集成方案；是否落盘到 `docs/`、是否开工由用户后续决定。

## 三、时间范围与来源

- 时间：截至 2026-12-11；go_paint 最新稳定版 0.2.1（2026-11-30 发布）。
- 允许来源：用户给的 pub.dev 链接、公开网页搜索、pub.dev 包 API 与归档源码、本项目源码。
- 来源优先级：**归档源码（0.2.1）为准**；搜索摘要只作线索；README 里的宣传语需在源码里核实。

## 四、研究问题与验证方法

| # | 问题 | 验证方法 |
|---|---|---|
| 1 | go_paint 有哪几个渲染器？接口是什么？ | 读 `lib/src/rendering/*.dart` |
| 2 | 各自怎么画（几遍、什么纹理、什么几何）？ | 读 `pencil_renderer.dart` / `crayon_renderer.dart` / `outline_ink_renderer.dart` / `stroke_renderer.dart` |
| 3 | 渲染依赖哪些输入数据（速度 / 压力 / 时间戳）？ | 读 `stroke.dart` / `stroke_point.dart` / 宽度剖面 / `input_processor.dart` |
| 4 | 许可、依赖、平台、维护状态？ | pub API（版本、发布者）+ pub 页面摘要（许可、分数、下载量） |
| 5 | 本项目渲染链路与持久化现状？ | 读 `stroke_renderer.dart` / `textures.dart` / `board_engine.dart` / `chunk_cache.dart` / `board_codec.dart` / `chalk_presets.dart` |
| 6 | 「渲染器可配置」怎么落（数据模型 / 迁移 / UI）？ | 对照 5 的结果设计 |
| 7 | 「粉笔感」笔刷该怎么做？ | 对照 2 的手法 + 粉笔物理特征 |

## 五、检索记录

- `web_extract` 直读 pub.dev 页面与包 API：被工具策略拦截（"Private or local network URLs are not allowed"），未重试同一路径。
- `web_search`：go_paint 渲染器 / 包主页 / changelog / score / license / API 文档（pub.dev 页面摘要）。
- `curl` 取 pub API（版本列表）与归档 `go_paint-0.2.1.tar.gz`（318 KB），解压到会话临时目录（`.box-agent-scratch/`，已 gitignore，不进仓库）。
- GitHub 仓库页直读同样被拦；仓库地址取自 README（`github.com/Dean0502/go_paint`）。

## 六、产出

- 计划：本文件。
- 报告：`research/go-paint-brush-renderer_final.md`。
