# v0.8 规划：基础功能完备 + iOS 设计规范

> 状态：M1–M5 已交付 · 0.8.0（持久化 / 项目管理 / iOS 壳 / 导出分享 / 发布收尾）
> 目标：让"粉笔黑板"从 MVP 演示变成一个**可日常使用的 iOS 应用**——画的东西不丢、多项目管理、随手分享。

---

## 一、现状缺口（摸底结论）

| 能力 | 现状 | 缺口 |
|---|---|---|
| 数据持久化 | 仅设置项（shared_preferences / localStorage）；**笔画数据零持久化**，杀 App 即丢失 | 全部：格式、存储层、自动保存时机 |
| 项目管理 | `projects_page.dart` 是占位页（文案"即将上线"）；仅单一会话 | 全部：模型、CRUD、列表 UI、会话切换 |
| 截图分享/保存 | 无任何出口。但 `BoardCapture` 已实现文档离屏渲染 PNG（AI 的"眼睛"） | 复用渲染 + 接系统分享/相册 |
| UI 规范 | MaterialApp(Material3 dark) + 自绘浮层 + Cupertino 图标混用；Material 对话框/表单 | 系统 Cupertino 化：导航、表单、动作表、触感、44pt 触控、安全区 |
| 有利地基 | `BoardDocument` 是板组/无限画布共享的**唯一事实源**（世界坐标笔画列表）；`snapshot()` 已有 JSON 口径但**有截断**（AI 传输用，400 笔/256 点上限） | 需要无损编解码器，不能直接复用 snapshot |

架构红线（延续既有决策）：文档层不管渲染/视口；引擎层不感知存储；**AI 与人类共用同一提交 API**。存储层将是文档层之下的又一个平行层，不反向侵入。

---

## 二、选型决策

### 2.1 持久化：文件式存储（JSON + PNG 缩略图），不引入数据库

- 数据模型简单：项目 = 板组(板×N) + 无限画布(同一 `BoardDocument`) + 相机 + 元数据。个人规模（几十项目 × 几百笔画），无并发、无复杂查询。
- **避免重蹈 iOS 构建覆辙**：项目刚经历 onnx pod → SPM 迁移之痛；sqflite/Isar 都带原生组件，增加 IPA 构建面。纯文件方案零原生依赖（`path_provider` 为轻量 method channel）。
- 原子写：写 `.tmp` → `rename`，崩溃不损坏旧文件。编解码走 `compute()` 隔离线程（大项目 JSON ~MB 级）。
- 坐标量化到 0.01px + 三位小数，点列紧凑编码；300k 点（极端整板）约 6MB 文件，解析 <100ms（隔离线程，无感）。

### 2.2 新依赖（均轻量、均支持 SPM、iOS 16 目标兼容）

| 包 | 版本 | 用途 | 风险 |
|---|---|---|---|
| `path_provider` | 2.1.6 | App Documents 目录 | 低 |
| `share_plus` | 13.3.1 | 系统分享面板（UIActivityViewController） | 低；M4 一开始就跑一次 CI 验证 SPM 集成 |
| `gal` | 3.0.1 | 存入照片图库 | 低；需 Info.plist 加 `NSPhotoLibraryAddUsageDescription` |

### 2.3 Web 平台策略（次要平台，验收用）

v0.8：web 仅持久化**当前单项目**至 localStorage（>2MB 截断并提示），项目列表/导出/分享在 web 隐藏或降级。IndexedDB 完整支持（idb_shim）留到后续版本。原生端（iOS/Android/桌面）为完整体验。

### 2.4 UI：Cupertino 优先（应用壳），画布保留自定义

- 主壳 `MaterialApp` → `CupertinoApp` + `CupertinoThemeData`（暗色粉笔调色板，SF Pro 系统字体）。
- **画布与浮层工具栏保留自定义**（Procreate/无边记式全屏创作面，HIG 对此无强制）；但触控目标 ≥44×44pt、安全区、关键操作加系统触感（选择/冲击/成功各用对应 `HapticFeedback`）。
- 页面级全面 Cupertino 化：`CupertinoPageRoute`（右滑返回）、大标题导航栏、`CupertinoListSection` 表单、`CupertinoAlertDialog`（破坏性确认走红色 DestructiveAction）、`CupertinoActionSheet`（分享/导出入口）、`CupertinoSlidingSegmentedControl`（模式切换）、`CupertinoContextMenu`/滑动删除（项目卡）。

