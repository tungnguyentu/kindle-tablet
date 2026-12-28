"""The real host service with invented posts and answers, for the simulator. It never opens X or Claude.
Usage: python3 tools/fake_host.py    Port 8779, token "t" * 32. A question with the word "lỗi" fails."""
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "host"))
from chat import ChatError  # noqa: E402
from server import TabletServer  # noqa: E402
from x_posts import XPosts  # noqa: E402

LONG = ("Màn hình mực điện tử không tự phát sáng như điện thoại. Nó phản chiếu ánh sáng xung quanh, "
        "gần giống một trang giấy in. Hình ảnh đứng yên giữa hai lần vẽ, nên mắt không phải chịu nhấp nháy. "
        "Màn hình chỉ tốn điện khi đổi trang, vì vậy một lần sạc dùng được nhiều ngày.")
# (author, article title, short text, quote)
POSTS = [
    ("Minh Anh", "Vì sao màn hình mực điện tử ít làm mỏi mắt", "", ""),
    ("Hoàng Long", "", "Mình đọc sách 20 phút trước khi ngủ, thay cho lướt điện thoại.\nSau một tháng, thấy ngủ ngon hơn hẳn.", "Thói quen nhỏ, làm đều mỗi ngày."),
    ("Thu Hà", "Năm mẹo giữ pin máy đọc sách lâu hơn", "", ""),
    ("Quang Huy", "", "Góc làm việc hôm nay: một tách trà, một cuốn sổ và chiếc Kindle cũ.", ""),
    ("Lan Phương", "", "Cách mình ghi chú khi đọc: viết lại ý chính bằng lời của mình, không chép nguyên văn.", ""),
]


def post(number):
    author, title, text, quote = POSTS[(number - 1) % len(POSTS)]
    return {"id": str(2100000000000000000 + number), "handle": f"tacgia_{number}", "author": author,
            "time": time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(time.time() - number * 5000)),
            "text": text, "quote": quote, "article": title, "media": number % 5 == 4, "more": number % 5 == 0}


def ask_x(request):
    time.sleep(3)
    if not request["one"]:
        return {"posts": [post(n) for n in range(1, 24 if "bookmarks" in request["url"] else 13)], "blocks": []}
    blocks = [{"kind": "title", "text": POSTS[0][1]}]
    for part in range(1, 7):
        blocks += [{"kind": "h", "text": f"Phần {part}"}, {"kind": "p", "text": LONG}, {"kind": "li", "text": "Ý thứ nhất"},
                   {"kind": "li", "text": "Ý thứ hai"}, {"kind": "code", "text": "for i in range(3):\n    print(i)"}]
    return {"posts": [], "blocks": blocks}


def ask_claude(messages):
    time.sleep(2)
    if "lỗi" in messages[-1]["text"]:
        raise ChatError("Claude báo lỗi. Hãy thử lại")
    return (f"Đây là câu trả lời số {(len(messages) + 1) // 2}.\n1. Nấu cơm trước, mất khoảng 20 phút.\n"
            "2. Rán đậu, rồi cho cà chua vào đun nhỏ lửa.\n\n" + "Tổng thời gian khoảng 30 phút. " * (12 if len(messages) > 2 else 1)).strip()


with tempfile.TemporaryDirectory() as cache:
    TabletServer(("127.0.0.1", 8779), "t" * 32, XPosts(Path(cache), ask_x), ask_claude).serve_forever()
