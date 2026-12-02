
#!/usr/bin/env python3
"""骨架化服务：POST 图片 → 笔画点列 JSON（原图坐标）。
管线 = process.py（用户实测调参版）：自适应二值化+彩墨判定 → 去横线
（投影转正+膨胀桥接+长核开运算+安全网）→ skeletonize → 笔画追踪 → 平滑。"""
import base64, json, io, math, traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import cv2
import numpy as np
from skimage.morphology import skeletonize
import sys as _sys
_sys.path.insert(0, "/data/home/bin")
from junction_merge import full_merge

_engine_ready = True

# ---------- 笔画追踪（复刻已验证 8/10 的 Dart/python 逻辑） ----------

def trace_strokes(skel, min_len=6):
    h, w = skel.shape
    def nb(x, y):
        n = 0
        for dy in range(-1, 2):
            for dx in range(-1, 2):
                if dx == 0 and dy == 0: continue
                nx, ny = x+dx, y+dy
                if 0 <= nx < w and 0 <= ny < h and skel[ny, nx]: n += 1
        return n

    ends, nodes = [], []
    for y in range(1, h-1):
        for x in range(1, w-1):
            if skel[y, x]:
                n = nb(x, y)
                if n == 1: ends.append((x, y))
                if n >= 3: nodes.append((x, y))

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
                    if dx == 0 and dy == 0: continue
                    nx, ny = x+dx, y+dy
                    if 0 <= nx < w and 0 <= ny < h and skel[ny, nx] and not visited[ny, nx]:
                        cands.append((nx, ny))
            if not cands: break
            best = None
            if len(path) >= 2:
                px0, py0 = x - path[-2][0], y - path[-2][1]
                pl = math.hypot(px0, py0)
                if pl > 0.001:
                    ux, uy = px0/pl, py0/pl
                    bc = -0.999
                    for c in cands:
                        vx, vy = c[0]-x, c[1]-y
                        vl = math.hypot(vx, vy)
                        if vl < 0.001: continue
                        cos = (vx*ux + vy*uy)/vl
                        if cos > bc: bc = cos; best = c
            nxt = best if best else cands[0]
            visited[nxt[1], nxt[0]] = True
            path.append(nxt)
            x, y = nxt
        if len(path) >= min_len: strokes.append(path)

    for (ex, ey) in ends:
        if not visited[ey, ex]: walk(ex, ey)
    for (nx, ny) in nodes:
        for dy in range(-1, 2):
            for dx in range(-1, 2):
                if dx == 0 and dy == 0: continue
                c = (nx+dx, ny+dy)
                if 0 <= c[0] < w and 0 <= c[1] < h and skel[c[1], c[0]] and not visited[c[1], c[0]]:
                    walk(c[0], c[1])
    for y in range(h):
        for x in range(w):
            if skel[y, x] and not visited[y, x]: walk(x, y)
    return strokes

def merge_strokes(strokes, dist_gap=4.5, cos_min=0.2, absorb_gap=3.5, absorb_len=10):
    """合并：节点切断的段，端点相接且方向连续则拼接；随后短刺段就近吸附。"""
    def dir_of(s, head):
        p = s[0] if head else s[-1]
        q = s[1] if head else s[-2]
        vx, vy = q[0]-p[0], q[1]-p[1]
        l = math.hypot(vx, vy) or 1e-9
        return vx/l, vy/l

    merged = True
    while merged:
        merged = False
        i = 0
        while i < len(strokes):
            if len(strokes[i]) < 3:
                i += 1; continue
            tail = strokes[i][-1]
            td = dir_of(strokes[i], False)
            j = 0
            hit = False
            while j < len(strokes):
                if i == j or len(strokes[j]) < 3:
                    j += 1; continue
                for flip in (False, True):
                    pb = strokes[j][-1] if flip else strokes[j][0]
                    d = math.hypot(tail[0]-pb[0], tail[1]-pb[1])
                    if d > dist_gap: continue
                    hd = dir_of(strokes[j], not flip)
                    cos = td[0]*hd[0] + td[1]*hd[1]
                    if cos < cos_min: continue
                    tail_pts = strokes[j][::-1] if flip else strokes[j][1:]
                    strokes[i] = strokes[i] + tail_pts
                    strokes.pop(j)
                    merged = hit = True
                    break
                if hit: break
                j += 1
            if not hit: i += 1

    # 短刺段就近吸附
    for i in range(len(strokes)-1, -1, -1):
        s = strokes[i]
        if len(s) >= absorb_len or len(s) < 3: continue
        best_j, bd = None, absorb_gap
        for j in range(len(strokes)):
            if j == i or len(strokes[j]) < 6: continue
            for mp in (s[0], s[-1]):
                for tp in (strokes[j][0], strokes[j][-1]):
                    d = math.hypot(mp[0]-tp[0], mp[1]-tp[1])
                    if d < bd: bd, best_j = d, j
        if best_j is not None:
            strokes[best_j] = strokes[best_j] + s
            strokes.pop(i)
    return strokes

