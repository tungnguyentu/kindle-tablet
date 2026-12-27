"""Tests for the X reader. Ardia is never called."""

import tempfile
import unittest
from pathlib import Path

from x_posts import MIN_REFRESH, XError, XPosts


def post(number, **values):
    return {"id": str(number), "handle": "ann", "author": "Ann", "time": "2026-12-27T08:00:00.000Z", "text": "Một\n\nHai",
            "quote": "", "article": "", "media": False, "more": False, **values}


class XPostsTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.now, self.asked, self.answer = 10000.0, [], {"posts": [post(11111), post(22222, more=True)], "blocks": []}
        self.x = XPosts(Path(folder.name), self.ask, lambda: self.now)

    def ask(self, request):
        self.asked.append(request)
        if isinstance(self.answer, Exception):
            raise self.answer
        return self.answer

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

    def test_only_known_posts_open(self):
        self.x.feed("saved", refresh=True)
        for bad in ("33333", "../token", "1", ""):
            with self.assertRaises(XError):
                self.x.post(bad)
        self.assertEqual(len(self.asked), 1)


if __name__ == "__main__":
    unittest.main()
