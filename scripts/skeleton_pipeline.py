#!/usr/bin/env python3
"""骨架化提取管线 v3.

唯一墨迹判定（LS-HDIB ResNet34-U-Net，ONNX CPU）：
- 长边≤1024 推理，概率图（prob>0.5）上采样回工作分辨率；
- 极轻去噪（碎点 + 贴边小残块）后直接进 转正/去横线/skeletonize；
- 模型会话缺失时才用极简 Otsu 兜底（单点降级，不是并行方案）。
后续统一为：去线（长直线转正 + 细长带删除）→ 骨架 → 单一 sk_ink 规则
选 轮廓/中心线 → 断笔拼接 → 简化/宽度。
"""
import math
import os
import sys
import threading

import cv2
import numpy as np
from skimage.morphology import skeletonize

sys.path.insert(0, "/data/home/bin")
from junction_merge import full_merge

MODEL_PATH = os.environ.get("LSHDIB_MODEL", "/data/home/models/lshdib_unet.onnx")
MODEL_THR = 0.5
MODEL_SIDE = 1024
# 中心线长度 / 墨迹面积 < 该值 → 极端实心块，改描轮廓。
# 实测（模型掩码）：粗毛笔字 青海 0.079、粗线条 猫 0.050、细字 0.10~0.21；
# 青海在 390 宽下中心线比轮廓更饱满，故 0.03 只作实心块兜底，不自动触发。
OUTLINE_SK_INK = 0.03
_SESSION = None
_SESSION_LOCK = threading.Lock()
_INFER_LOCK = threading.Lock()


def _get_session():
    """懒加载 ONNX 会话；任何失败返回 None（extract 走 Otsu 兜底）。"""
    global _SESSION
    if _SESSION is not None:  # False = 已知加载失败，直接降级
        return _SESSION or None
    with _SESSION_LOCK:  # 并发首请求只加载一份（97MB，双载浪费内存）
        if _SESSION is None:
            try:
                import onnxruntime as ort
                so = ort.SessionOptions()
                so.intra_op_num_threads = 2
                so.inter_op_num_threads = 1
                _SESSION = ort.InferenceSession(
                    MODEL_PATH, sess_options=so, providers=["CPUExecutionProvider"])
                print(f"[lshdib] loaded {MODEL_PATH}", flush=True)
            except Exception as e:  # noqa: BLE001 - 缺失/损坏都降级
                _SESSION = False
                print(f"[lshdib] load failed: {e}", flush=True)
    return _SESSION or None


def _model_mask(bgr):
    """LS-HDIB 墨迹概率 → uint8 二值掩码（RGB/255，不做 ImageNet 归一化）。"""
    sess = _get_session()
    if sess is None:
        return None
    H, W = bgr.shape[:2]
    s = min(1.0, MODEL_SIDE / float(max(H, W)))
    small = (cv2.resize(bgr, (max(1, int(round(W * s))), max(1, int(round(H * s)))),
                        interpolation=cv2.INTER_AREA) if s < 1.0 else bgr)
    h, w = small.shape[:2]
    ph, pw = (-h) % 32, (-w) % 32
    if ph or pw:
        small = cv2.copyMakeBorder(small, 0, ph, 0, pw, cv2.BORDER_REPLICATE)
    rgb = cv2.cvtColor(small, cv2.COLOR_BGR2RGB).astype(np.float32) / 255.0
    x = np.transpose(rgb, (2, 0, 1))[None]
    with _INFER_LOCK:
        out = sess.run(None, {sess.get_inputs()[0].name: x})[0]
    prob = np.asarray(out).reshape(h + ph, w + pw)[:h, :w]
    prob = cv2.resize(prob, (W, H), interpolation=cv2.INTER_LINEAR)
    return (prob > MODEL_THR).astype(np.uint8) * 255


def _otsu_mask(bgr):
    """仅模型不可用时的极简兜底：局部纸底归一化 + Otsu。"""
    gray = cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY)
    k = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (31, 31))
    if float(np.median(gray)) >= 128.0:
        bg = cv2.morphologyEx(gray, cv2.MORPH_CLOSE, k)
        diff = cv2.subtract(bg, gray)
    else:
        bg = cv2.morphologyEx(gray, cv2.MORPH_OPEN, k)
        diff = cv2.subtract(gray, bg)
    _, ink = cv2.threshold(diff, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)
    return ink


