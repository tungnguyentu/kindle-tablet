"""Tests for the X reader. Ardia is never called."""

import tempfile
import unittest
from pathlib import Path

from x_posts import IMAGE_LIMIT, MIN_REFRESH, XError, XPosts, fetch_image


def post(number, **values):
    return {"id": str(number), "handle": "ann", "author": "Ann", "time": "2026-12-27T08:00:00.000Z", "text": "Một\n\nHai",
            "quote": "", "article": "", "media": False, "more": False, "images": [], **values}


def jpeg(width, height):
    size = height.to_bytes(2, "big") + width.to_bytes(2, "big")
    return b"\xff\xd8\xff\xe0\x00\x04ab\xff\xc0\x00\x0b\x08" + size + b"\x01\x01\x11\x00"


def picture(name, **values):
    return {"url": f"https://pbs.twimg.com/media/{name}.jpg", "video": False, "quote": False, **values}


class XPostsTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.now, self.asked, self.answer = 10000.0, [], {"posts": [post(11111), post(22222, more=True)], "blocks": []}
        self.fetched, self.broken = [], False
        self.x = XPosts(Path(folder.name), self.ask, lambda: self.now, self.fetch)

    def ask(self, request):
        self.asked.append(request)
        if isinstance(self.answer, Exception):
            raise self.answer
        return self.answer

    def fetch(self, url):
        self.fetched.append(url)
        if self.broken:
            raise OSError("x")
        return jpeg(680, 383)

    def test_x_is_opened_only_on_request_and_not_too_often(self):
        self.assertEqual(self.x.feed("saved")["posts"], [])
        self.assertEqual(self.asked, [])
        self.assertEqual(len(self.x.feed("saved", refresh=True)["posts"]), 2)
        self.x.feed("saved", refresh=True)
        self.assertEqual(len(self.asked), 1)
        self.now += MIN_REFRESH
        self.x.feed("saved", refresh=True)
        self.assertEqual(len(self.asked), 2)

    def test_a_failed_refresh_keeps_the_old_posts(self):
        self.x.feed("saved", refresh=True)
        self.now += MIN_REFRESH
        self.answer = XError("x")
        with self.assertRaises(XError):
            self.x.feed("saved", refresh=True)
        self.assertEqual(len(self.x.feed("saved")["posts"]), 2)

    def test_short_post_needs_no_visit(self):
        self.x.feed("saved", refresh=True)
        self.assertEqual([b["text"] for b in self.x.post("11111")["blocks"]], ["Một", "Hai"])
        self.assertEqual(len(self.asked), 1)

    def test_long_post_is_read_once(self):
        self.x.feed("saved", refresh=True)
        self.answer = {"posts": [post(22222, text="Đầy đủ")], "blocks": []}
        for _ in range(2):
            self.assertEqual(self.x.post("22222")["blocks"], [{"kind": "p", "text": "Đầy đủ"}])
        self.assertEqual([r["url"] for r in self.asked[1:]], ["https://x.com/ann/status/22222"])

    def test_pictures_are_loaded_once_and_never_leave_as_an_address(self):
        self.answer["posts"] = [post(11111, media=True, quote="Hay", images=[
            picture("A"), picture("B", video=True), picture("C", quote=True)])]
        self.x.feed("saved", refresh=True)
        for _ in range(2):
            blocks = self.x.post("11111")["blocks"]
            self.assertEqual([b["kind"] for b in blocks], ["p", "p", "image", "image", "note", "quote", "image"])
            self.assertEqual(blocks[2], {"kind": "image", "n": 0, "w": 680, "h": 383})
        self.assertEqual((len(self.fetched), len(self.asked)), (3, 1))
        self.assertEqual(self.x.image("11111", "2"), jpeg(680, 383))
        for bad in (("11111", "3"), ("11111", "../0"), ("11111", ""), ("33333", "0")):
            with self.assertRaises(XError):
                self.x.image(*bad)

    def test_a_missing_picture_is_tried_again(self):
        self.answer["posts"] = [post(11111, media=True, images=[picture("A")])]
        self.x.feed("saved", refresh=True)
        self.broken = True
        self.assertEqual(self.x.post("11111")["blocks"][-1]["kind"], "note")
        self.broken = False
        self.assertEqual(self.x.post("11111")["blocks"][-1]["kind"], "image")

    def test_an_article_keeps_the_place_of_its_pictures(self):
        self.answer["posts"] = [post(22222, article="Tên")]
        self.x.feed("saved", refresh=True)
        self.answer = {"posts": [], "blocks": [{"kind": "p", "text": "a"}] + [
            {"kind": "image", "url": picture(str(n))["url"]} for n in range(IMAGE_LIMIT + 2)] + [{"kind": "p", "text": "b"}]}
        blocks = self.x.post("22222")["blocks"]
        self.assertEqual((blocks[0]["text"], blocks[-1]["text"], len(blocks)), ("a", "b", IMAGE_LIMIT + 2))

    def test_a_post_from_an_older_version_is_read_again(self):
        old = post(11111, media=True)
        del old["images"]
        self.answer["posts"] = [old]
        self.x.feed("saved", refresh=True)
        self.answer = {"posts": [post(11111, media=True, images=[picture("A")])], "blocks": []}
        self.assertEqual(self.x.post("11111")["blocks"][-1]["kind"], "image")
        self.assertEqual(len(self.asked), 2)

    def test_pictures_come_only_from_the_picture_server(self):
        for bad in ("http://pbs.twimg.com/media/A.jpg", "https://127.0.0.1/media/A.jpg", "https://pbs.twimg.com.evil.example/a",
                    "https://user@pbs.twimg.com/media/A.jpg", "https://pbs.twimg.com/../x", "file:///etc/passwd"):
            with self.assertRaises(ValueError):
                fetch_image(bad)

    def test_only_known_posts_open(self):
        self.x.feed("saved", refresh=True)
        for bad in ("33333", "../token", "1", ""):
            with self.assertRaises(XError):
                self.x.post(bad)
        self.assertEqual(len(self.asked), 1)


if __name__ == "__main__":
    unittest.main()