def path_len(points):
    return sum(math.hypot(points[i][0]-points[i-1][0], points[i][1]-points[i-1][1])
               for i in range(1, len(points)))

def smooth(points, rounds=2):
    cur = points[:]
    for _ in range(rounds):
        if len(cur) < 3: return cur
        out = [cur[0]]
        for i in range(1, len(cur)-1):
            out.append((round((cur[i-1][0]+cur[i][0]+cur[i+1][0])/3, 1),
                        round((cur[i-1][1]+cur[i][1]+cur[i+1][1])/3, 1)))
        out.append(cur[-1])
        cur = out
    return cur

def rdp(points, eps):
    if len(points) < 3: return points
    keep = [False]*len(points)
    keep[0] = keep[-1] = True
    stack = [(0, len(points)-1)]
    while stack:
        a, b = stack.pop()
        if b <= a+1: continue
        p, q = points[a], points[b]
        dx, dy = q[0]-p[0], q[1]-p[1]
        l = math.hypot(dx, dy) or 1e-9
        md, mi = -1, -1
        for i in range(a+1, b):
            t = points[i]
            d = abs(dx*(t[1]-p[1]) - dy*(t[0]-p[0]))/l
            if d > md: md, mi = d, i
        if md > eps and mi > 0:
            keep[mi] = True
            stack.append((a, mi)); stack.append((mi, b))
    return [p for p, k in zip(points, keep) if k]

# ---------- HTTP ----------