def trace_strokes(skel, min_len=6):
    h, w = skel.shape

    def nb(x, y):
        n = 0
        for dy in range(-1, 2):
            for dx in range(-1, 2):
                if dx == 0 and dy == 0:
                    continue
                nx, ny = x + dx, y + dy
                if 0 <= nx < w and 0 <= ny < h and skel[ny, nx]:
                    n += 1
        return n

    ends, nodes = [], []
    for y in range(1, h - 1):
        for x in range(1, w - 1):
            if skel[y, x]:
                n = nb(x, y)
                if n == 1:
                    ends.append((x, y))
                if n >= 3:
                    nodes.append((x, y))

    visited = np.zeros_like(skel, dtype=bool)
    strokes = []

    def walk(x0, y0):
        path = [(x0, y0)]
        visited[y0, x0] = True
        x, y = x0, y0
        while True:
            cands = []
            for dy in range(-1, 2):
                for dx in range(-1, 2):
                    if dx == 0 and dy == 0:
                        continue
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < w and 0 <= ny < h and skel[ny, nx] and not visited[ny, nx]:
                        cands.append((nx, ny))
            if not cands:
                break
            best = None
            if len(path) >= 2:
                px0, py0 = x - path[-2][0], y - path[-2][1]
                pl = math.hypot(px0, py0)
                if pl > 0.001:
                    ux, uy = px0 / pl, py0 / pl
                    bc = -0.999
                    for c in cands:
                        vx, vy = c[0] - x, c[1] - y
                        vl = math.hypot(vx, vy)
                        if vl < 0.001:
                            continue
                        cos = (vx * ux + vy * uy) / vl
                        if cos > bc:
                            bc = cos
                            best = c
            nxt = best if best else cands[0]
            visited[nxt[1], nxt[0]] = True
            path.append(nxt)
            x, y = nxt
        if len(path) >= min_len:
            strokes.append(path)

    for (ex, ey) in ends:
        if not visited[ey, ex]:
            walk(ex, ey)
    for (nx, ny) in nodes:
        for dy in range(-1, 2):
            for dx in range(-1, 2):
                if dx == 0 and dy == 0:
                    continue
                c = (nx + dx, ny + dy)
                if 0 <= c[0] < w and 0 <= c[1] < h and skel[c[1], c[0]] and not visited[c[1], c[0]]:
                    walk(c[0], c[1])
    for y in range(h):
        for x in range(w):
            if skel[y, x] and not visited[y, x]:
                walk(x, y)
    return strokes


def smooth(points, rounds=2):
    cur = points[:]
    for _ in range(rounds):
        if len(cur) < 3:
            return cur
        out = [cur[0]]
        for i in range(1, len(cur) - 1):
            out.append((round((cur[i - 1][0] + cur[i][0] + cur[i + 1][0]) / 3, 1),
                        round((cur[i - 1][1] + cur[i][1] + cur[i + 1][1]) / 3, 1)))
        out.append(cur[-1])
        cur = out
    return cur


def rdp(points, eps):
    if len(points) < 3:
        return points
    keep = [False] * len(points)
    keep[0] = keep[-1] = True
    stack = [(0, len(points) - 1)]
    while stack:
        a, b = stack.pop()
        if b <= a + 1:
            continue
        p, q = points[a], points[b]
        dx, dy = q[0] - p[0], q[1] - p[1]
        l = math.hypot(dx, dy) or 1e-9
        md, mi = -1, -1
        for i in range(a + 1, b):
            t = points[i]
            d = abs(dx * (t[1] - p[1]) - dy * (t[0] - p[0])) / l
            if d > md:
                md, mi = d, i
        if md > eps and mi > 0:
            keep[mi] = True
            stack.append((a, mi))
            stack.append((mi, b))
    return [p for p, k in zip(points, keep) if k]


