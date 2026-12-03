#!/usr/bin/env python3
"""从 Make Me a Hanzi 的 graphics.txt 生成 assets/hanzi/medians.bin。

数据版权：Make Me a Hanzi (Shaun Kishore)，字形来自 Arphic 字体，
按 Arphic Public License 1999 分发；本脚本产物为派生的笔画中线数据，
同样以 APL 1999 提供（见 assets/hanzi/ARPHIC-1999.txt 与 NOTICE.txt）。

二进制格式（little-endian）：
  magic  b'HZM1'
  n      u32                                  字符数
  index  n * (cp u32, off u32, len u32)       按 cp 升序；off 相对 data 段
  data   records:
           strokes u8
           每笔: npts u16, 然后 npts * (x i16, y i16)
坐标沿用数据集 1024 网格（y 向上，基线 y=0）。

用法：python3 scripts/build_hanzi_medians.py [graphics.txt] [输出路径]
"""
import json
import pathlib
import struct
import sys


def main() -> None:
    src = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "graphics.txt")
    out = pathlib.Path(sys.argv[2] if len(sys.argv) > 2 else "assets/hanzi/medians.bin")

    rows = []
    with src.open(encoding="utf-8") as f:
        for line in f:
            o = json.loads(line)
            c = o["character"]
            if len(c) != 1:
                continue
            strokes = [s for s in o["medians"] if s]
            if not strokes:
                continue
            rows.append((ord(c), strokes))
    rows.sort(key=lambda r: r[0])

    blob = bytearray()
    index = []
    for cp, strokes in rows:
        off = len(blob)
        rec = bytearray()
        rec.append(len(strokes))
        for s in strokes:
            rec += struct.pack("<H", len(s))
            for x, y in s:
                rec += struct.pack("<hh", int(round(x)), int(round(y)))
        blob += rec
        index.append((cp, off, len(rec)))

    out.parent.mkdir(parents=True, exist_ok=True)
    with out.open("wb") as f:
        f.write(b"HZM1" + struct.pack("<I", len(rows)))
        for cp, off, ln in index:
            f.write(struct.pack("<III", cp, off, ln))
        f.write(blob)
    print(f"chars={len(rows)} bytes={out.stat().st_size}")


if __name__ == "__main__":
    main()
