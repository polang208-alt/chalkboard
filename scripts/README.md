# 描摹服务端管线（shumu）

## 本地/远程分工（v0.7.6）

- **iOS/Android 临摹**：应用内本地推理——`flutter_onnxruntime` 插件
  （全平台 ONNX 包装，原生库安装期自动拉取，无需手动 pod/gradle）+
  `assets/models/lshdib_int8.onnx`（INT8，24MB，由
  `scripts/quantize_lshdib.py` 从 fp32 量化，全样本掩码 IoU ≥0.95）。
  接线在 `lib/trace/local_skeleton.dart`：解码≤1024 → RGBA→CHW 预处理
  （Dart 纯函数，有单测）→ 插件推理 → 掩码>0.5 上采样 → 复用
  `SkeletonTrace` 完整管线（inkMask 参数）。
- **web 临摹 / OCR 誊写识别**：web 有意走远程（24MB wasm 下载 + wasm
  推理过慢，不划算）；OCR 暂无本地实现。端点在设置页可自定义，
  常量默认值在 `lib/trace/endpoints.dart`。服务不可达时：临摹降级
  本地 Otsu 兜底，誊写降级为临摹。
- **誊写字形**：汉字 = Make Me a Hanzi 笔画中线（medians.bin，随包），
  标点/数字 = 自绘粉笔笔画（`lib/trace/punct_strokes.dart`）；
  不使用任何字体，除 OCR 外完全离线。

## skeleton-det.py（端口 11440，公网入口经 instabox 子域）

systemd 单元 `skeleton-det`，部署到 `/data/home/bin/`。

- **墨迹判定（唯一入口）**：LS-HDIB（ResNet34-U-Net，ONNX CPU，
  `/data/home/models/lshdib_unet.onnx`），长边 ≤1024 推理、prob>0.5 上采样回
  工作分辨率。会话缺失/损坏才回退极简 Otsu（单点降级，非并行方案）。
- 后续管线：掩码碎点/贴边残块清理 → 投影倾斜角（仅返回 `skew`，不再参与去线）
  → `_remove_rules`（转正后长程开运算删贯穿横线/格线，覆盖率门限 70%）→
  skeletonize → 剪刺 → `junction_merge` + `gap_merge` → RDP 简化 +
  distanceTransform 逐点宽度。
- **轮廓/中心线单一规则**：`sk_ink`（中心线长/墨迹面积）< 0.03 才走轮廓——
  模型掩码实测 0.05~0.21，普通字不触发，仅极端实心块兜底。
- 调用契约：`POST /skeleton {"image": <b64>, "max_side": 1600}` →
  `{"w","h","skew","strokes":[{"points":[[x,y,width],…]}],"outline","sk_ink","ink_ratio"}`。
  `outline` 三态：null=自动 / true/false 强制（字符串 "false" 按假处理）。

## ocr-det.py（端口 11439）

RapidOCR（PP-OCR onnxruntime）。`POST /ocr {"image": <b64>}` →
`{"lines": n, "boxes": [{"points": [[x,y]×4], "text", "score"}]}`。

## build_hanzi_medians.py（构建期，不部署）

从 Make Me a Hanzi `graphics.txt` 生成 `assets/hanzi/medians.bin`
（9574 字 / 2.8MB，二进制格式见脚本头注释）。数据为 Arphic 字形派生，
按 Arphic Public License 1999 分发（NOTICE + 全文随 app 展示）。

## 客户端接线（对应关系）

- 临摹：图片 → `/skeleton` → 世界坐标笔画（`lib/trace/remote_skeleton.dart`）
- 誊写：OCR `/ocr` → 查 medians.bin 生成粉笔笔画（`lib/trace/hanzi_strokes.dart`），
  未收录字回退字体位图 → `/skeleton` 或本地骨架化
- 端点常量集中在 `lib/trace/endpoints.dart`（盒子重建后只改这一处）