def _prune(sk, W, H, max_spur):
    def nbcount(sk_, x, y):
        c = 0
        for dy_ in (-1, 0, 1):
            for dx_ in (-1, 0, 1):
                if dx_ == 0 and dy_ == 0:
                    continue
                nx_, ny_ = x + dx_, y + dy_
                if 0 <= nx_ < W and 0 <= ny_ < H and sk_[ny_, nx_]:
                    c += 1
        return c

    sk_ = sk.copy()
    changed = True
    while changed:
        changed = False
        ys_, xs_ = np.where(sk_)
        done = set()
        for y0_, x0_ in zip(ys_, xs_):
            if (x0_, y0_) in done or nbcount(sk_, x0_, y0_) != 1:
                continue
            branch = [(x0_, y0_)]
            done.add((x0_, y0_))
            cx_, cy_ = x0_, y0_
            px_, py_ = -1, -1
            is_spur = False
            for _ in range(max_spur):
                nxt = None
                cnt = 0
                for dy_ in (-1, 0, 1):
                    for dx_ in (-1, 0, 1):
                        if dx_ == 0 and dy_ == 0:
                            continue
                        nx_, ny_ = cx_ + dx_, cy_ + dy_
                        if not (0 <= nx_ < W and 0 <= ny_ < H):
                            continue
                        if nx_ == px_ and ny_ == py_:
                            continue
                        if (nx_, ny_) in branch:
                            continue
                        if sk_[ny_, nx_]:
                            nxt = (nx_, ny_)
                            cnt += 1
                if cnt != 1:
                    if nbcount(sk_, cx_, cy_) >= 3:
                        is_spur = True
                    break
                branch.append(nxt)
                done.add(nxt)
                px_, py_ = cx_, cy_
                cx_, cy_ = nxt
            if is_spur:
                for bx_, by_ in branch:
                    sk_[by_, bx_] = False
                changed = True
    return sk_


def _out_dir(s, end):
    if len(s) < 2:
        return None
    if end == 1:
        p, q = s[-1], s[-2]
    else:
        p, q = s[0], s[1]
    vx, vy = p[0] - q[0], p[1] - q[1]
    l = math.hypot(vx, vy) or 1e-9
    return (vx / l, vy / l)


def _gap_links(cur, max_gap, cos_min):
    keys = []
    coord, dirs = {}, {}
    for i, s in enumerate(cur):
        if len(s) < 2:
            continue
        for e in (0, 1):
            k = (i, e)
            keys.append(k)
            coord[k] = s[0] if e == 0 else s[-1]
            dirs[k] = _out_dir(s, e)
    cand = []
    for ai in range(len(keys)):
        ka = keys[ai]
        i, _ = ka
        pa, da = coord[ka], dirs[ka]
        if da is None:
            continue
        for bi in range(ai + 1, len(keys)):
            kb = keys[bi]
            j, _ = kb
            if i == j:
                continue
            pb, db = coord[kb], dirs[kb]
            if db is None:
                continue
            dx, dy = pb[0] - pa[0], pb[1] - pa[1]
            d = math.hypot(dx, dy)
            if d > max_gap or d < 0.01:
                continue
            gx, gy = dx / d, dy / d
            c1 = da[0] * gx + da[1] * gy
            c2 = -(db[0] * gx + db[1] * gy)
            score = min(c1, c2)
            if score >= cos_min:
                cand.append((score - 0.02 * d, ka, kb))
    cand.sort(key=lambda x: -x[0])
    link, used = {}, set()
    for _, ka, kb in cand:
        if ka in used or kb in used:
            continue
        link[ka] = kb
        link[kb] = ka
        used.add(ka)
        used.add(kb)
    return link


def _assemble(cur, link, start):
    pts = list(cur[start])
    used = {start}
    cs, ce = start, 1
    while (cs, ce) in link:
        ns, ne = link[(cs, ce)]
        if ns in used:
            break
        seg = cur[ns]
        seq = seg if ne == 0 else seg[::-1]
        pts.extend(seq[1:])
        used.add(ns)
        cs, ce = ns, 1 - ne
    cs, ce = start, 0
    while (cs, ce) in link:
        ns, ne = link[(cs, ce)]
        if ns in used:
            break
        seg = cur[ns]
        seq = seg if ne == 1 else seg[::-1]
        pts = seq[:-1] + pts
        used.add(ns)
        cs, ce = ns, 1 - ne
    return pts, used


def gap_merge(strokes, max_gap=10.0, cos_min=0.3, rounds=3):
    cur = [list(s) for s in strokes]
    for _ in range(rounds):
        if len(cur) < 2:
            break
        link = _gap_links(cur, max_gap, cos_min)
        if not link:
            break
        seen, new = set(), []
        for i in range(len(cur)):
            if i in seen:
                continue
            pts, used = _assemble(cur, link, i)
            seen |= used
            new.append(pts)
        cur = new
    return cur


def _rotate(b, ang, W, H):
    M = cv2.getRotationMatrix2D((W / 2, H / 2), ang, 1)
    return cv2.warpAffine(b, M, (W, H), flags=cv2.INTER_NEAREST, borderValue=0)


