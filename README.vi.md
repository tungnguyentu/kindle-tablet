# Kindle Tablet

[English](README.md) | Tiếng Việt

Biến một chiếc Kindle đã jailbreak thành máy tính bảng nhỏ: đọc sách, đọc bài từ X, ghi chú, quản lý việc cần làm và hỏi AI, ngay trong KOReader.

<img src="docs/images/home.png" width="360" alt="Màn hình chính với sáu ứng dụng">

Dự án gồm hai phần:

- `kindletablet.koplugin`: plugin KOReader, vẽ màn hình chính và các ứng dụng.
- `host`: dịch vụ Python chạy trên máy tính, chỉ dùng thư viện chuẩn. Nó lấy bài từ X và hỏi Claude thay cho Kindle.

Sách, ghi chú và việc cần làm nằm trên Kindle, nên dùng được cả khi không có mạng. Đọc bài mới và Chat AI cần máy tính đang bật.

## Các ứng dụng

Ảnh dưới đây chụp từ KOReader bản máy tính, với dữ liệu mẫu.

| | | |
|---|---|---|
| **Đọc sách**<br><img src="docs/images/books.png" width="260" alt="Danh sách sách"> | **Trang sách**<br><img src="docs/images/reader.png" width="260" alt="Trang sách có biểu tượng ngôi nhà ở góc"> | **Đọc báo**<br><img src="docs/images/news.png" width="260" alt="Danh sách bài từ X"> |
| **Một bài**<br><img src="docs/images/post.png" width="260" alt="Nội dung một bài"> | **Ghi chú**<br><img src="docs/images/notes.png" width="260" alt="Danh sách ghi chú"> | **Sửa ghi chú**<br><img src="docs/images/editor.png" width="260" alt="Bàn phím để sửa ghi chú"> |
| **Việc cần làm**<br><img src="docs/images/tasks.png" width="260" alt="Danh sách việc theo ngày"> | **Chat AI**<br><img src="docs/images/chat.png" width="260" alt="Một câu hỏi và câu trả lời"> | **Kindle Deck**<br><img src="docs/images/deck.png" width="260" alt="Kindle Deck có nút Tablet"> |

