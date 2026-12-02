#!/usr/bin/env python3
"""骨架化提取管线 v2.

改进（针对真实手机照片）：
1. 墨色门限：自适应阈值 AND 全局深墨门限，点阵格纸/网格线不再入墨。
2. 连通块灰度过滤：浅灰网格/页边/阴影按"与纸张底色的对比度"整块剔除。
3. 边缘伪影：贴边细长组件（页边、装订线）删除。
4. 去线：仅在检测到长直线时做投影转正；只删"细长带"（局部厚度≤3px），
   文字行厚度大不会被误删。
5. 断笔拼接：端点距离≤10px 且方向连续的段链式合并。
"""
import math
import sys

import cv2
import numpy as np
from skimage.morphology import skeletonize

sys.path.insert(0, "/data/home/bin")
from junction_merge import full_merge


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


def path_len(points):
    return sum(math.hypot(points[i][0] - points[i - 1][0], points[i][1] - points[i - 1][1])
               for i in range(1, len(points)))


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


def extract(bgr, max_side=1024):
    H0, W0 = bgr.shape[:2]
    scale = min(1.0, max_side / max(H0, W0))
    if scale < 1.0:
        bgr = cv2.resize(bgr, (int(W0 * scale), int(H0 * scale)), interpolation=cv2.INTER_AREA)
    H, W = bgr.shape[:2]
    gray = cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY)
    hsv = cv2.cvtColor(bgr, cv2.COLOR_BGR2HSV)
    S, V, Hch = hsv[:, :, 1], hsv[:, :, 2], hsv[:, :, 0]

    hist = np.bincount(gray.ravel(), minlength=256)
    bg = int(np.argmax(hist))
    light_bg = bg >= 128

    block = max(41, min(101, W // 12))
    ad = cv2.adaptiveThreshold(gray, 255, cv2.ADAPTIVE_THRESH_GAUSSIAN_C,
                               cv2.THRESH_BINARY_INV, block, 40)
    if light_bg:
        gate_thr = 165 if bg > 175 else max(90, bg - 25)
        ink = cv2.bitwise_and(ad, (gray < gate_thr).astype(np.uint8) * 255)
    else:
        gate_thr = max(80, min(210, bg + 45))
        ink = cv2.bitwise_and(cv2.bitwise_not(ad), (gray > gate_thr).astype(np.uint8) * 255)

    eligible = ((S < 100) | (V < 150)) & ~((S > 150) & ((Hch < 10) | (Hch > 170)))
    ink = cv2.bitwise_and(ink, eligible.astype(np.uint8) * 255)

    k3 = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (3, 3))
    ink = cv2.morphologyEx(ink, cv2.MORPH_CLOSE, k3, iterations=2)

    # 连通块过滤：面积 + 与纸张底色对比度（网格/阴影）
    n, lab, stats, _ = cv2.connectedComponentsWithStats(ink, 8)
    areas = stats[:, cv2.CC_STAT_AREA].astype(np.float64)
    sums = np.bincount(lab.ravel(), weights=gray.ravel().astype(np.float64), minlength=n)
    means = sums / np.maximum(areas, 1)
    min_area = max(14, int(W * H * 0.00003))
    for i in range(1, n):
        if areas[i] < min_area or abs(means[i] - bg) < 38:
            ink[lab == i] = 0

    # 贴边细长伪影（页边/装订影）
    n, lab, stats, _ = cv2.connectedComponentsWithStats(ink, 8)
    mm = max(2, int(min(H, W) * 0.02))
    for i in range(1, n):
        x, y, w, h, _ = stats[i]
        area = int(stats[i, cv2.CC_STAT_AREA])
        elong = max(w, h) / max(1, min(w, h))
        touch_x = x <= mm or x + w >= W - mm
        touch_y = y <= mm or y + h >= H - mm
        edge2 = x <= 2 or y <= 2 or x + w >= W - 2 or y + h >= H - 2
        drop = False
        if (elong > 6 and touch_x and h >= w and h >= 0.40 * H
                and w <= max(6, int(W * 0.08))):
            drop = True
        elif (elong > 6 and touch_y and w >= h and w >= 0.40 * W
                and h <= max(6, int(H * 0.08))):
            drop = True
        if edge2 and area < max(40, int(W * H * 0.0002)):
            drop = True
        if drop:
            ink[lab == i] = 0

    # 去线：仅当存在明显长直线时转正；只删细长带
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
    rot_ink = _rotate(ink, best_ang, W, H)
    rowmax = float(rot_ink.sum(axis=1).max()) / 255.0
    colmax = float(rot_ink.sum(axis=0).max()) / 255.0
    if rowmax > W * 0.70 or colmax > H * 0.70:
        cand = np.zeros_like(rot_ink)
        gap = 3
        if rowmax > W * 0.70:
            hd = cv2.dilate(rot_ink, np.ones((3, 1), np.uint8))
            hc = cv2.morphologyEx(hd, cv2.MORPH_CLOSE, np.ones((1, 5), np.uint8))
            ch = cv2.morphologyEx(hc, cv2.MORPH_OPEN,
                                  np.ones((1, max(60, int(W * 0.30))), np.uint8))
            thick = cv2.morphologyEx(ch, cv2.MORPH_OPEN, np.ones((7, 1), np.uint8))
            cand = cv2.bitwise_or(cand, cv2.dilate(cv2.bitwise_and(ch, cv2.bitwise_not(thick)),
                                                   np.ones((3, 1), np.uint8)))
        if colmax > H * 0.70:
            vd = cv2.dilate(rot_ink, np.ones((1, 3), np.uint8))
            vc = cv2.morphologyEx(vd, cv2.MORPH_CLOSE, np.ones((5, 1), np.uint8))
            cvv = cv2.morphologyEx(vc, cv2.MORPH_OPEN,
                                   np.ones((max(60, int(H * 0.30)), 1), np.uint8))
            thick = cv2.morphologyEx(cvv, cv2.MORPH_OPEN, np.ones((1, 7), np.uint8))
            cand = cv2.bitwise_or(cand, cv2.dilate(cv2.bitwise_and(cvv, cv2.bitwise_not(thick)),
                                                   np.ones((1, 3), np.uint8)))
        rot_ink = cv2.bitwise_and(rot_ink, cv2.bitwise_not(cand))
        ink = _rotate(rot_ink, -best_ang, W, H)
    else:
        best_ang = 0.0

    sk = skeletonize(ink > 0)
    sk = _prune(sk, W, H, max(4, H // 120))

    dist = cv2.distanceTransform((ink > 0).astype(np.uint8), cv2.DIST_L2, 3)
    strokes = trace_strokes(sk)
    strokes = full_merge(strokes)
    strokes = gap_merge(strokes, max_gap=10.0, cos_min=0.3)

    min_plen = max(24.0, H * 0.025)
    fg = (ink > 0).astype(np.float32)
    kept = []
    for s in strokes:
        if path_len(s) >= min_plen:
            kept.append(s)
            continue
        mx = sum(p[0] for p in s) // len(s)
        my = sum(p[1] for p in s) // len(s)
        r = 55
        y0, y1 = max(0, my - r), min(H, my + r)
        x0, x1 = max(0, mx - r), min(W, mx + r)
        patch = fg[y0:y1, x0:x1]
        if patch.size and patch.mean() >= 0.04:
            kept.append(s)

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

    return {"w": W, "h": H, "skew": round(float(best_ang), 2), "strokes": out_strokes}
