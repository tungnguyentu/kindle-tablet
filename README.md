# Kindle Tablet

English | [Tiếng Việt](README.vi.md)

Turn a jailbroken Kindle into a small tablet. Read books and posts from X, take notes, keep a task list and ask an AI, all inside KOReader.

<img src="docs/images/home.png" width="360" alt="Home screen with six apps">

The project has two parts:

- `kindletablet.koplugin`: a KOReader plugin that draws the home screen and the apps.
- `host`: a Python service on your PC that uses only the standard library. It reads X and asks Claude for the Kindle.

Books, notes and tasks stay on the Kindle, so they work without a network. New posts and the AI chat need the PC to be on. The user interface is in Vietnamese.

## Apps

These pictures come from the desktop build of KOReader, with sample data.

| | | |
|---|---|---|
| **Books**<br><img src="docs/images/books.png" width="260" alt="Book list"> | **A book page**<br><img src="docs/images/reader.png" width="260" alt="Book page with a home icon in the corner"> | **Posts**<br><img src="docs/images/news.png" width="260" alt="List of posts from X"> |
| **A post**<br><img src="docs/images/post.png" width="260" alt="Text of one post"> | **Notes**<br><img src="docs/images/notes.png" width="260" alt="Note list"> | **Note editor**<br><img src="docs/images/editor.png" width="260" alt="Keyboard of the note editor"> |
| **Tasks**<br><img src="docs/images/tasks.png" width="260" alt="Tasks grouped by day"> | **Chat AI**<br><img src="docs/images/chat.png" width="260" alt="A question and its answer"> | **Kindle Deck**<br><img src="docs/images/deck.png" width="260" alt="Kindle Deck with the Tablet button"> |

