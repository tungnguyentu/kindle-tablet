"""Tests for the host service. Ardia and Claude are never called."""

import json
import subprocess
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from pathlib import Path
from types import SimpleNamespace

from chat import ChatError, ask_claude, clean_messages
from server import TabletServer, private_address
from test_x_posts import post
from x_posts import XPosts

TOKEN = "t" * 32


class ServerTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.gate, self.chats = threading.Event(), []
        self.server = TabletServer(("127.0.0.1", 0), TOKEN, XPosts(Path(folder.name), self.x), self.claude)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def x(self, request):
        self.gate.wait(5)
        return {"posts": [post(11111)], "blocks": []}

    def claude(self, messages):
        self.chats.append(messages)
        return "Chào bạn"

    def call(self, path, body=None, method="GET", token=TOKEN):
        data = None if body is None else json.dumps(body).encode()
        request = urllib.request.Request(f"http://127.0.0.1:{self.server.server_port}{path}", data, method=method,
                                         headers={"Authorization": f"Bearer {token}"})
        try:
            with urllib.request.urlopen(request, timeout=5) as answer:
                return answer.status, json.load(answer)
        except urllib.error.HTTPError as error:
            with error:
                return error.code, json.load(error)

    def wait(self, path):
        for _ in range(100):
            answer = self.call(path)[1]
            if not answer["busy"]:
                return answer
            time.sleep(0.02)
        self.fail("still busy")

    def test_token(self):
        for path in ("/feed?name=saved", "/nothing"):
            self.assertEqual(self.call(path, token="wrong")[0], 401)
        self.assertEqual(self.call("/nothing")[0], 404)

    def test_refresh_does_not_block_and_then_the_post_opens(self):
        self.assertEqual(self.call("/refresh?name=saved", method="POST")[1], {"busy": True})
        self.assertTrue(self.call("/feed?name=saved")[1]["busy"])
        self.gate.set()
        self.assertEqual(self.wait("/feed?name=saved")["posts"][0]["id"], "11111")
        self.assertEqual(self.wait("/post?id=11111")["post"]["blocks"][0]["text"], "Một")
        self.assertEqual(self.call("/post?id=99999")[0], 400)
        self.assertEqual(self.call("/refresh?name=other", method="POST")[0], 400)

    def test_a_repeated_question_is_asked_once(self):
        for _ in range(2):
            self.assertEqual(self.call("/chat?id=abcd1234", [{"role": "user", "text": "Chào"}], "POST")[0], 200)
        self.assertEqual(self.wait("/chat?id=abcd1234")["text"], "Chào bạn")
        self.assertEqual(len(self.chats), 1)
        for bad in ([], {}, [{"role": "assistant", "text": "x"}], [{"role": "user", "text": " "}]):
            self.assertEqual(self.call("/chat?id=abcd5678", bad, "POST")[0], 400)

    def test_only_a_home_address(self):
        self.assertEqual(private_address("192.168.1.10"), "192.168.1.10")
        self.assertEqual(private_address("100.64.0.10"), "100.64.0.10")
        for bad in ("0.0.0.0", "8.8.8.8", "x"):
            with self.assertRaises(ValueError):
                private_address(bad)


class ChatTest(unittest.TestCase):
    def test_claude_gets_no_tools_and_errors_are_plain(self):
        seen = []

        def run(argv, **options):
            seen.append((argv, options))
            return SimpleNamespace(returncode=0, stdout=json.dumps({"is_error": False, "result": " Được \n"}))

        talk = clean_messages([{"role": "user", "text": "a"}, {"role": "assistant", "text": "b"}, {"role": "user", "text": "c"}])
        self.assertEqual(ask_claude(talk, run), "Được")
        argv, options = seen[0]
        self.assertEqual(argv[argv.index("--tools") + 1], "")
        self.assertIn("--strict-mcp-config", argv)
        self.assertIn("c", options["input"])

        def slow(argv, **options):
            raise subprocess.TimeoutExpired(argv, 1)

        with self.assertRaises(ChatError):
            ask_claude(talk, slow)


if __name__ == "__main__":
    unittest.main()
