#!/usr/bin/env python3
"""Local mock auth service used only when capturing documentation screenshots."""

import json
import os
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(os.environ.get("DEMO_AUTH_PORT", "18991"))
TOKEN = "demo-session-token"


class Handler(BaseHTTPRequestHandler):
    server_version = "JN-Demo-Auth/1.0"

    def log_message(self, fmt, *args):  # noqa: A003 - silence access logs
        return

    def _send(self, status, payload):
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):  # noqa: N802
        path = self.path.split("?", 1)[0]
        if path == "/health":
            self._send(200, {"ok": True, "service": "jn-demo-auth"})
            return
        if path == "/api/auth/config.php":
            self._send(200, {
                "ok": True,
                "data": {
                    "jnqj_client_id": "jnr_demo_client",
                    "jnqj_enabled": True,
                    "email_enabled": True,
                    "email_from": "no-reply@jnqj.net",
                    "website": "https://router.jnqj.net",
                },
            })
            return
        if path == "/api/auth/me.php":
            header = self.headers.get("Authorization", "")
            if header != "Bearer " + TOKEN:
                self._send(401, {"ok": False, "code": "unauthorized", "message": "登录会话已失效"})
                return
            self._send(200, {
                "ok": True,
                "data": {
                    "token": TOKEN,
                    "device_id": "demo-device-001",
                    "expires_at": int(time.time()) + 30 * 86400,
                    "user": {
                        "id": "1",
                        "email": "jenico@jnqj.net",
                        "display_name": "Jenico",
                        "provider": "jnqj",
                        "verified": True,
                    },
                },
            })
            return
        self._send(404, {"ok": False, "message": "not found"})

    def do_POST(self):  # noqa: N802
        length = int(self.headers.get("Content-Length", "0") or "0")
        if length > 0:
            self.rfile.read(length)
        path = self.path.split("?", 1)[0]
        if path == "/api/auth/logout.php":
            self._send(200, {"ok": True, "data": {}})
            return
        self._send(404, {"ok": False, "message": "not found"})


if __name__ == "__main__":
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    print(f"JN demo auth server listening on http://127.0.0.1:{PORT}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
