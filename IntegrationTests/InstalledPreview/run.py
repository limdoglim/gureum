"""Drive only our two application bundles in the disposable test session."""
from pathlib import Path
import os
import subprocess
import sys
import time

from observations import Observation, phases, selected

if (os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted"
        or os.environ.get("GITHUB_ACTIONS") != "true"
        or os.environ.get("GITHUB_REPOSITORY") != "limdoglim/gureum"):
    raise SystemExit("hosted Mac required")
root = Path(sys.argv[1]).resolve()
version = sys.argv[2]
if (version not in ("1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16", "17", "18", "19", "20", "21") or version != os.environ.get("VERSION")
        or root.parent != Path("/tmp").resolve() or not root.name.startswith("gureum-installed.")):
    raise SystemExit("wrong preview or temporary test root")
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
if version in ("9", "10", "11", "12", "13", "14", "15", "16", "17", "18", "19", "20", "21"):
    # Move between a newKorean window and a manually switched one without
    # selecting a source. Skip the usual 250 ms focus wait for these visits.
    steps += [
        (editor, 1, "visit-fast", "en", "fast-return-editor"),
        (chat, 1, "visit-fast", "ko", "fast-return-chat-ko"),
        (chat, 0, "visit-fast", "en", "fast-return-chat-manual"),
        (chat, 1, "visit-fast", "ko", "fast-same-app-ko"),
    ]
if int(version) >= 20:
    # Keep the original no-shortcut first visit on editor 1 independent.
    # Editor 2 has never received a warm-up key, click or source selection.
    steps += [
        (editor, 0, "visit", "ko", "return-before-first-shortcut"),
        (editor, 2, "toggle", "ko", "first-editor-shift-space"),
        (editor, 2, "toggle", "en", "reverse-editor-shift-space"),
        (editor, 0, "visit", "ko", "return-after-first-shortcut"),
        (editor, 2, "visit", "en", "restore-after-first-shortcut"),
    ]
window_count = len(steps)
# The first two controls in each trial establish the actual source history.
# Never count a trial started from U.S. or from an unverified previous layout.
histories = ((editor, 1, "en"), (chat, 1, "ko"))
if version != "1":
    for name, index, prior in histories:
        steps += [
            (name, index, "select-" + prior, prior, "seed-" + prior),
            (name, index, "select-abc", "abc", "abc-after-" + prior),
            (name, index, "f19", "ko", "entry-after-" + prior),
        ]
        if version in ("3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16", "17", "18", "19", "20", "21") and prior == "en":
            steps += [
                (editor, 1, "f19", "en", "caps-to-en"),
                (editor, 1, "f19", "ko", "caps-to-ko"),
                (chat, 0, "visit", "en", "restore-other-en"),
                (editor, 1, "visit", "ko", "restore-caps-ko"),
            ]
    # A separate observation, not a performance gate. Actual gaps are measured
    # inside the keyboard driver because focus checks have variable overhead.
    steps += [
        (chat, 0, "select-en", "en", "seed-rapid"),
        (chat, 0, "select-abc", "abc", "abc-after-rapid"),
        (chat, 0, "f19-first", "ko", "rapid-after-en"),
    ]
if version in ("9", "10", "11", "12", "13", "14", "15", "16", "17", "18", "19", "20", "21"):
    # Measure both burst directions independently. A pair alone could pass
    # when neither switch was handled, so also run the single-switch control.
    for prior, opposite in (("en", "ko"), ("ko", "en")):
        for kind, target in (("switch", opposite), ("pair", prior)):
            steps += [
                (editor, 1, "select-" + prior, prior, f"seed-{kind}-{prior}"),
                (editor, 1, "f19-" + kind + "-first", target, f"burst-{kind}-{prior}"),
            ]
if version == "2":
    # Neither diagnostic contributes to the F19 comparison. Replay exactly the
    # source observed by the GUI before switching to ABC, then separately try
    # Ctrl+Space. The host need not have a working previous-source shortcut.
    for diagnostic in ("replay-history", "system-previous"):
        for name, index, prior in histories:
            case = diagnostic + "-" + prior
            steps += [
                (name, index, "select-" + prior, prior, "seed-" + case),
                (name, index, "select-abc", "abc", "abc-after-" + case),
                (name, index, diagnostic, prior, case),
            ]
