"""Posts from X, read in the user's own Ardia browser with the login that is already there.

Ardia opens a background tab only when the Kindle asks for new posts. There is no schedule.
Everything that was read stays in a cache, so the Kindle never waits for X twice for one post."""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import tempfile
import threading
import time
from pathlib import Path
from typing import Any

ARDIA = shutil.which("ardia") or os.path.expanduser("~/.local/bin/ardia")
SCRIPT = Path(__file__).resolve().parent / "x_page.js"
CACHE = Path.home() / ".cache/kindle-tablet/x"
FEEDS = {"saved": "https://x.com/i/bookmarks", "home": "https://x.com/home"}
LIST_LIMIT = 30
MIN_REFRESH = 300  # seconds between two visits to the same feed
TIMEOUT = 90
POST_ID = re.compile(r"[0-9]{5,20}")
HANDLE = re.compile(r"[A-Za-z0-9_]{1,15}")


class XError(Exception):
    """The message is shown on the Kindle."""


def ask_ardia(request: dict[str, Any]) -> dict[str, Any]:
    with tempfile.TemporaryDirectory(prefix="kindle-tablet-") as folder:
        out = Path(folder) / "out.json"
        script = f"const REQUEST = {json.dumps(request)};\n{SCRIPT.read_text('utf-8')}"
        try:
            done = subprocess.run(
                [ARDIA, "browse", "script", "--close", "--timeout", f"{TIMEOUT}s", "--out", str(out)],
                input=script, text=True, capture_output=True, timeout=TIMEOUT + 10, check=False,
            )
        except (OSError, subprocess.TimeoutExpired) as exc:
            raise XError("Ardia không trả lời") from exc
        if done.returncode == 2:
            raise XError("Hãy mở Ardia trên máy tính")
        if done.returncode or not out.exists():
            raise XError("Không đọc được X. Hãy xem X trong Ardia còn đăng nhập không")
        return json.loads(out.read_text("utf-8"))


def post_blocks(post: dict[str, Any]) -> list[dict[str, str]]:
    blocks = [{"kind": "p", "text": part.strip()} for part in post["text"].split("\n") if part.strip()]
    if post["quote"]:
        blocks.append({"kind": "quote", "text": post["quote"]})
    if post["media"]:
        blocks.append({"kind": "note", "text": "Bài có ảnh hoặc video, chỉ xem được trên X"})
    return blocks


class XPosts:
    def __init__(self, cache: Path = CACHE, ask=ask_ardia, clock=time.time) -> None:
        self.cache, self.ask, self.clock = cache, ask, clock
        self._lock = threading.Lock()  # one tab at a time

    def _load(self, name: str) -> dict[str, Any] | None:
        try:
            return json.loads((self.cache / f"{name}.json").read_text("utf-8"))
        except (OSError, ValueError):
            return None

    def _save(self, name: str, data: dict[str, Any]) -> dict[str, Any]:
        self.cache.mkdir(parents=True, exist_ok=True, mode=0o700)
        handle, temporary = tempfile.mkstemp(dir=self.cache)
        with os.fdopen(handle, "w", encoding="utf-8") as file:
            json.dump(data, file, ensure_ascii=False)
        os.replace(temporary, self.cache / f"{name}.json")
        return data

    def feed(self, name: str, refresh: bool = False) -> dict[str, Any]:
        """{"time": when it was read, "posts": [...]}. Without refresh it never opens X."""
        if name not in FEEDS:
            raise XError("Không có mục này")
        empty = {"time": 0, "posts": []}
        if not refresh:
            return self._load(name) or empty
        with self._lock:
            old = self._load(name) or empty
            if self.clock() - old["time"] < MIN_REFRESH:
                return old
            posts = self.ask({"url": FEEDS[name], "limit": LIST_LIMIT, "one": False})["posts"]
            return self._save(name, {"time": int(self.clock()), "posts": posts})

    def known(self, post_id: str) -> dict[str, Any]:
        """The id only selects from the lists that were read before."""
        posts = (post for name in FEEDS for post in self.feed(name)["posts"])
        post = next((post for post in posts if post["id"] == post_id), None)
        if post is None or not POST_ID.fullmatch(post_id) or not HANDLE.fullmatch(post["handle"]):
            raise XError("Không có bài này")
        return post

    def post(self, post_id: str) -> dict[str, Any]:
        """The whole post, with its text in blocks."""
        post = self.known(post_id)
        if not post["article"] and not post["more"]:
            return {**post, "blocks": post_blocks(post)}
        with self._lock:
            full = self._load(post_id)
            if full is None:
                url = f"https://x.com/{post['handle']}/status/{post_id}"
                answer = self.ask({"url": url, "limit": 20, "one": True})
                main = next((item for item in answer["posts"] if item["id"] == post_id), post)
                full = self._save(post_id, {**post, "blocks": answer["blocks"] or post_blocks(main)})
            return full
