#!/usr/bin/env python3
"""skeleton-det HTTP service: delegates extraction to skeleton_pipeline.extract()."""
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
            res = extract(bgr, max_side=max_side)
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
