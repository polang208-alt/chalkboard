# 描摹服务端管线（shumu）

- `skeleton-det.py` → shumu `/data/home/bin/`，systemd `skeleton-det`（端口 11440）
- 管线：自适应二值化+彩墨判定 → 闭运算桥接飞白 → 去横线（投影转正+膨胀桥接+长核开运算+安全网）→ skeletonize → 追踪 → 合并+短刺吸附（已禁用：会串字）→ 孤立/长度碎段过滤
- 来源：process.py（手写字体提取经验总结，Dropbox 测试附件/手写字体骨架对比）
- 调参记录：吸附会串字已禁；碎段路径阈值 24 + 孤立密度 <4% 判定点阵点
- OCR 服务：ocr-det.py（11439，RapidOCR）
