#!/usr/bin/env python3
"""Drives the standalone app without a Kindle: sim.py OUT_FOLDER COMMAND...
Commands: tap:X,Y  hold:X,Y  swipe:X1,Y1,X2,Y2  shot:NAME  wait:SECONDS  type:TEXT (letters and spaces)  line:TEXT"""
import os, pathlib, subprocess, sys, time

ROOT = pathlib.Path(__file__).resolve().parent
ROWS = ["qwertyuiop", "asdfghjkl", "^zxcvbnm<"]


def key_position(ch):
    if ch == " ":
        return 270, 763
    for r, row in enumerate(ROWS):
        if ch in row:
            wide = {"^": 1.5, "<": 1.5}
            total = sum(wide.get(c, 1) for c in row)
            left = (600 - 60 * total) / 2 + 60 * sum(wide.get(c, 1) for c in row[: row.index(ch)])
            return int(left + 30), 528 + r * 66 + 33
    raise SystemExit(f"no key {ch}")


def main():
    out = pathlib.Path(sys.argv[1]).resolve()
    out.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, KT_SIM="1")
    env.setdefault("KT_SCREENS", str(ROOT.parent / "kindletablet.koplugin"))
    env.setdefault("KT_DATA", str(out / "data"))
    env.setdefault("KT_BOOKS", str(out / "books"))
    os.makedirs(env["KT_BOOKS"], exist_ok=True)
    log = open(out / "log.txt", "w")
    p = subprocess.Popen([ROOT / "build/kt-sim", "lua/main.lua"], cwd=ROOT, env=env, stdin=subprocess.PIPE, stdout=log, stderr=log, text=True)

    def send(line):
        p.stdin.write(line + "\n")
        p.stdin.flush()

    time.sleep(0.3)
    for arg in sys.argv[2:]:
        name, _, value = arg.partition(":")
        if name == "wait":
            time.sleep(float(value))
        elif name == "type":
            for ch in value:
                send("tap %d %d" % key_position(ch))
        elif name == "shot":
            send(f"shot {out}/{value}.pgm")
        elif name == "line":
            send(value)
        else:
            send(name + " " + value.replace(",", " "))
        time.sleep(0.12)
    send("quit")
    try:
        code = p.wait(5)
    except subprocess.TimeoutExpired:
        p.kill()
        code = "killed"
    log.close()
    text = (out / "log.txt").read_text()
    for line in text.splitlines():
        if not line.startswith(("refresh", "shot", "sh ")):
            print(line)
    print("exit", code)


main()
