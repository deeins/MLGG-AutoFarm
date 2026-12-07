"""把 bot/dist/maze.log 的结算行整理成 runs.jsonl（实验流水线用）。

用法:
    python research/train/collect.py [--log bot/dist/maze.log] [--out research/train/runs.jsonl]

maze.log 只有 HH:mm:ss，没有日期；跨日时若时间倒退，按 +1 天处理。
"""
import argparse
import json
import re
import statistics
from datetime import datetime, timedelta
from pathlib import Path

SETTLE = re.compile(
    r"结算：区域=(?P<area>\d+)\s+深度=(?P<depth>\d+)/(?P<max>\d+)\s+"
    r"击杀=(?P<kills>\d+)\s+最终矿=(?P<ore>\d+)\s+商店花费=(?P<spent>\d+)"
    r"(?:\s+末血=(?P<hp>-?\d+)%)?(?:\s+failed=(?P<failed>\w+))?(?:\s+buys=(?P<buys>\d+))?"
)
TIME = re.compile(r"\[(\d{2}):(\d{2}):(\d{2})\.(\d{3})\]")


def parse_log(path: Path):
    base = datetime.now().replace(hour=0, minute=0, second=0, microsecond=0)
    day = 0
    last = None
    rows = []
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        m = TIME.search(line)
        if not m:
            continue
        h, mi, s, ms = map(int, m.groups())
        t = base.replace(hour=h, minute=mi, second=s, microsecond=ms * 1000) + timedelta(days=day)
        if last and t < last - timedelta(hours=12):
            day += 1
            t += timedelta(days=1)
        last = t
        sm = SETTLE.search(line)
        if not sm:
            continue
        d = sm.groupdict()
        depth, maxd = int(d["depth"]), int(d["max"])
        rows.append({
            "end": t.isoformat(timespec="seconds"),
            "area": int(d["area"]),
            "depth": depth,
            "max": maxd,
            "clear": depth == maxd,
            "kills": int(d["kills"]),
            "ore_end": int(d["ore"]),
            "spent_maze": int(d["spent"]),
            "buys": int(d["buys"] or 0),
            "failed": (d["failed"] or "").lower() == "true" or depth < maxd,
            "first_battle_fail": depth <= 1,
            "hp": int(d["hp"]) if d["hp"] is not None else None,
            "earned": int(d["ore"]) + int(d["spent"]),
        })
    # duration = 相邻结算间隔；首局没有 start，用第一条有效间隔
    for i, r in enumerate(rows):
        if i == 0:
            r["duration_s"] = None
        else:
            dt = datetime.fromisoformat(r["end"]) - datetime.fromisoformat(rows[i - 1]["end"])
            r["duration_s"] = dt.total_seconds() if 0 < dt.total_seconds() < 1200 else None
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--log", default="bot/dist/maze.log")
    ap.add_argument("--out", default="research/train/runs.jsonl")
    args = ap.parse_args()
    rows = parse_log(Path(args.log))
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    with out.open("w", encoding="utf-8") as f:
        for r in rows:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")

    valid = [r for r in rows if r["duration_s"]]
    total_s = sum(r["duration_s"] for r in valid)
    total_earned = sum(r["earned"] for r in valid)
    print(f"runs={len(rows)} valid_duration={len(valid)}")
    if total_s:
        print(f"ore_per_hour={total_earned / (total_s / 3600):.0f} earned={total_earned} hours={total_s/3600:.2f}")
    if rows:
        print(f"clear_rate={sum(r['clear'] for r in rows)/len(rows):.1%} median_ore={statistics.median(r['ore_end'] for r in rows):.0f}")
        print(f"first_battle_fail={sum(r['first_battle_fail'] for r in rows)}/{len(rows)}")
    print(f"wrote {out}")


if __name__ == "__main__":
    main()
