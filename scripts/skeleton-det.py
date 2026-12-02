#!/usr/bin/env python3
"""skeleton-det HTTP service.

Analyzes at native/high resolution (up to INTERNAL_CAP) for stroke detail,
then rescales the result back into the client's requested coordinate space
(max_side), so existing clients keep the same JSON contract.
"""
import base64
import json
import sys
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import cv2
import numpy as np

sys.path.insert(0, "/data/home/bin")
from skeleton_pipeline import extract

MAX_BODY = 25 * 1024 * 1024
INTERNAL_CAP = 1600


def analyze(bgr, max_side):
    orig_long = max(bgr.shape[1], bgr.shape[0])
    out_long = min(orig_long, max(1, max_side))
    internal_long = min(orig_long, max(out_long, INTERNAL_CAP))
    res = extract(bgr, max_side=internal_long)
    k = out_long / float(max(res["w"], res["h"]))
    if abs(k - 1.0) > 1e-3:
        for s in res["strokes"]:
            for p in s["points"]:
                p[0] = p[0] * k
                p[1] = p[1] * k
                p[2] = p[2] * k
        res["w"] = int(round(res["w"] * k))
        res["h"] = int(round(res["h"] * k))
    return res


class H(BaseHTTPRequestHandler):
    def _cors(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "POST, GET, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")

    def do_OPTIONS(self):
        self.send_response(204)
        self._cors()
        self.end_headers()

    def do_GET(self):
        ok = self.path == "/health"
        body = (b'{"ok":true,"service":"skeleton-det"}' if ok
                else b'{"error":"POST /skeleton"}')
        self.send_response(200 if ok else 404)
        self._cors()
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if self.path != "/skeleton":
            self.send_response(404)
            self._cors()
            self.end_headers()
            return
        try:
            n = int(self.headers.get("Content-Length", 0) or 0)
            if n <= 0 or n > MAX_BODY:
                raise ValueError("bad body size")
            raw = self.rfile.read(n)
            ctype = self.headers.get("Content-Type", "")
            if "json" in ctype:
                obj = json.loads(raw)
                data = base64.b64decode(obj.get("image", ""))
                max_side = int(obj.get("max_side", 1024))
            else:
                data = raw
                max_side = 1024
            bgr = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)
            if bgr is None:
                raise ValueError("decode failed")
            res = analyze(bgr, max_side)
            body = json.dumps(res).encode()
            self.send_response(200)
        except Exception as e:
            body = json.dumps({"error": str(e),
                               "trace": traceback.format_exc()[-400:]}).encode()
            self.send_response(500)
        self._cors()
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *a):
        pass


ThreadingHTTPServer(("127.0.0.1", 11440), H).serve_forever()
