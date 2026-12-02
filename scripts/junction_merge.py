"""交叉点邻域聚类合并 v4b：剪刺先行（服务端已有）→ 端点聚簇 → 簇内方向延续配对（度数守恒）→ BFS 链式合并。"""

import math
from collections import defaultdict, deque

def junction_merge_v4(strokes, cluster_r=3.0, merge_cos=-0.5):
    n = len(strokes)
    if n < 2:
        return strokes

    ne = n * 2
    def end_pt(e):
        i = e // 2
        return strokes[i][0] if e % 2 == 0 else strokes[i][-1]
    def other(e):
        return e + 1 if e % 2 == 0 else e - 1

    parent = list(range(ne))
    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x
    def union(a, b):
        ra, rb = find(a), find(b)
        if ra != rb: parent[rb] = ra
    for a in range(ne):
        for b in range(a + 1, ne):
            if a // 2 == b // 2: continue
            pa, pb = end_pt(a), end_pt(b)
            if math.hypot(pa[0]-pb[0], pa[1]-pb[1]) <= cluster_r:
                union(a, b)

    def enter_dir(e):
        i = e // 2
        inner = strokes[i][1] if e % 2 == 0 else strokes[i][-2]
        p = end_pt(e)
        vx, vy = p[0]-inner[0], p[1]-inner[1]
        l = math.hypot(vx, vy) or 1e-9
        return vx/l, vy/l

    by_cluster = defaultdict(list)
    for e in range(ne):
        by_cluster[find(e)].append(e)

    link = {}
    used_end = set()
    for _, members in by_cluster.items():
        cand = []
        for ai in range(len(members)):
            for bi in range(ai + 1, len(members)):
                a, b = members[ai], members[bi]
                if a // 2 == b // 2: continue
                da = enter_dir(a)
                ib = b // 2
                inner_b = strokes[ib][1] if b % 2 == 0 else strokes[ib][-2]
                dx = inner_b[0] - end_pt(b)[0]
                dy = inner_b[1] - end_pt(b)[1]
                dl = math.hypot(dx, dy) or 1e-9
                cos = (da[0]*(dx/dl) + da[1]*(dy/dl))
                if cos >= merge_cos:
                    cand.append((cos, a, b))
        cand.sort(key=lambda x: -x[0])
        for _, a, b in cand:
            if a in used_end or b in used_end: continue
            link[a] = b
            link[b] = a
            used_end.add(a); used_end.add(b)

    used_seg = [False] * n
    result = []

    def assemble(chain_segs):
        pts = []
        for si, enter_head in chain_segs:
            seg = strokes[si]
            if not pts:
                pts.extend(seg[::-1] if enter_head else seg)
            else:
                d_head = math.hypot(seg[0][0]-pts[-1][0], seg[0][1]-pts[-1][1])
                d_tail = math.hypot(seg[-1][0]-pts[-1][0], seg[-1][1]-pts[-1][1])
                if d_head <= d_tail:
                    pts.extend(seg[1:])
                else:
                    pts.extend(list(reversed(seg))[1:])
        return pts

    def bfs_dir(start_end):
        order = []
        q = deque([start_end])
        seen = {start_end}
        while q:
            e = q.popleft()
            if e not in link: break
            nxt = link[e]
            j = nxt // 2
            if used_seg[j]: break
            used_seg[j] = True
            order.append(j)
            q.append(other(nxt))
        return order

    for start_i in range(n):
        if used_seg[start_i]: continue
        used_seg[start_i] = True
        tail = bfs_dir(start_i * 2 + 1)
        head = bfs_dir(start_i * 2)
        chain = [(e, e % 2 == 0) for e in head[::-1]]
        chain.append((start_i, False))
        chain += [(e, e % 2 == 0) for e in tail]
        result.append(assemble(chain))

    return result

def full_merge(strokes):
    return junction_merge_v4(strokes)
