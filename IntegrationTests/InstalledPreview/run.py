"""Drive only our two application bundles in the disposable test session."""
from pathlib import Path
import os
import subprocess
import sys
import time

if os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
    raise SystemExit("hosted Mac required")
root = Path(sys.argv[1])
version = sys.argv[2]
editor, chat = "SessionEditor", "SessionChat"
# Only the first step selects a TIS input source. All visits use the actual OS state.
steps = [
    (editor, 0, "start", "en", "control-en"),
    (editor, 0, "toggle", "ko", "control-shift-space"),
    (editor, 1, "visit", "en", "new-editor"),
    (editor, 0, "visit", "ko", "restore-editor-ko"),
    (editor, 1, "visit", "en", "restore-editor-en"),
    (chat, 0, "visit", "ko", "chat-new-ko"),
    (chat, 0, "toggle", "en", "manual-chat"),
    (editor, 0, "visit", "ko", "return-editor"),
    (chat, 0, "visit", "en", "return-chat"),
    (chat, 1, "visit", "ko", "chat-second-window"),
]
ids = {}
pids = {}
results = []
visited = set()
last = None
for num, (name, window, action, expected, label) in enumerate(steps):
    tmp = root / "next"
    tmp.write_text(f"{num} {window} {action}")
    tmp.replace(root / (name + ".request"))
    if name != last:
        args = ["open"]
        if name not in visited:
            args += ["-n", "--stdout", str(root / (name + ".out")), "--stderr", str(root / (name + ".err"))]
        subprocess.run(args + [str(root / (name + ".app"))], check=True)
        visited.add(name)
        last = name
    file = root / (name + ".reply")
    for _ in range(300):
        if file.exists() and file.read_text().startswith(f"{num} "):
            break
        time.sleep(0.05)
    else:
        print("no reply", label)
        for ext in (".out", ".err"):
            log = root / (name + ext)
            if log.exists():
                print(log.read_text(errors="replace")[-1200:])
        raise SystemExit(3)
    seq, pid, wid, initial, before, first, text, marked, leftover, final, live, ready = file.read_text().split()
    assert pids.setdefault(name, pid) == pid and ids.setdefault((name, window), wid) == wid
    ok = (text == expected and first == expected and final == expected
          and marked == ("true" if expected == "ko" else "false")
          and leftover == "false" and live == ready == "true")
    results.append(ok)
    print("installed", version, label, "PASS" if ok else "MISS", "expect", expected,
          "initial/before/first/text/final", initial, before, first, text, final,
          "marked/leftover/live/focused", marked, leftover, live, ready)
print("installed-total", version, sum(results), len(results), "control", all(results[:2]))
if len(set(pids.values())) != 2 or len(set(ids.values())) != 4:
    raise SystemExit("expected two distinct processes and four windows")
if not all(results[:2]):
    raise SystemExit("IMK positive controls did not pass")
if version == "2" and not all(results):
    raise SystemExit("candidate missed a window scenario")
