#!/usr/bin/env python3
"""按 quickdraw_lab 的精选数量，删掉为凑满 80/类而回填的尾部样本。

背景：`assets/doodles/library.bin` 当前每类 80 张（27,600），但 quickdraw_lab
的 `stats.json` 记录精选后只有 27,486 张；apple / circle / door / ear / lipstick /
pear / square / triangle 这 8 类因为通过筛选的样本不足 80，后续被回填到了 80。
本脚本用形状 chamfer 距离把当前样本与精选库对齐，按 `kept` 数量保留最接近的
样本（保持原始顺序），其余删除；再应用 `--manual-drops` 的人工复核清单
（长直杂线 / 双物体 / 不完整碎片），并重建 DQD1 与 index.json 计数。

用法：
    python scripts/filter_doodles.py \
        --reference-library "C:/Users/Administrator/Documents/涂鸦数据/quickdraw_lab_data/library.bin" \
        --reference-stats   "C:/Users/Administrator/Documents/涂鸦数据/quickdraw_lab_data/stats.json" \
        --manual-drops      scripts/doodle_manual_drops.json \
        --report .box-agent-scratch/doodle_filter_report.json

加 `--dry-run` 只打印变更，不写文件。
"""
import argparse
import json
import os
import struct

import cv2
import numpy as np

HEADER = struct.Struct("<4sII")
REC = struct.Struct("<HHHIHI")
GRID = 1024
RASTER = 96


def decode_library(path):
    data = open(path, "rb").read()
    magic, ncat, internal = HEADER.unpack_from(data, 0)
    if magic != b"DQD1":
        raise SystemExit(f"{path}: not a DQD1 library")
    recs = [REC.unpack_from(data, 12 + i * 16) for i in range(ncat)]
    p = 12 + ncat * 16
    names = []
    for _ in range(ncat):
        end = data.index(b"\0", p)
        names.append(data[p:end].decode())
        p = end + 1
    data_base = p
    cats = {}
    for (cum, pad, nsamp, off, length, _), name in zip(recs, names):
        q = data_base + off
        declared, = struct.unpack_from("<H", data, q)
        if declared != nsamp:
            raise SystemExit(f"{name}: sample count {declared} != {nsamp}")
        q += 2
        samples = []
        for _ in range(nsamp):
            nstroke, = struct.unpack_from("<H", data, q)
            q += 2
            strokes = []
            for _ in range(nstroke):
                npoint, = struct.unpack_from("<H", data, q)
                q += 2
                pts = np.frombuffer(
                    data, dtype="<u2", count=npoint * 2, offset=q
                ).reshape(-1, 2).astype(np.int32)
                q += npoint * 4
                strokes.append(pts)
            samples.append(strokes)
        if q != data_base + off + length:
            raise SystemExit(f"{name}: decoded length mismatch")
        cats[name] = samples
    return internal, recs, names, cats


def encode_library(internal, recs, names, cats):
    out = bytearray(HEADER.pack(b"DQD1", len(names), internal))
    body = bytearray()
    offsets = []
    for name in names:
        start = len(body)
        block = bytearray(struct.pack("<H", len(cats[name])))
        for strokes in cats[name]:
            block += struct.pack("<H", len(strokes))
            for pts in strokes:
                block += struct.pack("<H", len(pts))
                block += pts.astype("<u2").tobytes()
        offsets.append((start, len(block)))
        body += block
    for (cum, pad, _ns, _off, _ln, _), name, (off, length) in zip(
        recs, names, offsets
    ):
        out += REC.pack(cum, pad, len(cats[name]), off, length, 0)
    out += b"".join(name.encode() + b"\0" for name in names)
    out += body
    return bytes(out)


def raster(strokes, size=RASTER):
    mask = np.zeros((size, size), np.uint8)
    for pts in strokes:
        q = (pts.astype(np.float64) * size / GRID).round().astype(np.int32)
        cv2.polylines(mask, [q], False, 255, 1, lineType=cv2.LINE_8)
    return mask > 0


def distance_mask(mask):
    return cv2.distanceTransform((~mask).astype(np.uint8), cv2.DIST_L2, 3)