- **Books** shows the books in the home folder of KOReader, or in `documents` if you did not set one. The books that you read last are at the top.
- **Posts** has two lists: the left tab is your X bookmarks, the right tab is your X home page. Tap the reload button in the top corner to get new posts. One list holds up to 30 posts, and two reloads of a list are at least 5 minutes apart. Pictures and videos do not show. You can read an opened post again without a network.
- **Summarize**, the button in the bottom left corner of a post, sends that post to the AI chat.
- **Notes** saves when you close a note. The Vietnamese keyboard uses Telex typing.
- **Tasks** groups your tasks into overdue, today, tomorrow and later. Tap the box to finish a task, tap the name to edit it, hold it to delete it. A finished task goes away the next day.
- **Chat AI** keeps one conversation. The + button starts a new one. The right button below the answer copies it to your notes.
- **Kindle Deck** opens [Kindle Deck](https://github.com/tungnguyentu/kindle-deck) if you installed that plugin.

### Go back to the home screen

In every app, tap the house in the top left corner. On a book page the house is smaller and sits in the page margin, but the whole corner accepts the tap. In Kindle Deck, tap "Tablet".

To open the KOReader file list, tap the exit button to the left of the Wi-Fi icon on the home screen.

### Sleep and the power button

While KOReader is open, the plugin ignores the power button, so a worn or very sensitive button cannot put the Kindle to sleep. To sleep, tap the button to the left of the exit button on the home screen. The auto suspend timer of KOReader still works. To wake the Kindle, press the power button. If you hold the power button, the Kindle still restarts.

## Requirements

- A jailbroken Kindle with KOReader. The project was written for and tested on a Kindle Basic 3 (KT4, 600 × 800) with KOReader v2026.07.1.
- A Linux PC with Python 3.10 or later.
- For posts: the Ardia browser, open on the PC and signed in to X. The project does not use the X API.
- For the AI chat: the Claude CLI (`claude`), signed in on the PC.
- For use away from home: Tailscale on both devices.

## Setup

### 1. PC

Download the project and create an access token:

```sh
git clone https://github.com/tungnguyentu/kindle-tablet.git ~/Work/kindle-tablet
mkdir -p ~/.config/kindle-tablet ~/.config/systemd/user
(umask 077; python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > ~/.config/kindle-tablet/token)
cp ~/Work/kindle-tablet/systemd/kindle-tablet.service ~/.config/systemd/user/
```

In `~/.config/systemd/user/kindle-tablet.service`, set `--bind` to the address of the PC. The command `tailscale ip -4` shows the Tailscale address, which works at home and away. For home use only, enter the address in your home network. If the project is in a different folder, change the path too. Then start the service:

```sh
systemctl --user daemon-reload
systemctl --user enable --now kindle-tablet
```

If the PC has a firewall, open TCP port 8772 for the Kindle only.

### 2. Kindle

Create `~/.config/kindle-tablet/config.lua`. Replace `100.64.0.10` with the address that you set in `--bind`:

```sh
(umask 077; printf 'return {\n    url = "http://100.64.0.10:8772",\n    token = "%s",\n    proxy = "http://127.0.0.1:1056",\n}\n' \
    "$(cat ~/.config/kindle-tablet/token)" > ~/.config/kindle-tablet/config.lua)
```

`proxy` is the HTTP proxy of Tailscale on the Kindle itself. You need it when Tailscale runs in userspace mode. Replace `1056` with your port. If you use an address in your home network, remove the `proxy` line.

Quit KOReader and connect the Kindle with USB. Then copy the plugin and `config.lua`:

```sh
cp -r ~/Work/kindle-tablet/kindletablet.koplugin /run/media/$USER/Kindle/koreader/plugins/
cp ~/.config/kindle-tablet/config.lua /run/media/$USER/Kindle/koreader/plugins/kindletablet.koplugin/
```

Eject the Kindle, open KOReader again, open the "More tools" menu and select "Kindle Tablet".

### 3. Update over Wi-Fi (optional)

`deploy.sh` shares the SSH key `~/.ssh/kindle_deck_ed25519` and the address file `~/.config/kindle-deck/kindle-ip` with Kindle Deck. The [Kindle Deck README](https://github.com/tungnguyentu/kindle-deck/blob/main/README.md) tells you how to create them. The script needs `luajit`, and the SSH server of KOReader must be on:

```sh
~/Work/kindle-tablet/deploy.sh
```

The script runs the plugin tests, copies the new version, and keeps the previous one in `/mnt/us/kindletablet-previous` on the Kindle. Then open KOReader again.

## Security and data that leaves your devices

- The service listens only on a private or Tailscale address, and needs the token on every request.
- The connection is HTTP. Tailscale encrypts the traffic. A home network does not, so use only a network that you trust.
- Notes, tasks and the conversation are on the Kindle without encryption. A person who holds the Kindle can read them.
- Your question, the earlier messages of the conversation, and each post that you summarize go to Claude. Claude runs without tools, so it cannot read files on the PC.
- Ardia opens X only when you reload a list or open a long post for the first time. It reads and scrolls the page in its own tab and clicks nothing. Posts that were read are in `~/.cache/kindle-tablet/x`.

## Troubleshooting

- The Kindle reports no connection to the PC: look at Wi-Fi and Tailscale on the Kindle, then run `systemctl --user status kindle-tablet` on the PC.
- The Kindle asks you to open Ardia: Ardia is not running on the PC.
- The Kindle reports that it cannot read X: open X in Ardia and make sure that you are signed in.
- The old version still shows after an update: quit KOReader fully and open it again.

## Development

```sh
(cd host && python3 -m unittest)
(cd kindletablet.koplugin && for t in test_*.lua; do luajit "$t" || break; done)
```

`tools/sim.sh` runs the real KOReader at the screen size of the Kindle on a hidden display. `tools/fake_host.py` answers in place of X and Claude. [AGENTS.md](AGENTS.md) shows how to use them.

The icons come from [Tabler Icons](https://tabler.io/icons), MIT license (`kindletablet.koplugin/icons/LICENSE-tabler-icons`).
