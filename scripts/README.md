# 描摹服务端管线（shumu）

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
