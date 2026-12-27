"""Chat with Claude through the Claude CLI on this PC. Claude gets no tools, no MCP servers and no settings."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import tempfile

CLAUDE = shutil.which("claude") or os.path.expanduser("~/.local/bin/claude")
SYSTEM = (
    "Bạn là trợ lý trên một máy đọc sách e-ink nhỏ. Trả lời bằng ngôn ngữ của người hỏi, ngắn gọn, "
    "bằng chữ thường, không dùng Markdown, bảng hay emoji. Khi cần liệt kê, viết mỗi ý một dòng, bắt đầu bằng số."
)
MAX_TEXT = 40000  # room for a whole post to summarize
MAX_TURNS = 20
TIMEOUT = 120


class ChatError(Exception):
    """The message is shown on the Kindle."""


def clean_messages(raw) -> list[dict[str, str]]:
    """The conversation as the Kindle keeps it: user and assistant in turn, the user last."""
    if not isinstance(raw, list) or not raw:
        raise ChatError("Tin nhắn không hợp lệ")
    for index, message in enumerate(reversed(raw)):
        role = "assistant" if index % 2 else "user"
        if not isinstance(message, dict) or message.get("role") != role or not isinstance(message.get("text"), str) \
                or not message["text"].strip():
            raise ChatError("Tin nhắn không hợp lệ")
    if len(raw[-1]["text"]) > MAX_TEXT:
        raise ChatError("Tin nhắn quá dài")
    return [{"role": m["role"], "text": m["text"]} for m in raw[-MAX_TURNS:]]


def ask_claude(messages: list[dict[str, str]], run=subprocess.run) -> str:
    earlier, question = messages[:-1], messages[-1]["text"]
    prompt = question
    if earlier:
        prompt = f"Cuộc trò chuyện trước đó:\n{json.dumps(earlier, ensure_ascii=False)}\n\nTin nhắn mới:\n{question}"
    try:
        with tempfile.TemporaryDirectory(prefix="kindle-tablet-") as folder:  # no project files around
            done = run(
                [CLAUDE, "-p", "--model", "sonnet", "--tools", "", "--strict-mcp-config", "--setting-sources", "",
                 "--no-session-persistence", "--system-prompt", SYSTEM, "--output-format", "json"],
                input=prompt, text=True, capture_output=True, timeout=TIMEOUT, cwd=folder, check=False,
            )
        answer = json.loads(done.stdout)
        if done.returncode or answer.get("is_error") or not answer["result"].strip():
            raise ChatError("Claude báo lỗi. Hãy thử lại")
        return answer["result"].strip()
    except subprocess.TimeoutExpired as exc:
        raise ChatError("Claude trả lời quá lâu") from exc
    except (OSError, ValueError, KeyError, AttributeError) as exc:
        raise ChatError("Không gọi được Claude trên máy tính") from exc
