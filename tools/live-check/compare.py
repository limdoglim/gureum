"""Read-only comparison of two complete Gureum TextEdit reports (Python 3.9+)."""
import json
import sys
from pathlib import Path


def require(condition):
    if not condition:
        raise ValueError("invalid or incomparable report")


def inspect(report):
    require(report["format"] == 1 and report["mode"] == "--live")
    require(report.get("edition", "standard") in ("standard", "preview"))
    require(report["status"] in ("passed", "completed_with_errors"))
    n = report["trials_per_gap_per_direction"]
    gaps = report["requested_gaps_ms"]
    require(type(n) is int and 1 <= n <= 1000)
    require(gaps and len(set(gaps)) == len(gaps) and set(gaps) <= {0, 5, 10, 20, 50})
    require(report["switch"] in ("shift-space", "f18"))
    wanted = {(gap, direction) for gap in gaps for direction in ("en_to_ko", "ko_to_en")}
    rows = {}
    for row in report["results"]:
        key = row["requested_gap_ms"], row["direction"]
        require(key in wanted and key not in rows)
        require(row["samples"] == n and row["wrong_final_mode"] == 0)
        counts = row["outcomes"]
        require(all(type(i) is int and i >= 0 for i in counts.values()))
        require(sum(counts.values()) == n and row["text_errors"] == n - counts.get("exact", 0))
        times = [row["actual_gap_us_" + q] for q in ("p50", "p95", "max")]
        require(all(type(t) is int and t >= 0 for t in times) and times == sorted(times))
        rows[key] = row
    require(rows.keys() == wanted)
    require((report["status"] == "passed") == all(not r["text_errors"] for r in rows.values()))
    return rows


def compare(before, after):
    left, right = inspect(before), inspect(after)
    for name in ("switch", "os", "trials_per_gap_per_direction", "requested_gaps_ms"):
        require(before[name] == after[name])
    output = []
    for gap, direction in sorted(left):
        a, b = left[gap, direction], right[gap, direction]
        n = a["samples"]
        delta = b["text_errors"] - a["text_errors"]
        output.append({
            "before_edition": before.get("edition", "standard"),
            "after_edition": after.get("edition", "standard"),
            "gap_ms": gap, "direction": direction, "samples_each": n,
            "before_errors": a["text_errors"], "after_errors": b["text_errors"],
            "error_rate_change_percentage_points": round(100 * delta / n, 4),
            "before_actual_gap_us_p50": a["actual_gap_us_p50"],
            "after_actual_gap_us_p50": b["actual_gap_us_p50"],
            "before_actual_gap_us_p95": a["actual_gap_us_p95"],
            "after_actual_gap_us_p95": b["actual_gap_us_p95"],
        })
    return output


def self_test():
    example = dict(format=1, mode="--live", status="passed", trials_per_gap_per_direction=10,
                   requested_gaps_ms=[5], switch="shift-space", os="fixture", results=[])
    for direction in ("en_to_ko", "ko_to_en"):
        example["results"].append(dict(
            direction=direction, requested_gap_ms=5, samples=10, wrong_final_mode=0,
            outcomes={"exact": 10}, text_errors=0, actual_gap_us_p50=5500,
            actual_gap_us_p95=5900, actual_gap_us_max=6100))
    error = dict(example["results"][0], outcomes={"exact": 9, "missing": 1}, text_errors=1)
    prior = dict(example, results=[error, example["results"][1]], status="completed_with_errors")
    require(compare(prior, example)[0]["error_rate_change_percentage_points"] == -10)
    comparison = compare(prior, dict(example, edition="preview"))[0]
    require(comparison["before_edition"] == "standard" and comparison["after_edition"] == "preview")
    for change in (dict(edition="unknown"), dict(status="aborted"), dict(os="other"), dict(switch="f18"),
                   dict(results=[error]), dict(trials_per_gap_per_direction=9),
                   dict(results=[error, error]), dict(mode="--dry-run")):
        try:
            compare(prior, dict(example, **change))
        except ValueError:
            continue
        raise AssertionError("invalid report was accepted")
    return {"status": "self_test_passed"}


if __name__ == "__main__":
    try:
        if sys.argv[1:] == ["--self-test"]:
            outcome = self_test()
        elif len(sys.argv) == 3:
            outcome = compare(*(json.loads(Path(f).read_text(encoding="utf-8")) for f in sys.argv[1:]))
        else:
            raise ValueError()
        print(json.dumps(outcome, indent=2))
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        sys.exit("Need two complete, comparable live reports. Usage: compare.py before.json after.json")