- **Đọc sách** hiện sách trong thư mục chính của KOReader, hoặc thư mục `documents` nếu bạn chưa đặt. Sách đọc gần đây nằm trên cùng.
- **Đọc báo** có hai mục: "Đã lưu" là các bài bạn đánh dấu trên X, "Bảng tin" là trang chủ X. Bấm nút tải lại ở góc trên để lấy bài mới, mỗi mục tối đa 30 bài và cách nhau ít nhất 5 phút. Ảnh và video không hiện. Bài đã mở đọc lại được khi không có mạng.
- **Tóm tắt** ở cuối mỗi bài gửi bài đó sang Chat AI.
- **Ghi chú** tự lưu khi bạn đóng. Bàn phím tiếng Việt gõ kiểu Telex.
- **Việc cần làm** xếp theo quá hạn, hôm nay, ngày mai và sau đó. Chạm vào ô vuông để đánh dấu xong, chạm vào tên để sửa, giữ lâu để xóa. Việc đã xong ẩn đi từ ngày hôm sau.
- **Chat AI** giữ một cuộc trò chuyện. Nút + bắt đầu cuộc mới, "Lưu ghi chú" chép câu trả lời sang Ghi chú.
- **Kindle Deck** mở [Kindle Deck](https://github.com/tungnguyentu/kindle-deck) nếu bạn đã cài plugin đó.

### Về màn hình chính

Trong mọi ứng dụng, chạm vào ngôi nhà ở góc trên bên trái. Khi đang đọc sách, ngôi nhà nhỏ hơn và nằm trong lề trang, nhưng cả vùng góc đó đều chạm được. Trong Kindle Deck, bấm nút "Tablet".

"Thoát" trên màn hình chính đưa bạn về danh sách file của KOReader.

### Ngủ và nút nguồn

Khi KOReader đang mở, plugin bỏ qua nút nguồn, nên nút bị mòn hoặc quá nhạy không làm Kindle ngủ được. Muốn cho máy ngủ, chạm "Ngủ" trên màn hình chính. Hẹn giờ tự ngủ của KOReader vẫn hoạt động. Muốn đánh thức máy, bấm nút nguồn. Nếu bạn giữ nút nguồn, máy vẫn khởi động lại.

## Yêu cầu

- Kindle đã jailbreak, có KOReader. Dự án được viết và thử trên Kindle Basic 3 (KT4, 600 × 800) với KOReader v2026.07.1.
- Máy tính Linux có Python 3.10 trở lên.
- Cho Đọc báo: trình duyệt Ardia đang mở trên máy tính và đã đăng nhập X. Dự án không dùng API của X.
- Cho Chat AI: Claude CLI (`claude`) đã đăng nhập trên máy tính.
- Để dùng ngoài nhà: Tailscale trên cả hai máy.

## Cài đặt

### 1. Máy tính

Tải dự án về rồi tạo mã truy cập:

```sh
git clone https://github.com/tungnguyentu/kindle-tablet.git ~/Work/kindle-tablet
mkdir -p ~/.config/kindle-tablet ~/.config/systemd/user
(umask 077; python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > ~/.config/kindle-tablet/token)
cp ~/Work/kindle-tablet/systemd/kindle-tablet.service ~/.config/systemd/user/
```

Trong `~/.config/systemd/user/kindle-tablet.service`, sửa `--bind` thành địa chỉ của máy tính. Lệnh `tailscale ip -4` cho địa chỉ Tailscale, dùng được cả ở nhà lẫn bên ngoài. Nếu chỉ dùng ở nhà, bạn điền địa chỉ trong mạng nhà. Nếu bạn để dự án ở thư mục khác, sửa cả đường dẫn. Sau đó bật dịch vụ:

```sh
systemctl --user daemon-reload
systemctl --user enable --now kindle-tablet
```

Nếu máy tính dùng tường lửa, mở cổng TCP 8772 cho riêng Kindle.

### 2. Kindle

Tạo `~/.config/kindle-tablet/config.lua`. Thay `100.64.0.10` bằng địa chỉ bạn đã điền ở `--bind`:

```sh
(umask 077; printf 'return {\n    url = "http://100.64.0.10:8772",\n    token = "%s",\n    proxy = "http://127.0.0.1:1056",\n}\n' \
    "$(cat ~/.config/kindle-tablet/token)" > ~/.config/kindle-tablet/config.lua)
```

`proxy` là HTTP proxy của Tailscale trên chính chiếc Kindle, cần khi Tailscale chạy ở chế độ userspace. Đổi `1056` thành cổng của bạn. Nếu dùng địa chỉ trong mạng nhà, bỏ dòng `proxy`.

Thoát KOReader, cắm Kindle qua USB, rồi chép plugin và `config.lua` vào:

```sh
cp -r ~/Work/kindle-tablet/kindletablet.koplugin /run/media/$USER/Kindle/koreader/plugins/
cp ~/.config/kindle-tablet/config.lua /run/media/$USER/Kindle/koreader/plugins/kindletablet.koplugin/
```

Ngắt Kindle an toàn, mở lại KOReader, vào menu "More tools" và chọn "Kindle Tablet".

### 3. Cập nhật qua Wi-Fi (không bắt buộc)

`deploy.sh` dùng chung khóa SSH `~/.ssh/kindle_deck_ed25519` và file địa chỉ `~/.config/kindle-deck/kindle-ip` với Kindle Deck. Cách tạo hai thứ này có trong [README của Kindle Deck](https://github.com/tungnguyentu/kindle-deck/blob/main/README.vi.md#3-cập-nhật-qua-wi-fi-không-bắt-buộc). Lệnh cần `luajit`, và máy chủ SSH của KOReader phải đang bật:

```sh
~/Work/kindle-tablet/deploy.sh
```

Lệnh chạy kiểm tra của plugin, chép bản mới, và giữ bản trước ở `/mnt/us/kindletablet-previous` trên Kindle. Sau đó bạn mở lại KOReader.

## Bảo mật và dữ liệu gửi ra ngoài

- Dịch vụ chỉ nghe ở địa chỉ nội bộ hoặc Tailscale, và yêu cầu mã truy cập ở mọi lần gọi.
- Kết nối là HTTP. Tailscale mã hóa đường truyền. Mạng nhà thì không, nên chỉ dùng trong mạng bạn tin tưởng.
- Ghi chú, việc cần làm và cuộc trò chuyện lưu trên Kindle, không mã hóa. Người cầm máy đọc được.
- Câu hỏi, các tin nhắn trước trong cuộc trò chuyện và bài bạn bấm "Tóm tắt" được gửi tới Claude. Claude chạy không có công cụ nào, nên không đọc được file trên máy tính.
- Ardia chỉ mở X khi bạn tải lại danh sách hoặc mở một bài dài lần đầu. Nó đọc và cuộn trang trong một tab riêng, không bấm gì. Bài đã đọc lưu ở `~/.cache/kindle-tablet/x`.

## Khi có lỗi

- "Chưa kết nối được máy tính.": xem Wi-Fi và Tailscale trên Kindle, rồi chạy `systemctl --user status kindle-tablet` trên máy tính.
- "Hãy mở Ardia trên máy tính": Ardia chưa chạy.
- "Không đọc được X…": mở X trong Ardia và xem còn đăng nhập không.
- Vẫn thấy bản cũ sau khi cập nhật: thoát hẳn KOReader rồi mở lại.

## Phát triển

```sh
(cd host && python3 -m unittest)
(cd kindletablet.koplugin && for t in test_*.lua; do luajit "$t" || break; done)
```

`tools/sim.sh` chạy KOReader thật ở cỡ màn hình Kindle trên một màn hình ẩn, và `tools/fake_host.py` trả lời thay cho X và Claude. Cách dùng có trong [AGENTS.md](AGENTS.md).

Biểu tượng lấy từ [Tabler Icons](https://tabler.io/icons), giấy phép MIT (`kindletablet.koplugin/icons/LICENSE-tabler-icons`).