---

## 三、架构设计

```
lib/
├── storage/                      # 新增：存储层（不 import UI）
│   ├── project_record.dart       # 模型：ProjectRecord / ProjectMeta / BoardMeta
│   ├── board_codec.dart          # 无损编解码 Stroke ⇄ JSON v1（板组+无限画布同口径）
│   ├── project_store.dart        # CRUD：原子写、列表索引、缩略图、按 updatedAt 排序
│   └── project_store_web.dart    # web 单项目 localStorage 实现
├── session/
│   └── project_session.dart      # 新增：会话态 = 当前项目 + 引擎组 + dirty 标记
│                                  #   自动保存（落笔去抖 800ms / 生命周期 pause / 切项目 flush）
└── export/
    └── board_export.dart          # 新增：BoardCapture 放开 author 过滤 → PNG 导出/分享/存相册
```

### 3.1 文件格式 `chalkboard.v1`

```
~/Documents/ChalkboardProjects/
├── index.json                    # [{id, name, updatedAt, boardCount}] 轻量目录
├── {id}/
│   ├── project.json              # 完整笔画数据（fmt 版本号，向前兼容留口）
│   └── thumb.png                 # 列表缩略图（首板内容，写入节流 5s）
```

- 笔画编码沿用 `snapshot()` 字段口径（color/size/eraser/author/sim），但**全量无损**、坐标三位小数。
- 无限画布 = 同一 BoardDocument 口径 + 相机 pan/scale 两个字段。
- 迁移：首次启动把当前会话（若非空）落为第一个项目；否则建空项目"我的黑板"。

### 3.2 保存时机（自动保存策略）

| 触发 | 行为 |
|---|---|
| 笔画提交 | 去抖 800ms 后后台写盘（含缩略图节流 5s） |
| `AppLifecycleState.paused/inactive` | 同步 flush（iOS 杀进程前的最后窗口） |
| 切换项目 / 切模式 | flush 当前再加载目标 |
| 显式操作（删除/清板确认） | 立即落盘 |

### 3.3 项目生命周期

- **新建**：弹 Cupertino 对话框取名，默认名"黑板 11月28日"式时间戳；空板组 1 板 + 空无限画布。
- **列表**：缩略图卡 + 名称 + 板数/笔画数 + 相对时间；下拉刷新；空状态页（HIG Empty State：图标+标题+CTA）；长按/滑动 → 重命名/复制/删除（红字确认）。
- **切换**：flush 旧 → 加载新（引擎重建、chunk 缓存重建）。
- **删除**：移入 iOS"最近删除"式 30 天回收站（目录改名 `.trash-` 前缀）——防误删，超期清理在启动时顺带执行。**【已拍板：保留】**
- **PDF 导出**（多板合成，每板一页）：低优先级，M4 末尾实现（`pdf` 纯 Dart包，无原生依赖）。**【已拍板：低优先级加入】**

### 3.4 导出分享

- 入口：顶栏新增分享图标 → `CupertinoActionSheet`：
  1. **分享当前板**（板组模式）/ **分享整张画布**（无限模式，按内容包围盒）
  2. **存入"照片"**（同图，走 gal + 权限弹窗）
  3. **分享全部板**（多图一次分享）
- **PDF（低优先级）**：多板合成、每板一页，`pdf` 纯 Dart 包 + BoardCapture PNG 拼装，排 M4 主验收之后，不阻塞里程碑。
- 渲染：`BoardCapture` 现有"仅人类笔画"过滤参数化——导出时**含 AI 笔画**；背景走黑板纹理底色，2x/3x DPR。
- PDF（多板合成）与透明背景导出为**后续版本**，本期不做。
  > 已在 v0.9 补上：`BoardExport.buildPdf` / `renderDoc(transparent: true)`，
  > 入口在「更多 → 分享」。

---

## 四、iOS HIG 对照清单（验收用）

