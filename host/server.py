#!/usr/bin/env python3
"""Kindle Tablet host service: posts from X and chat with Claude, for one Kindle on the home network or on Tailscale.

Slow work runs in a thread. The Kindle gets {"busy": true} at once and asks again."""

from __future__ import annotations

import argparse
import hmac
import ipaddress
import json
import logging
import os
import re
import signal
import stat
import threading
from collections import OrderedDict
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from chat import ChatError, ask_claude, clean_messages
from x_posts import FEEDS, XError, XPosts

TOKEN_FILE = Path.home() / ".config/kindle-tablet/token"
TOKEN_RE = re.compile(r"[A-Za-z0-9_-]{32,128}")
CHAT_ID = re.compile(r"[a-z0-9]{8,32}")
MAX_BODY = 256 * 1024
log = logging.getLogger("kindle_tablet")


def load_token(path: Path) -> str:
    info = path.stat()
    if not stat.S_ISREG(info.st_mode) or info.st_mode & 0o077:
        raise ValueError("the token file must be a regular file that only its owner can read")
    token = path.read_text("utf-8").strip()
    if not TOKEN_RE.fullmatch(token):
        raise ValueError("the token must be 32-128 characters of [A-Za-z0-9_-]")
    return token


TAILSCALE = ipaddress.IPv4Network("100.64.0.0/10")


def private_address(raw: str) -> str:
    address = ipaddress.IPv4Address(raw)
    if address.is_unspecified or not (address.is_loopback or address.is_private or address in TAILSCALE):
        raise ValueError("--bind must be a loopback, private or Tailscale IPv4 address")
    return str(address)


class Jobs:
    """Runs each named piece of work once. The last results stay for a Kindle that asks again."""

    def __init__(self, keep: int = 50) -> None:
        self._jobs: OrderedDict[str, dict] = OrderedDict()
        self._lock, self._keep = threading.Lock(), keep

    def start(self, key: str, work, again: bool = False) -> None:
        with self._lock:
            job = self._jobs.get(key)
            if job and (job["busy"] or not again):
                return
            job = self._jobs[key] = {"busy": True, "error": "", "result": None}
            self._jobs.move_to_end(key)
            for old in [k for k, j in self._jobs.items() if not j["busy"]][:max(0, len(self._jobs) - self._keep)]:
                del self._jobs[old]
        threading.Thread(target=self._run, args=(job, work), name=key, daemon=True).start()

    def _run(self, job: dict, work) -> None:
        try:
            job["result"] = work()
        except (XError, ChatError) as exc:
            job["error"] = str(exc)
        except Exception:
            log.exception("job failed")
            job["error"] = "Lỗi trên máy tính"
        job["busy"] = False

    def get(self, key: str) -> dict:
        return self._jobs.get(key) or {"busy": False, "error": "", "result": None}


class TabletServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, token: str, posts: XPosts | None = None, ask=ask_claude) -> None:
        self.token, self.posts, self.ask, self.jobs = token, posts or XPosts(), ask, Jobs()
        super().__init__(address, Handler)


class Handler(BaseHTTPRequestHandler):
    server_version, sys_version, timeout = "KindleTablet", "", 10

    def log_message(self, fmt, *args) -> None:
        log.info("%s %s", self.address_string(), fmt % args)

    def _send(self, status: int, payload: dict | bytes) -> None:
        picture = isinstance(payload, bytes)
        body = payload if picture else json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "image/jpeg" if picture else "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _handle(self, routes: dict) -> None:
        expected = f"Bearer {self.server.token}".encode()
        if not hmac.compare_digest((self.headers.get("Authorization") or "").encode("utf-8", "replace"), expected):
            return self._send(401, {"error": "Sai mã truy cập"})
        url = urlsplit(self.path)
        route = routes.get(url.path)
        if route is None:
            return self._send(404, {"error": "Không tìm thấy"})
        try:
            self._send(200, route({key: values[0] for key, values in parse_qs(url.query).items()}))
        except (XError, ChatError) as exc:
            self._send(400, {"error": str(exc)})

    def do_GET(self) -> None:
        self._handle({"/feed": self._feed, "/post": self._post, "/image": self._image, "/chat": self._answer})

    def do_POST(self) -> None:
        self._handle({"/refresh": self._refresh, "/chat": self._ask})

    def _feed(self, query: dict) -> dict:
        name = query.get("name", "")
        feed, job = self.server.posts.feed(name), self.server.jobs.get(f"feed:{name}")
        return {**feed, "busy": job["busy"], "error": job["error"]}

    def _refresh(self, query: dict) -> dict:
        name = query.get("name", "")
        if name not in FEEDS:
            raise XError("Không có mục này")
        self.server.jobs.start(f"feed:{name}", lambda: self.server.posts.feed(name, refresh=True), again=True)
        return {"busy": True}

    def _post(self, query: dict) -> dict:
        post_id = query.get("id", "")
        self.server.posts.known(post_id)
        key = f"post:{post_id}"
        if self.server.jobs.get(key)["error"] and "retry" not in query:
            return {"busy": False, "error": self.server.jobs.get(key)["error"], "post": None}
        self.server.jobs.start(key, lambda: self.server.posts.post(post_id), again="retry" in query)
        job = self.server.jobs.get(key)
        return {"busy": job["busy"], "error": job["error"], "post": job["result"]}

    def _image(self, query: dict) -> bytes:
        return self.server.posts.image(query.get("id", ""), query.get("n", ""))

    def _ask(self, query: dict) -> dict:
        chat = self._chat_id(query)
        length = self.headers.get("Content-Length") or ""
        if not length.isdigit() or int(length) > MAX_BODY:
            raise ChatError("Tin nhắn quá dài")
        try:
            messages = clean_messages(json.loads(self.rfile.read(int(length))))
        except ValueError as exc:
            raise ChatError("Tin nhắn không hợp lệ") from exc
        self.server.jobs.start(f"chat:{chat}", lambda: self.server.ask(messages))
        return {"busy": True}

    def _answer(self, query: dict) -> dict:
        job = self.server.jobs.get(f"chat:{self._chat_id(query)}")
        return {"busy": job["busy"], "error": job["error"], "text": job["result"]}

    @staticmethod
    def _chat_id(query: dict) -> str:
        """One id for one question, made by the Kindle. A repeated request does not ask Claude twice."""
        if not CHAT_ID.fullmatch(query.get("id", "")):
            raise ChatError("Tin nhắn không hợp lệ")
        return query["id"]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bind", type=private_address, default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8772)
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    server = TabletServer((args.bind, args.port), load_token(Path(os.environ.get("KINDLE_TABLET_TOKEN_FILE") or TOKEN_FILE)))
    signal.signal(signal.SIGTERM, lambda *_: threading.Thread(target=server.shutdown).start())
    log.info("listening on %s:%s", args.bind, args.port)
    server.serve_forever()


if __name__ == "__main__":
    main()
