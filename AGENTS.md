# Kindle Tablet

A KOReader plugin gives a jailbroken Kindle a home screen with small apps. A Python service on the PC reads posts from X and asks Claude for it. `README.md` has the setup and the user guide.

## Map

| Path | Content |
|---|---|
| `kindletablet.koplugin/main.lua` | Plugin: opens and closes screens, home icon in books, suspend and resume |
| `kindletablet.koplugin/kit.lua` | `Page`, the base of every screen: text, icons, boxes, tap areas, top bar |
| `kindletablet.koplugin/home.lua`, `books.lua`, `news.lua`, `post.lua`, `notes.lua`, `editor.lua`, `tasks.lua`, `chat.lua` | One screen each |
| `kindletablet.koplugin/store.lua` | Notes, tasks, dates and book order as plain logic, and the data file |
| `kindletablet.koplugin/library.lua` | Book folder, reading history and the last book |
| `kindletablet.koplugin/lunar.lua` | Vietnamese lunar calendar as plain logic |
| `kindletablet.koplugin/fonts/` | Phudu, for numbers and short titles only, because it has capitals only |
| `kindletablet.koplugin/feed.lua` | Posts, text layout and chat payload as plain logic |
| `kindletablet.koplugin/offline.lua` | Saved posts with their pictures, and the saved conversation, on the Kindle |
| `kindletablet.koplugin/powerkey.lua` | Ignores the power button while KOReader is open |
| `kindletablet.koplugin/client.lua` | HTTP requests, the Tailscale proxy, and polling |
| `host/server.py` | Service with a token: `/feed`, `/refresh`, `/post`, `/image`, `/chat` |
| `host/x_posts.py`, `host/x_page.js` | Reads X in the Ardia browser of the user, and the cache |
| `host/chat.py` | Asks Claude through the Claude CLI |
| `tools/sim.sh`, `tools/fake_host.py` | Simulator, and a host with invented posts and answers |
| `deploy.sh` | Tests the plugin, then copies it to the Kindle over SSH |

## Checks

Run both suites after every change:

```sh
(cd host && python3 -m unittest)
(cd kindletablet.koplugin && for t in test_*.lua; do luajit "$t" || break; done)
```

After a change to a screen, also look at it in the simulator:

1. If `~/.cache/kindle-tablet-sim/lib/koreader` is missing, unpack the KOReader Linux x86_64 release into `~/.cache/kindle-tablet-sim`. The script needs `Xvfb`, `xdotool` and ImageMagick.
2. Make sure that `kindletablet.koplugin/config.lua` has `url = "http://127.0.0.1:8779"` and a token of 32 letters `t`. Git ignores this file.
3. Run `python3 tools/fake_host.py` in the background.
4. Run `KINDLETABLET_AUTOSTART=1 tools/sim.sh start`. Then use `tap X Y`, `hold X Y`, `type TEXT` and `shot OUT.png`, and look at the picture.
5. Read `tools/sim.sh log` for Lua errors, then run `tools/sim.sh stop` and stop the fake host.

If a screen looks different, update its picture in `docs/images/`. Use only invented data. Set `KINDLE_SIM` to a new folder with links to `bin`, `lib` and `share` to start with empty data.

## Rules

- Never use the X API. Posts come only from Ardia, and only when the user asks. `x_page.js` reads and scrolls its own tab and never clicks.
- Every screen needs a visible way back to the home screen. This includes books and Kindle Deck (`showDeck{ on_home = ... }`).
- The PC downloads pictures only from the public picture server of X (`https://pbs.twimg.com`), with no login data. The Kindle asks for a picture by post id and number, never by address.
- A post id only selects from the lists that the service read before. Keep it that way.
- Claude runs without tools, MCP servers and settings, because posts are untrusted text.
- `client.lua` accepts only a proxy on `127.0.0.1`. A remote proxy can see the token.
- The service binds only to a loopback, private or Tailscale address.
- Slow work runs in a thread on the PC. The Kindle gets `busy` and asks again, so one request never blocks the screen for long.
- Books, notes, tasks and saved posts must work without the PC.
- `store.lua`, `lunar.lua` and `feed.lua` load no KOReader modules, so the tests run with plain `luajit`.
- Never overwrite a data file that did not load. `Store.load` keeps a copy with the ending `.bad`.
- Every full repaint flashes the e-ink screen. Repaint only what changed.
- Coordinates are for 600x800, and `kit.lua` scales them. Keep the screen clean, with no hint texts for gestures. Those go in the README.
- The user interface is in Vietnamese. Update `README.md` (English) and `README.vi.md` (Vietnamese) together.
- Never commit `config.lua`, the token, real addresses, home paths, or real posts and notes. Docs use `100.64.0.10`.

## Deploy

- `./deploy.sh` needs the Kindle awake with KOReader and its SSH server open. KOReader loads the plugin at startup, so the user must restart KOReader after a deploy.
- `deploy.sh` installs `~/.config/kindle-tablet/config.lua`, not the `config.lua` of the simulator.
- After a change in `host/`, run `systemctl --user restart kindle-tablet.service`.
- The live service file is `~/.config/systemd/user/kindle-tablet.service`. `systemd/kindle-tablet.service` is only a sample.