ids = {}
pids = {}
results = []
abc = {}
replayed_korean = 0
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
    pending = phases(action)
    for _ in range(300):
        if keyfile.exists():
            request = keyfile.read_text()
            if request.startswith(f"{num} ") and (not ackfile.exists() or ackfile.read_text() != request):
                seq, target, command, pid, wid, phase = request.split()
                if f"{seq} {target} {command}" != f"{num} {window} {action}":
                    raise SystemExit("mismatched key request")
                if (not pending or phase != pending.pop(0)
                        or pids.setdefault(name, pid) != pid
                        or ids.setdefault((name, window), wid) != wid):
                    raise SystemExit("unexpected key phase, process or window")
                subprocess.run([str(root / "keys"), name, pid, wid, phase], check=True, timeout=15)
                tmp.write_text(request)
                tmp.replace(ackfile)
        if file.exists() and file.read_text().startswith(f"{num} "):
            break
        time.sleep(0.05)
    else:
        print("no reply", label, "pending phases", pending)
        raise SystemExit(3)
    seq, pid, wid, *fields = file.read_text().split()
    if pending or seq != str(num) or pids.get(name) != pid or ids.get((name, window)) != wid:
        raise SystemExit("unexpected process, window or sequence")
    sample = Observation(*fields)
    (initial, before, first, text, marked, leftover, final, live, ready, context, lead) = fields[:11]
    language = "en" if expected == "abc" else expected
    ok = (text == language and first == expected and final == expected
          and marked == ("true" if expected == "ko" else "false")
          and context == expected and leftover == "false" and live == ready == "true")
    if version in ("9", "10", "11", "12", "13", "14", "15", "16", "17", "18", "19", "20", "21"):
        ok = sample.agrees(expected, action)
        print("tis-trace", label, "focus/before/ingress/first/final (source,mode)",
              (initial, sample.focus_mode), (before, sample.before_mode),
              (sample.ingress, sample.ingress_mode), (first, sample.first_mode),
              (final, sample.final_mode), "contexts", sample.first_context, context,
              "lead/text", lead, text, "focus-to-key-us", sample.focus_to_key_us)
        initial = selected(initial, sample.focus_mode)
        before = selected(before, sample.before_mode)
        if label.startswith("burst-"):
            if initial != label.split("-")[-1]:
                raise SystemExit("invalid burst starting source")
            print("f19-observation", label, "MATCH" if ok else "MISS", "expected", expected)
            continue
    if num >= window_count:
        if label.startswith("abc-after-"):
            prior = "ko" if label.endswith("-ko") else "en"
            ok = ok and initial == prior and before == "abc"
        if label.startswith(("entry-", "rapid-", "replay-history-", "system-previous-")) and initial != "abc":
            raise SystemExit("invalid ABC trial start " + initial)
        if action in ("f19", "system-previous", "replay-history"):
            ok = ok and before == expected
        ok = ok and lead == language
        if action in ("replay-history", "system-previous"):
            state = "RESTORED" if ok else "MISMATCH"
            if before == first == final == context == "abc":
                state = "UNCHANGED"
            print(action, version, "prior", expected, state, "initial/before/first/lead/text/final/context",
                  initial, before, first, lead, text, final, context, "marked/leftover/live/focused",
                  marked, leftover, live, ready)
            if action == "replay-history":
                if not ok:
                    raise SystemExit("TIS replay of the verified prior layout failed")
                replayed_korean += int(text == "ko")
            continue
        abc[label] = ok
        print("abc-case", version, label, "PASS" if ok else "MISS", "action", action,
              "expected", expected, "initial/before/first/lead/text/final/context",
              initial, before, first, lead, text, final, context, "marked/leftover/live/focused",
              marked, leftover, live, ready)
        if label.startswith(("seed-", "abc-after-")) and not ok:
            raise SystemExit("invalid source history " + label)
        continue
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
expected_windows = 5 if int(version) >= 20 else 4
if len(set(pids.values())) != 2 or len(set(ids.values())) != expected_windows:
    raise SystemExit(f"expected two distinct processes and {expected_windows} windows")
if not control:
    raise SystemExit("IMK positive controls did not pass")
if not results[1]:
    raise SystemExit("Shift + Space control failed")
if version in ("2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16", "17", "18", "19", "20", "21") and not all(results):
    raise SystemExit("candidate missed a window scenario")
if abc:
    entries = [abc["entry-after-" + prior] for prior in ("en", "ko")]
    print("abc-total", version, sum(entries), len(entries), "shortcut", "f19",
          "rapid (separate)", abc["rapid-after-en"])
    if version == "2":
        print("replay-history-simulated", version, "Korean entries", replayed_korean, len(histories))
    if version in ("3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16", "17", "18", "19", "20", "21"):
        extra = [abc[k] for k in ("caps-to-en", "caps-to-ko", "restore-other-en", "restore-caps-ko")]
        print("abc-followup", version, sum(extra), len(extra))
        if not all(entries + extra):
            raise SystemExit("candidate missed an ABC or follow-up scenario")