- [ ] `CupertinoApp` + 暗色主题，系统字体与 Dynamic Type 跟随
- [ ] 全部页面 `CupertinoPageRoute` 转场 + 边缘右滑返回
- [ ] 大标题导航栏（项目/设置），滚动收起
- [ ] 破坏性操作全部 `CupertinoAlertDialog` 红色确认（清板/删项目）
- [ ] 分享/导出走 `CupertinoActionSheet`；系统分享面板为真原生
- [ ] 触控目标 ≥44×44pt（含顶栏图标按钮、粉笔盒槽位）
- [ ] 安全区：刘海/灵动岛/Home Indicator 不遮挡内容
- [ ] 触感反馈：选粉笔 selection / 落笔切换 impact / 清板/导出成功 notification
- [ ] 空状态、加载骨架（列表首帧）、错误提示统一 `Cupertino` 风格
- [ ] 设置页 `CupertinoListSection` 分组表单 + `CupertinoSwitch`/滑条
- [ ] Info.plist：新增 `NSPhotoLibraryAddUsageDescription`（保存到相册）

---

## 五、里程碑（可独立验收，逐个合并）

### M1 · 数据底座（纯逻辑层，先立真源）
- `board_codec` 无损编解码 + 属性化往返测试（随机笔画 → 编 → 解 → 逐字段相等）
- `project_store` CRUD/原子写/索引/回收站（临时目录单测）
- 交付物：存储层全绿测试；UI 不动
- 规模：M（2 个测试文件 + 3 个源文件）

### M2 · 会话持久化（数据不丢的第一天）
- `project_session` 接入 home.dart：自动保存三时机、首启迁移、杀 App 重启恢复（含多板/无限画布/相机）
- web 单项目 localStorage 兜底
- 验收：**画到一半杀进程，重启全量恢复**（真机手动 + 模拟器 widget 测试）
- 规模：L（home.dart 1568 行是 God-widget，接入须克制：只加 session 挂载点，不大改既有手势机）

### M3 · 项目管理 + iOS 壳改造（两件事同一批 UI 面，合并交付）
- 壳换 `CupertinoApp`；设置页/对话框/动作表 Cupertino 化
- projects_page 重写为真实列表：新建/重命名/复制/删除/切换、缩略图、空状态、触感
- 顶栏/粉笔盒：44pt 触控补齐 + 触感
- 规模：L

### M4 · 导出分享
- `board_export` + share_plus + gal + Info.plist 权限
- 验收：分享面板出真图；存照片成功且出现在图库
- CI 跑一次 IPA 验证三个新包的 SPM 集成
- 规模：M

### M5 · 收尾发布 0.8.0
- 空状态/首次引导文案打磨、App 图标与启动屏核对、版本 0.8.0、全量回归（121 存量 + 新增 ≈40+）、出 IPA

---

## 六、风险与对策

| 风险 | 对策 |
|---|---|
| home.dart God-widget，M2/M3 改动易伤手势机 | 只加挂载点不搬逻辑；每步跑全量测试；手势回归清单（双指切板/轻点呼出/助手拖动）人工过一遍 |
| 新包 SPM 集成再出 iOS 构建问题 | M4 开工即跑 CI 打 IPA 冒烟；share_plus 13 / gal 3 / path_provider 2.1 均已声明 SPM 支持 |
| 大项目保存卡 UI | 编解码全部 `compute()`；写盘节流；index 与正文分离使列表永不解析全量数据 |
| localStorage 5MB 上限（web） | 超限静默放弃保存 + 一次性提示；不阻塞原生 |
| 缩略图频繁重渲染耗电 | 节流 5s + 仅在"有新笔画"时重生成；列表用 index 缓存的 boardCount，不触文件 |

---

## 七、测试增量

- `board_codec_test`：往返一致性、截断边界（0 笔/0 点）、版本号容错
- `project_store_test`：CRUD/原子性（写一半抛异常不改旧文件）/回收站/排序
- `project_session_test`：去抖触发、生命周期 flush、切项目脏检查
- `board_export_test`：尺寸/DPR/含 AI 笔画/PNG 头校验
- `projects_page_test`：空状态/列表项/新建对话框/删除确认（widget 级）
