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
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

ARDIA = shutil.which("ardia") or os.path.expanduser("~/.local/bin/ardia")
SCRIPT = Path(__file__).resolve().parent / "x_page.js"
CACHE = Path.home() / ".cache/kindle-tablet/x"
FEEDS = {"saved": "https://x.com/i/bookmarks", "home": "https://x.com/home"}
LIST_LIMIT = 30
MIN_REFRESH = 300  # seconds between two visits to the same feed
TIMEOUT = 90
POST_ID = re.compile(r"[0-9]{5,20}")
HANDLE = re.compile(r"[A-Za-z0-9_]{1,15}")
IMAGE_PATH = re.compile(r"/[A-Za-z0-9_/-]+(\.[a-z]+)?")
IMAGE_LIMIT = 12  # pictures in one post
IMAGE_BYTES = 2 * 1024 * 1024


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


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def fetch_image(url: str) -> bytes:
    """The small JPEG version from the public picture server of X. No login is sent."""
    parts = urlsplit(url)
    if parts.scheme != "https" or parts.netloc != "pbs.twimg.com" or not IMAGE_PATH.fullmatch(parts.path):
        raise ValueError("not a picture of X")
    path = parts.path.rsplit(".", 1)[0]
    # A video cover has no format to choose. It is a JPEG already.
    small = f"{path}?format=jpg&name=small" if path.startswith("/media/") else f"{parts.path}?name=small"
    request = urllib.request.Request(f"https://pbs.twimg.com{small}", headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.build_opener(NoRedirect).open(request, timeout=15) as answer:
        data = answer.read(IMAGE_BYTES + 1)
    if len(data) > IMAGE_BYTES:
        raise ValueError("picture too large")
    return data


def jpeg_size(data: bytes) -> tuple[int, int]:
    """Width and height, so the Kindle can lay out the page before it has the picture."""
    at = 2
    while data[:2] == b"\xff\xd8" and at + 9 <= len(data) and data[at] == 0xFF:
        marker, length = data[at + 1], int.from_bytes(data[at + 2:at + 4], "big")
        if 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
            height, width = int.from_bytes(data[at + 5:at + 7], "big"), int.from_bytes(data[at + 7:at + 9], "big")
            if width and height:
                return width, height
            break
        at += 2 + length
    raise ValueError("not a JPEG")


def image_blocks(images: list[dict[str, Any]]) -> list[dict[str, str]]:
    blocks = []
    for image in images:
        blocks.append({"kind": "image", "url": image["url"]})
        if image["video"]:
            blocks.append({"kind": "note", "text": "Video, xem trên X"})
    return blocks


def post_blocks(post: dict[str, Any]) -> list[dict[str, str]]:
    images = post.get("images", [])
    blocks = [{"kind": "p", "text": part.strip()} for part in post["text"].split("\n") if part.strip()]
    blocks += image_blocks([image for image in images if not image["quote"]])
    if post["quote"]:
        blocks.append({"kind": "quote", "text": post["quote"]})
    blocks += image_blocks([image for image in images if image["quote"]])
    if post["media"] and not images:
        blocks.append({"kind": "note", "text": "Bài có ảnh hoặc video, chỉ xem được trên X"})
    return blocks


class XPosts:
    def __init__(self, cache: Path = CACHE, ask=ask_ardia, clock=time.time, fetch=fetch_image) -> None:
        self.cache, self.ask, self.clock, self.fetch = cache, ask, clock, fetch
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
        """The whole post, with its text in blocks. Its pictures are in the cache afterwards."""
        post = self.known(post_id)
        # Posts read by an older version have no "images", so a post with media is read again.
        visit = post["article"] or post["more"] or (post["media"] and "images" not in post)
        if not visit and not post.get("images"):
            return {**post, "blocks": post_blocks(post)}
        with self._lock:
            full = self._load(post_id)
            if full is not None and "images" in full:
                return full
            main, blocks = post, []
            if visit:
                url = f"https://x.com/{post['handle']}/status/{post_id}"
                answer = self.ask({"url": url, "limit": 20, "one": True})
                main = next((item for item in answer["posts"] if item["id"] == post_id), post)
                blocks = answer["blocks"]
            blocks, complete = self._pictures(post_id, blocks or post_blocks(main))
            full = {**post, "images": main.get("images", []), "blocks": blocks}
            return self._save(post_id, full) if complete else full

    def _pictures(self, post_id: str, blocks: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], bool]:
        """Puts the pictures in the cache. A block then has a number and a size instead of an address."""
        wanted = [block for block in blocks if block["kind"] == "image"][:IMAGE_LIMIT]

        def load(number: int) -> dict[str, Any] | None:
            try:
                data = self.fetch(wanted[number]["url"])
                width, height = jpeg_size(data)
            except (OSError, ValueError):
                return None
            folder = self.cache / "images"
            folder.mkdir(parents=True, exist_ok=True, mode=0o700)
            # ponytail: pictures stay forever, about 60 KB each. Delete the folder when it gets too large.
            (folder / f"{post_id}-{number}.jpg").write_bytes(data)
            return {"kind": "image", "n": number, "w": width, "h": height}

        with ThreadPoolExecutor(4) as pool:
            loaded = list(pool.map(load, range(len(wanted))))
        done, out = iter(loaded), []
        for block in blocks:
            if block["kind"] != "image":
                out.append(block)
            elif (picture := next(done, False)) is not False:  # False is a picture over the limit
                out.append(picture or {"kind": "note", "text": "Không tải được ảnh này"})
        return out, None not in loaded

    def image(self, post_id: str, number: str) -> bytes:
        self.known(post_id)
        if not re.fullmatch(r"[0-9]{1,2}", number):
            raise XError("Không có ảnh này")
        try:
            return (self.cache / "images" / f"{post_id}-{int(number)}.jpg").read_bytes()
        except OSError as exc:
            raise XError("Không có ảnh này") from exc