def _remove_rules(ink, W, H, ang):
    """删除贯穿页面的长直线（横线/格线/页边）：转正后按方向做长程开运算。

    仅在存在整行/整列长墨线（占边长 ≥70%）时启动，避免把大号字的长笔画
    当格线删掉（青海毛笔字 rowmax 远低于门限，不会触发）。
    """
    rot = _rotate(ink, ang, W, H) if abs(ang) > 1e-6 else ink.copy()
    rowmax = float(rot.sum(axis=1).max()) / 255.0
    colmax = float(rot.sum(axis=0).max()) / 255.0
    cand = np.zeros_like(rot)
    if rowmax > W * 0.70:
        hd = cv2.dilate(rot, np.ones((3, 1), np.uint8))
        hc = cv2.morphologyEx(hd, cv2.MORPH_CLOSE, np.ones((1, 5), np.uint8))
        cand = cv2.bitwise_or(cand, cv2.morphologyEx(
            hc, cv2.MORPH_OPEN, np.ones((1, max(60, int(W * 0.30))), np.uint8)))
    if colmax > H * 0.70:
        vd = cv2.dilate(rot, np.ones((1, 3), np.uint8))
        vc = cv2.morphologyEx(vd, cv2.MORPH_CLOSE, np.ones((5, 1), np.uint8))
        cand = cv2.bitwise_or(cand, cv2.morphologyEx(
            vc, cv2.MORPH_OPEN, np.ones((max(60, int(H * 0.30)), 1), np.uint8)))
    if not cand.any():
        return ink
    cand = cv2.dilate(cand, np.ones((3, 3), np.uint8))
    rot = cv2.bitwise_and(rot, cv2.bitwise_not(cand))
    return _rotate(rot, -ang, W, H) if abs(ang) > 1e-6 else rot


def _is_rule(s, W, H):
    xs = [p[0] for p in s]; ys = [p[1] for p in s]
    bw = max(xs) - min(xs); bh = max(ys) - min(ys)
    if (bw >= 0.55 * W and bh <= 0.05 * H) or (bh >= 0.55 * H and bw <= 0.05 * W):
        return True
    # 贴边细长残条：格线/页边被删后留下的页边短段（只认触边笔画，
    # 正常字形笔画不会贴到已清空的 2px 边框）。
    touch = (min(xs) <= 4 or max(xs) >= W - 5
             or min(ys) <= 4 or max(ys) >= H - 5)
    if touch and ((bw >= 0.08 * W and bh <= max(4, 0.01 * H))
                  or (bh >= 0.08 * H and bw <= max(4, 0.01 * W))):
        return True
    # 边缘 3% 带内的短细碎片：去横线/格线后残留的线头（不是触边，是
    # 距边几像素的小横条），或模型在纸边生成的孤立斑点。
    near = (min(xs) <= 0.03 * W or max(xs) >= W - 0.03 * W
            or min(ys) <= 0.03 * H or max(ys) >= H - 0.03 * H)
    return (near and bw < 0.15 * W and bh < 0.15 * H
            and min(bw, bh) <= 3.5)


