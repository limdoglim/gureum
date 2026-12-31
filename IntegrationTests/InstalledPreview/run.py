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
# Selection controls are independent from the shortcut. No visit selects a source.
steps = [
    (editor, 0, "start", "en", "control-en"),
    (editor, 0, "toggle", "ko", "control-shift-space"),
    (editor, 0, "select-ko", "ko", "direct-ko"),
    (editor, 1, "visit", "en", "new-editor"),
    (editor, 0, "visit", "ko", "restore-editor-ko"),
    (editor, 1, "visit", "en", "restore-editor-en"),
    (chat, 0, "visit", "ko", "chat-new-ko"),
    (chat, 0, "select-en", "en", "manual-chat"),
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
    keyfile = root / (name + ".keys")
    ackfile = root / (name + ".ack")
    for _ in range(300):
        if keyfile.exists():
            request = keyfile.read_text()
            if request.startswith(f"{num} ") and (not ackfile.exists() or ackfile.read_text() != request):
                seq, target, command, pid, wid, phase = request.split()
                assert f"{seq} {target} {command}" == f"{num} {window} {action}"
                subprocess.run([str(root / "keys"), name, pid, wid, phase], check=True, timeout=8)
                tmp.write_text(request)
                tmp.replace(ackfile)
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
    seq, pid, wid, initial, before, first, text, marked, leftover, final, live, ready, context = file.read_text().split()
    assert pids.setdefault(name, pid) == pid and ids.setdefault((name, window), wid) == wid
    ok = (text == expected and first == expected and final == expected
          and marked == ("true" if expected == "ko" else "false")
          and context == expected and leftover == "false" and live == ready == "true")
    results.append(ok)
    print("installed", version, label, "PASS" if ok else "MISS", "expect", expected,
          "initial/before/first/text/final", initial, before, first, text, final,
          "marked/leftover/live/focused", marked, leftover, live, ready, "context", context)
for name in (editor, chat):
    file = root / (name + ".out")
    if file.is_file():
        for line in file.read_text(errors="replace").splitlines():
            if line.startswith(("TIS selection", "toggle document delta")):
                print(name, line)
control = results[0] and results[2]
print("installed-total", version, sum(results), len(results), "direct control", control, "shortcut", results[1])
if len(set(pids.values())) != 2 or len(set(ids.values())) != 4:
    raise SystemExit("expected two distinct processes and four windows")
if not control:
    raise SystemExit("IMK positive controls did not pass")
if not results[1]:
    raise SystemExit("Shift + Space control failed")
if version == "2" and not all(results):
    raise SystemExit("candidate missed a window scenario")
