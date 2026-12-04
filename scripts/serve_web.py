#!/usr/bin/env python3
"""粉笔黑板 web demo 静态服务器。

- gzip 压缩（js/html/css/json/wasm/ttf…），大文件压缩结果进程内缓存；
- ETag + If-None-Match → 304，重复打开只花一次轻量校验；
- 分层缓存：canvaskit/、assets/ 允许缓存 1 天；入口 JS/HTML 每次校验；
- 保留 "每次构建重新校验" 的语义，避免用户拿到旧构建。
"""
import gzip
import mimetypes
import os
import sys
import threading
from collections import OrderedDict
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

mimetypes.add_type("application/wasm", ".wasm")
mimetypes.add_type("font/ttf", ".ttf")
mimetypes.add_type("font/otf", ".otf")
mimetypes.add_type("font/woff", ".woff")
mimetypes.add_type("font/woff2", ".woff2")
mimetypes.add_type("application/javascript", ".js")
mimetypes.add_type("application/json", ".json")

COMPRESS_EXT = {
    ".js", ".json", ".html", ".css", ".wasm", ".ttf", ".otf",
    ".svg", ".symbols", ".map", ".txt", ".md",
}
# 这些目录里的文件跨构建基本不变（canvaskit 随 Flutter 升级、字体随资源更新），
# 允许浏览器缓存一天；入口文件仍然每次校验。
CACHE_LONG_PREFIXES = ("/canvaskit/", "/assets/")
CACHE_NONE_PATHS = {
    "/", "/index.html", "/main.dart.js", "/flutter_bootstrap.js",
    "/flutter_service_worker.js", "/manifest.json", "/version.json",
}

_cache = OrderedDict()  # (path, mtime_ns, size) -> gzip bytes
_CACHE_BYTES = 0
CACHE_LIMIT = 220 * 1024 * 1024
# ThreadingHTTPServer 多线程并发读写 OrderedDict（非线程安全）：压缩/淘汰加锁
_CACHE_LOCK = threading.Lock()


def _gzip_cached(path, st):
    global _CACHE_BYTES
    key = (path, st.st_mtime_ns, st.st_size)
    with _CACHE_LOCK:
        hit = _cache.get(key)
        if hit is not None:
            _cache.move_to_end(key)
            return hit
    with open(path, "rb") as f:
        raw = f.read()
    out = gzip.compress(raw, 6)
    with _CACHE_LOCK:
        _cache[key] = out
        _CACHE_BYTES += len(out)
        while _CACHE_BYTES > CACHE_LIMIT and _cache:
            _, old = _cache.popitem(last=False)
            _CACHE_BYTES -= len(old)
    return out


class Handler(SimpleHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        self._serve(head=False)

    def do_HEAD(self):
        self._serve(head=True)

    def _cache_control(self, url_path):
        if url_path in CACHE_NONE_PATHS:
            return "no-cache"
        if url_path.startswith(CACHE_LONG_PREFIXES):
            return "public, max-age=86400"
        return "public, max-age=3600"

    def _serve(self, head):
        url_path = urlsplit(self.path).path
        if url_path.startswith("/testimg/"):
            # 自动化验收图片（test/web_images/）：不进 web/ 源目录，
            # 避免随 flutter build web 打进产物；仅本服务器按前缀映射提供。
            repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
            path = os.path.join(repo, "test", "web_images",
                                os.path.basename(url_path))
        else:
            path = self.translate_path(url_path)
        if os.path.isdir(path):
            path = os.path.join(path, "index.html")
        if not os.path.isfile(path):
            self.send_error(404)
            return
        st = os.stat(path)
        etag = 'W/"%x-%x"' % (st.st_mtime_ns, st.st_size)
        cache_control = self._cache_control(url_path)

        if self.headers.get("If-None-Match") == etag:
            self.send_response(304)
            self.send_header("ETag", etag)
            self.send_header("Cache-Control", cache_control)
            self.send_header("Vary", "Accept-Encoding")
            self.end_headers()
            return

        ext = os.path.splitext(path)[1].lower()
        accept = self.headers.get("Accept-Encoding", "")
        body = None
        encoding = None
        if ext in COMPRESS_EXT and "gzip" in accept:
            try:
                body = _gzip_cached(path, st)
                encoding = "gzip"
            except OSError:
                body = None
        if body is None:
            with open(path, "rb") as f:
                body = f.read()

        self.send_response(200)
        self.send_header("Content-Type", self.guess_type(path))
        self.send_header("Content-Length", str(len(body)))
        self.send_header("ETag", etag)
        self.send_header("Cache-Control", cache_control)
        self.send_header("Vary", "Accept-Encoding")
        self.send_header("Last-Modified", self.date_time_string(st.st_mtime))
        if encoding:
            self.send_header("Content-Encoding", encoding)
        self.end_headers()
        if not head:
            self.wfile.write(body)

    def log_message(self, fmt, *args):
        pass


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
    ThreadingHTTPServer.allow_reuse_address = True
    with ThreadingHTTPServer(("0.0.0.0", port), Handler) as srv:
        srv.serve_forever()
