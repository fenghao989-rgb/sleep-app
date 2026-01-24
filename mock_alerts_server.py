#!/usr/bin/env python3
from http.server import HTTPServer, BaseHTTPRequestHandler
import json
import sys

class Handler(BaseHTTPRequestHandler):
    def _set_headers(self, code=200):
        self.send_response(code)
        self.send_header('Content-Type', 'application/json')
        self.end_headers()

    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header('Access-Control-Allow-Origin', '*')
        self.send_header('Access-Control-Allow-Methods', 'POST, OPTIONS')
        self.send_header('Access-Control-Allow-Headers', 'Content-Type')
        self.end_headers()

    def do_POST(self):
        if self.path != '/alerts':
            self._set_headers(404)
            self.wfile.write(json.dumps({'error':'not_found'}).encode())
            return
        length = int(self.headers.get('content-length', 0))
        body = self.rfile.read(length) if length else b''
        try:
            data = json.loads(body.decode() or '{}')
        except Exception as e:
            data = {'raw': body.decode(errors='ignore')}
        print('=== /alerts received ===')
        print(json.dumps(data, ensure_ascii=False, indent=2))
        sys.stdout.flush()
        # respond with mocked info
        self._set_headers(200)
        resp = {'ok': True, 'info': {'mocked': True}}
        self.wfile.write(json.dumps(resp).encode())

if __name__ == '__main__':
    port = 3000
    print(f'Starting mock alerts server on :{port}')
    HTTPServer(('0.0.0.0', port), Handler).serve_forever()