def extract(bgr, max_side=1024, outline=None):
    H0, W0 = bgr.shape[:2]
    scale = min(1.0, max_side / max(H0, W0))
    if scale < 1.0:
        bgr = cv2.resize(bgr, (int(W0 * scale), int(H0 * scale)), interpolation=cv2.INTER_AREA)
    H, W = bgr.shape[:2]

    # 唯一"什么是墨"判定：模型掩码；会话缺失才走 Otsu 单点兜底。
    ink = _model_mask(bgr)
    if ink is None:
        ink = _otsu_mask(bgr)
    if ink.shape[:2] != (H, W):
        ink = cv2.resize(ink, (W, H), interpolation=cv2.INTER_NEAREST)

    # 极轻去噪：碎点 + 贴边小残块（模型边缘外溢/边框回声）
    n, lab, stats, _ = cv2.connectedComponentsWithStats(ink, 8)
    min_area = max(8, int(W * H * 0.00002))
    edge_area = max(40, int(W * H * 0.0002))
    for i in range(1, n):
        x, y, w, h, area = (int(v) for v in stats[i][:5])
        if area < min_area:
            ink[lab == i] = 0
        elif (x <= 2 or y <= 2 or x + w >= W - 2 or y + h >= H - 2) and area < edge_area:
            ink[lab == i] = 0

    # 倾斜角仅用于返回/排查；直线删除统一走 _remove_rules（转正后长程开运算）。
    best_ang, best_score = 0.0, -1.0
    for a in np.arange(-6, 6.01, 1.0):
        rows = _rotate(ink, a, W, H).sum(axis=1) / 255.0
        sc = float((rows ** 2).mean())
        if sc > best_score:
            best_score, best_ang = sc, a
    for a in np.arange(best_ang - 1, best_ang + 1.01, 0.2):
        rows = _rotate(ink, a, W, H).sum(axis=1) / 255.0
        sc = float((rows ** 2).mean())
        if sc > best_score:
            best_score, best_ang = sc, a
    ink = _remove_rules(ink, W, H, best_ang)

    # 清图像外圈 2px 墨迹：小图放大（CUBIC 振铃）与模型边缘外溢会在边框
    # 产生伪墨带，轮廓模式下会描出整幅大边框（青海 375→1400 尤其明显）。
    _bd = 2
    ink[:_bd, :] = 0
    ink[-_bd:, :] = 0
    ink[:, :_bd] = 0
    ink[:, -_bd:] = 0
    sk = skeletonize(ink > 0)
    sk = _prune(sk, W, H, max(4, H // 120))
    _ink_area = int((ink > 0).sum())
    _sk_len = int(sk.sum())
    _sk_ink = _sk_len / max(1, _ink_area)
    ink_ratio = round(_ink_area / float(W * H), 4)
    # 唯一分支规则：中心线长度/墨迹面积 极低 → 粗笔画实心块，中心线会退化成
    # 环状乱线（青海毛笔字），改描轮廓还原外形。阈值 OUTLINE_SK_INK 由模型掩码
    # 实测标定；outline=None 自动，显式 True/False 强制。
    want_outline = outline if outline is not None else (_sk_ink < OUTLINE_SK_INK)
    if want_outline:
        cs, _ = cv2.findContours(ink, cv2.RETR_CCOMP, cv2.CHAIN_APPROX_SIMPLE)
        outs = []
        for cont in cs:
            if cv2.contourArea(cont) < max(30, W * H * 0.00005):
                continue
            ap = cv2.approxPolyDP(cont, 1.2, True).reshape(-1, 2)
            if len(ap) < 2:
                continue
            _xs = [int(x) for x, _ in ap]
            _ys = [int(y) for _, y in ap]
            _bw = max(_xs) - min(_xs)
            _bh = max(_ys) - min(_ys)
            if _bw >= 0.9 * W and _bh >= 0.9 * H:
                continue  # 整幅边框伪轮廓，丢弃
            _edge = (min(_xs) <= 2 or min(_ys) <= 2 or
                     max(_xs) >= W - 3 or max(_ys) >= H - 3)
            if _edge and (_bh <= max(2, 0.02 * H) or _bw <= max(2, 0.02 * W)):
                continue  # 贴边细残条，丢弃
            pts = [[int(x), int(y), 3.0] for x, y in ap]
            pts.append([int(ap[0][0]), int(ap[0][1]), 3.0])
            outs.append({"points": pts})
        return {"w": W, "h": H, "skew": round(float(best_ang), 2), "strokes": outs,
                "outline": True, "sk_ink": round(_sk_ink, 4), "ink_ratio": ink_ratio}

    dist = cv2.distanceTransform((ink > 0).astype(np.uint8), cv2.DIST_L2, 3)
    strokes = trace_strokes(sk)
    strokes = full_merge(strokes)
    strokes = gap_merge(strokes, max_gap=10.0, cos_min=0.3)

    # 不再做短笔画长度/贴片墨密度淘汰：模型掩码已保证只有真墨迹，
    # 旧的"贴片墨密度"补偿会把小字（点/撇/捺）整行误删。
    kept = [s for s in strokes if not _is_rule(s, W, H)]
    out_strokes = []
    for s in kept:
        pts = rdp(smooth(s, rounds=1), 0.8)
        if len(pts) < 2:
            continue
        # 宽度必须在"简化后的点"上采样；之前按像素路径前 N 个宽度配对，
        # 导致整条笔画的粗细错位（粗细忽大忽小、结块/断点）。
        ws = []
        for p in pts:
            d = dist[min(H - 1, max(0, int(round(p[1])))),
                     min(W - 1, max(0, int(round(p[0]))))]
            ws.append(float(d) * 2.0 + 1.0)
        ws_sm = []
        for i in range(len(ws)):
            lo = max(0, i - 1)
            hi = min(len(ws), i + 2)
            ws_sm.append(float(np.median(ws[lo:hi])))
        out_strokes.append({
            "points": [[int(p[0]), int(p[1]), round(w, 1)] for p, w in zip(pts, ws_sm)],
        })

    return {"w": W, "h": H, "skew": round(float(best_ang), 2), "strokes": out_strokes,
            "outline": False, "sk_ink": round(_sk_ink, 4), "ink_ratio": ink_ratio}
