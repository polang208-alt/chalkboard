#!/usr/bin/env python3
"""LS-HDIB fp32 ONNX → INT8 动态量化（iOS 端随包模型）。

用法：python3 scripts/quantize_lshdib.py lshdib_unet.onnx lshdib_int8.onnx

依赖：pip install onnx onnxruntime（venv）
量化后务必跑掩码质量回归：INT8 vs fp32 掩码 IoU（实测全样本 0.95~0.998），
低于 0.90 时改用 float16（体积减半到 ~49MB）。
"""
import sys

from onnxruntime.quantization import QuantType, quantize_dynamic


def main() -> None:
    src = sys.argv[1] if len(sys.argv) > 1 else "lshdib_unet.onnx"
    dst = sys.argv[2] if len(sys.argv) > 2 else "lshdib_int8.onnx"
    quantize_dynamic(src, dst, weight_type=QuantType.QInt8)
    import os
    print(f"{src} {os.path.getsize(src) // 1024}KB -> "
          f"{dst} {os.path.getsize(dst) // 1024}KB")


if __name__ == "__main__":
    main()
