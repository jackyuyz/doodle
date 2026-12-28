"""Validate raw M5 numeric traces, then summarize paired observations in milliseconds."""
import argparse
import math
from pathlib import Path
from statistics import median


def distribution(values):
    ordered = sorted(values)
    return f"{median(ordered):.2f}/{ordered[math.ceil(.95 * len(ordered)) - 1]:.2f}"


def parse(path, count, dense):
    rows = [line.split() for line in path.read_text().splitlines() if line.strip()]
    if not rows or rows[0][0] != "start" or rows[-1][0] != "done":
        raise ValueError(f"{path}: incomplete run")
    selection = any(row[0] == "selection" for row in rows)
    records = iter(rows[1:-1])

    def take(prefix, width):
        row = next(records, [])
        if row[:len(prefix)] != prefix or len(row) != len(prefix) + width:
            raise ValueError(f"{path}: missing or unexpected sample at {prefix}")
        values = [float(x) for x in row[len(prefix):]]
        if not all(math.isfinite(x) and x >= 0 for x in values):
            raise ValueError(f"{path}: invalid value at {prefix}")
        return values

    result = []
    if rows[1][0] == "recovery":
        for size in ["1000", "10000", "50000"]:
            before, after, write, preview, raw, packed, cache, peak = take(["recovery", size], 8)
            if min(before, after, write, preview, raw, packed, cache, peak) <= 0 or packed > raw:
                raise ValueError(f"{path}: invalid recovery observation for {size}")
            result.append(f"{size} replay {before:.1f} ms, restore {after:.1f} ms "
                          f"({100 * (1-after/before):.1f}% less time), "
                          f"checkpoint {write:.1f} ms, preview decode {preview:.1f} ms, "
                          f"history {raw/(1<<20):.2f} → {packed/(1<<20):.2f} MiB "
                          f"({100 * (1-packed/raw):.1f}% saved), "
                          f"cache {cache/(1<<20):.2f} MiB, peak {peak/(1<<20):.0f} MiB")
        if next(records, None) is not None:
            raise ValueError(f"{path}: unexpected trailing data")
        return result

    for n, samples in [(1000, count), (10000, count), (50000, dense)]:
        size = str(n)
        opened, rss = take(["reopen", size], 2)
        edits = {"ink": [], "text": []}
        for i in range(samples):
            for kind in edits:
                sample = take(["edit", size, kind, str(i)], 5)
                rss = max(rss, sample[4])
                edits[kind].append(sample)
        frames = []
        for i in range(min(12, samples) + 1):
            duration, peak = take(["render", size, str(i)], 2)
            rss = max(rss, peak)
            if i:
                frames.append(duration)
        result.append(f"{size} open {opened:.0f} ms, peak {rss/(1<<20):.0f} MiB, "
                      f"render (n={len(frames)}) {distribution(frames)}")
        for kind, changes in edits.items():
            draft, commit, receive, payload, _ = zip(*changes)
            total = [a+b for a, b in zip(draft, commit)]
            result.append(f"  {kind} (n={samples}) draft {distribution(draft)}, "
                          f"commit {distribution(commit)}, combined {distribution(total)}, "
                          f"receive {distribution(receive)}, payload bytes {distribution(payload)}")
        if selection:
            build, *durations = take(["selection", size], 25)
            result.append(f"  grid build {build:.2f}, scan {distribution(durations[:12])}, "
                          f"indexed {distribution(durations[12:])}")
    if next(records, None) is not None:
        raise ValueError(f"{path}: unexpected trailing data")
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", nargs="+", type=Path)
    parser.add_argument("--count", type=int, default=100)
    parser.add_argument("--dense", type=int, default=100)
    args = parser.parse_args()
    if not 1 <= args.count <= 1000 or not 1 <= args.dense <= 1000:
        parser.error("Each sample count must be between 1 and 1000")
    for path in args.trace:
        summary = parse(path, args.count, args.dense)
        print(path, "paired recovery trial" if " replay " in summary[0] else "median/P95 in ms unless specified")
        print(*summary, sep="\n")