class H(BaseHTTPRequestHandler):
    def _cors(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "POST, GET, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")

    def do_OPTIONS(self):
        self.send_response(204); self._cors(); self.end_headers()

    def do_GET(self):
        body = b'{"ok":true,"service":"skeleton-det"}' if self.path == "/health" else b'{"error":"POST /skeleton"}'
        code = 200 if self.path == "/health" else 404
        self.send_response(code); self._cors()
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body))); self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if self.path != "/skeleton":
            self.send_response(404); self._cors(); self.end_headers(); return
        try:
            n = int(self.headers.get("Content-Length", 0))
            raw = self.rfile.read(n)
            ctype = self.headers.get("Content-Type", "")
            if "json" in ctype:
                obj = json.loads(raw)
                data = base64.b64decode(obj.get("image", ""))
                max_side = int(obj.get("max_side", 1024))
            else:
                data = raw; max_side = 1024
            arr = np.frombuffer(data, np.uint8)
            bgr = cv2.imdecode(arr, cv2.IMREAD_COLOR)
            if bgr is None: raise ValueError("decode failed")
            H, W = bgr.shape[:2]
            scale = min(1.0, max_side / max(H, W))
            if scale < 1.0:
                bgr = cv2.resize(bgr, (int(W*scale), int(H*scale)), interpolation=cv2.INTER_AREA)
            H, W = bgr.shape[:2]
            orig = bgr.copy()
            gray = cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY)
            hsv = cv2.cvtColor(bgr, cv2.COLOR_BGR2HSV)
            S, V, Hch = hsv[:,:,1], hsv[:,:,2], hsv[:,:,0]

            # 自适应二值化 + 墨水判定（浅底深线场景）
            block = max(41, min(101, W // 12))
            binv = cv2.adaptiveThreshold(gray, 255, cv2.ADAPTIVE_THRESH_GAUSSIAN_C,
                                         cv2.THRESH_BINARY_INV, block, 16)
            eligible = ((S < 100) | (V < 150)) & ~((S > 150) & ((Hch < 10) | (Hch > 170)))
            binv = cv2.bitwise_and(binv, eligible.astype(np.uint8)*255)
            # 闭运算桥接钢笔飞白（快写的浅色断缝），防笔画碎裂
            k3 = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (3, 3))
            binv = cv2.morphologyEx(binv, cv2.MORPH_CLOSE, k3, iterations=2)
            n, lab, stats, _ = cv2.connectedComponentsWithStats(binv, 8)
            min_area = max(20, int(W*H*0.00004))
            for i in range(1, n):
                if stats[i, cv2.CC_STAT_AREA] < min_area:
                    binv[lab == i] = 0

            # 深底浅线判定（黑板粉笔拍照）：底色主峰 <128 → 反转
            hist = np.bincount(gray.ravel(), minlength=256)
            bg = int(np.argmax(hist))
            if bg < 128:
                binv = cv2.bitwise_not(binv)

            # 去横线：投影转正 → 膨胀桥接 → 长核开运算 → 安全网 → 转回
            def rot(b, ang):
                M = cv2.getRotationMatrix2D((W/2, H/2), ang, 1)
                return cv2.warpAffine(b, M, (W, H), flags=cv2.INTER_NEAREST, borderValue=0)
            def proj_score(b, ang):
                rows = rot(b, ang).sum(axis=1)/255.0
                return float((rows**2).mean())
            best_ang, best_score = 0.0, -1.0
            for a in np.arange(-8, 8.01, 1.0):
                s = proj_score(binv, a)
                if s > best_score: best_score, best_ang = s, a
            for a in np.arange(best_ang-1, best_ang+1.01, 0.2):
                s = proj_score(binv, a)
                if s > best_score: best_score, best_ang = s, a
            bin_rot = rot(binv, best_ang)
            klen = max(80, int(W*0.55))
            brk = cv2.getStructuringElement(cv2.MORPH_RECT, (20, 1))
            hk = cv2.getStructuringElement(cv2.MORPH_RECT, (klen, 1))
            max_h = max(10, H*0.06)
            cur = bin_rot
            for _ in range(2):
                dil = cv2.dilate(cur, brk)
                cand = cv2.morphologyEx(dil, cv2.MORPH_OPEN, hk)
                n2, lab2, stats2, _ = cv2.connectedComponentsWithStats(cand, 8)
                for i in range(1, n2):
                    if stats2[i, cv2.CC_STAT_HEIGHT] > max_h:
                        cand[lab2 == i] = 0
                cur = cv2.bitwise_and(cur, cv2.bitwise_not(cand))
            no_line = rot(cur, -best_ang)
            no_line = cv2.bitwise_and(no_line, binv)
            # 孤立扁平残段清除
            n3, lab3, stats3, _ = cv2.connectedComponentsWithStats(no_line, 8)
            for i in range(1, n3):
                w3, h3 = stats3[i, cv2.CC_STAT_WIDTH], stats3[i, cv2.CC_STAT_HEIGHT]
                if w3 > W*0.06 and h3 <= 8 and w3/max(1, h3) > 10:
                    no_line[lab3 == i] = 0
            # 竖向闭运算修补
            ck = cv2.getStructuringElement(cv2.MORPH_RECT, (1, 5))
            no_line = cv2.morphologyEx(no_line, cv2.MORPH_CLOSE, ck)

            # skeletonize
            sk = skeletonize(no_line > 0)

            # 剪枝：分支感知，删除节点长出的短刺（≤max_spur px），保留独立短笔画
            def _nbcount(sk_, x, y):
                c = 0
                for dy_ in (-1, 0, 1):
                    for dx_ in (-1, 0, 1):
                        if dx_ == 0 and dy_ == 0: continue
                        nx_, ny_ = x+dx_, y+dy_
                        if 0 <= nx_ < W and 0 <= ny_ < H and sk_[ny_, nx_]: c += 1
                return c
            def _prune(sk_, max_spur):
                sk_ = sk_.copy()
                changed = True
                while changed:
                    changed = False
                    ys_, xs_ = np.where(sk_)
                    done = set()
                    for y0_, x0_ in zip(ys_, xs_):
                        if (x0_, y0_) in done or _nbcount(sk_, x0_, y0_) != 1: continue
                        branch = [(x0_, y0_)]
                        done.add((x0_, y0_))
                        cx_, cy_ = x0_, y0_
                        px_, py_ = -1, -1
                        is_spur = False
                        for _ in range(max_spur):
                            nxt = None; cnt = 0
                            for dy_ in (-1, 0, 1):
                                for dx_ in (-1, 0, 1):
                                    if dx_ == 0 and dy_ == 0: continue
                                    nx_, ny_ = cx_+dx_, cy_+dy_
                                    if not (0 <= nx_ < W and 0 <= ny_ < H): continue
                                    if nx_ == px_ and ny_ == py_: continue
                                    if (nx_, ny_) in branch: continue
                                    if sk_[ny_, nx_]:
                                        nxt = (nx_, ny_); cnt += 1
                            if cnt != 1:
                                if _nbcount(sk_, cx_, cy_) >= 3: is_spur = True
                                break
                            branch.append(nxt); done.add(nxt)
                            px_, py_ = cx_, cy_
                            cx_, cy_ = nxt
                        if is_spur:
                            for bx_, by_ in branch: sk_[by_, bx_] = False
                            changed = True
                return sk_
            max_spur = max(10, H // 60)
            sk = _prune(sk, max_spur)

            # 笔画追踪 + 线宽（distanceTransform 半宽）
            dist = cv2.distanceTransform((no_line > 0).astype(np.uint8), cv2.DIST_L2, 3)
            strokes = trace_strokes(sk)
            strokes = full_merge(strokes)  # 交叉点聚簇合并（方案 §1.4）
            min_plen = max(24.0, H * 0.025)
            # 孤立碎段判定：点阵格纸的点团周围无其他前景（密度<4%），
            # 字内短笔画周围必然有其他笔画像素
            fg = (no_line > 0).astype(np.float32)
            kept = []
            for s in strokes:
                plen = path_len(s)
                if plen >= min_plen:
                    kept.append(s); continue
                mx = sum(p[0] for p in s) // len(s)
                my = sum(p[1] for p in s) // len(s)
                r = 55
                y0, y1 = max(0, my-r), min(H, my+r)
                x0, x1 = max(0, mx-r), min(W, mx+r)
                patch = fg[y0:y1, x0:x1]
                density = patch.mean() if patch.size else 0.0
                if density >= 0.04:
                    kept.append(s)
            strokes = kept
            out_strokes = []
            for s in strokes:
                pts = smooth(s, rounds=2)
                pts = rdp(pts, 1.2)
                if len(pts) < 2: continue
                # 逐点宽度恢复：distanceTransform 半宽 ×2（+1 保底），
                # 5 点中值平滑防抖（飞白/毛刺的宽度突变）
                ws = []
                for p in s:
                    d = dist[min(H-1, max(0, p[1])), min(W-1, max(0, p[0]))]
                    ws.append(d * 2 + 1)
                ws_sm = []
                for i in range(len(ws)):
                    lo = max(0, i - 2); hi = min(len(ws), i + 3)
                    ws_sm.append(float(np.median(ws[lo:hi])))
                out_strokes.append({
                    "points": [[int(p[0]), int(p[1]), round(w, 1)]
                               for p, w in zip(pts, ws_sm)],
                })

            body = json.dumps({
                "w": W, "h": H, "skew": round(float(best_ang), 2),
                "strokes": out_strokes,
            }).encode()
            self.send_response(200)
        except Exception as e:
            body = json.dumps({"error": str(e), "trace": traceback.format_exc()[-400:]}).encode()
            self.send_response(500)
        self._cors(); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body))); self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *a):
        pass

ThreadingHTTPServer(("127.0.0.1", 11440), H).serve_forever()
