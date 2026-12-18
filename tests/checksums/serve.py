#!/usr/bin/env python3
"""A local web server for the test: serves a folder, answers Range requests (HTTP 206) as a3s.fi does, and closes the
connection once in the middle of every file whose name contains "drop", so that the download has to continue.

Usage: serve.py FOLDER PORT
"""
import os
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

folder, port = sys.argv[1], int(sys.argv[2])
dropped = set()


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        path = os.path.join(folder, os.path.basename(self.path))
        if not os.path.isfile(path):
            self.send_error(404)
            return
        size, start = os.path.getsize(path), 0
        if self.headers.get("Range"):
            start = int(self.headers["Range"].split("=")[1].split("-")[0])
            self.send_response(206)
            self.send_header("Content-Range", "bytes %d-%d/%d" % (start, size - 1, size))
        else:
            self.send_response(200)
        self.send_header("Content-Length", str(size - start))
        self.end_headers()
        stop = size
        if "drop" in path and path not in dropped:
            dropped.add(path)
            stop = start + (size - start) // 2
        with open(path, "rb") as handle:
            handle.seek(start)
            self.wfile.write(handle.read(stop - start))
        if stop < size:
            self.close_connection = True

    def log_message(self, *args):
        pass


HTTPServer(("127.0.0.1", port), Handler).serve_forever()