def shape_distance(a, ad, b, bd):
    return float((bd[a].mean() + ad[b].mean()) / 2)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--library", default="assets/doodles/library.bin")
    ap.add_argument("--index", default="assets/doodles/index.json")
    ap.add_argument("--reference-library", required=True)
    ap.add_argument("--reference-stats", required=True)
    ap.add_argument("--report", default=None)
    ap.add_argument("--manual-drops", default=None,
                    help="JSON: {category: [pre-filter sample indices]}，人工复核的杂线/双物体")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    manual = {}
    if args.manual_drops:
        manual = json.load(open(args.manual_drops, encoding="utf-8"))

    internal, recs, names, cats = decode_library(args.library)
    _, _, _, reference = decode_library(args.reference_library)
    stats = json.load(open(args.reference_stats, encoding="utf-8"))
    kept = {c["name"]: c["kept"] for c in stats["categories"]}

    report = {"categories": {}, "removed": []}
    for name in names:
        current = cats[name]
        target = kept.get(name)
        manual_here = manual.get(name, ())
        if target is None or name not in reference:
            continue
        # target >= 当前数量时没有“精选回填”要删，但仍要应用人工剔除。
        if target >= len(current) and not manual_here:
            continue
        if target < len(current):
            ref_masks = [raster(s) for s in reference[name]]
            ref_dists = [distance_mask(m) for m in ref_masks]
            distances = []
            for strokes in current:
                mask = raster(strokes)
                dist = distance_mask(mask)
                distances.append(min(
                    shape_distance(mask, dist, ref_masks[j], ref_dists[j])
                    for j in range(len(ref_masks))
                ))
            order = sorted(range(len(current)), key=lambda i: distances[i])
            keep = sorted(order[:target])
            # index 0 是构建时的人工 FEATURED，必须留在第 0 位；若它不在最接近的
            # target 张里，用 0 替换掉距离最远的那张保留样本。
            if 0 not in keep and target > 0:
                keep = sorted([0] + [i for i in order if i != 0][:target - 1])
        else:
            keep = list(range(len(current)))
            distances = [0.0] * len(current)
        manual_drop = sorted(set(manual_here) & set(keep))
        manual_set = set(manual_drop)
        keep = [i for i in keep if i not in manual_set]
        keep_set = set(keep)
        dropped = [i for i in range(len(current))
                   if i not in keep_set and i not in manual_set]
        cats[name] = [current[i] for i in keep]
        report["categories"][name] = {
            "before": len(current),
            "after": len(cats[name]),
            "removed_indices": dropped,
            "manual_removed_indices": manual_drop,
            "keep_max_distance": round(max(distances[i] for i in keep), 3),
            "removed_min_distance": round(min(distances[i] for i in dropped), 3) if dropped else None,
        }
        report["removed"].extend(
            {"category": name, "index": i, "distance": round(distances[i], 3),
             "manual": False}
            for i in dropped
        )
        report["removed"].extend(
            {"category": name, "index": i, "distance": round(distances[i], 3),
             "manual": True}
            for i in manual_drop
        )
        print(f"{name}: {len(current)} -> {len(cats[name])} "
              f"(remove {len(dropped)} + manual {len(manual_drop)})")

    total_samples = sum(len(v) for v in cats.values())
    total_points = sum(len(p) for v in cats.values() for s in v for p in s)
    encoded = encode_library(internal, recs, names, cats)
    print(f"total: {total_samples} samples / {total_points} points / {len(encoded)} bytes")
    if args.report:
        report["totals"] = {"samples": total_samples, "points": total_points,
                            "bytes": len(encoded)}
        with open(args.report, "w", encoding="utf-8") as f:
            json.dump(report, f, ensure_ascii=False, indent=2)
    if args.dry_run:
        return

    tmp = args.library + ".tmp"
    with open(tmp, "wb") as f:
        f.write(encoded)
    os.replace(tmp, args.library)

    index = json.load(open(args.index, encoding="utf-8"))
    counts = {c["name"]: c for c in index["categories"]}
    for name, samples in cats.items():
        counts[name]["samples"] = len(samples)
    with open(args.index, "w", encoding="utf-8", newline="\n") as f:
        json.dump(index, f, ensure_ascii=False, indent=2)
    print(f"updated {args.library} and {args.index}")


if __name__ == "__main__":
    main()
