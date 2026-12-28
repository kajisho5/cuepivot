"""Offline check of a single complete CuePivot observation against a cue sheet."""
import argparse
import csv
import json
import sys
from collections import Counter

FIELDS = ["state", "index", "number", "loop", "recording"]
HEADER = ["source", "capacity", "sequence", "last_notify_us", "signals", "read_us",
          *FIELDS, *("check_" + name for name in FIELDS), "verdict"]
VERDICTS = {"ready", "tracking", "detected", "duplicate", "needsIdle",
            "mismatch", "unsupported", "unstable"}


def require(condition, detail):
    if not condition:
        raise ValueError(detail)


def uint(value):
    require(value.isascii() and value.isdecimal(), "expected unsigned integer")
    return int(value)


def reading(fields):
    state, index, number, loop, recording = fields
    require(state in {"idle", "running", "waiting"}, "invalid playback state")
    require({loop, recording} <= {"true", "false"}, "invalid flag")
    if state == "idle":
        require(index == number == "", "idle with index")
    else:
        require(uint(index) + 1 == uint(number), "number/index mismatch")
    return state, number, loop == "true" or recording == "true"


def audit(stream, source, expected):
    reader = csv.reader(stream, strict=True)
    require(next(reader, None) == HEADER, "unexpected CSV header")
    detections = []
    counts = Counter()
    capacity = None
    previous = 0
    signals = 0
    lags = []
    ready = False
    running = None
    for seq, row in enumerate(reader, 1):
        try:
            require(len(row) == len(HEADER), "wrong field count")
            require(row[0] == source, "wrong source (demo/device/udp/virtual)")
            require(uint(row[2]) == seq, "incomplete trace or sequence gap")
            if capacity is None:
                capacity = uint(row[1])
            require(0 < capacity == uint(row[1]), "capacity changed")
            now, batch = uint(row[5]), uint(row[4])
            require(now >= previous, "time moved backwards")
            if batch:
                notified = uint(row[3])
                require(previous <= notified <= now, "invalid notification time")
                lags.append(now - notified)
            else:
                require(row[3] == "", "unexpected notification time")
            previous = now
            signals += batch
            first, second = row[6:11], row[11:16]
            if source == "udp":
                require(batch == 1 and row[3] == row[5] and first == second, "invalid UDP snapshot")
            state, number, blocked = reading(first)
            reading(second)
            verdict = row[16]
            require(verdict in VERDICTS, "invalid verdict")
            counts[verdict] += 1
            if first != second or blocked:
                ready = False
            elif state == "idle":
                ready, running = True, None
            elif uint(number) > capacity or uint(number) not in (1, 2):
                ready = False
            elif running and running != number:
                ready = False
            elif state == "running":
                running = number
            should_detect = ready and state == "waiting"
            require((verdict == "detected") == should_detect, "inconsistent detection")
            if should_detect:
                detections.append(uint(number))
                ready = False
        except ValueError as exc:
            raise ValueError(f"row {seq + 1}: {exc}") from exc
    require(capacity is not None, "empty trace")
    return {"source": source, "rows": sum(counts.values()), "verdicts": dict(counts),
            "notifications": signals, "max_last_notify_to_read_us": max(lags, default=None),
            "expected": expected, "detected": detections, "match": detections == expected}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("file")
    parser.add_argument("--source", choices=("device", "demo", "udp", "virtual"), default="device")
    parser.add_argument("--expect", required=True, help="comma-separated macro numbers, or none")
    args = parser.parse_args()
    try:
        expected = [] if args.expect == "none" else [uint(x.strip()) for x in args.expect.split(",")]
        require(set(expected) <= {1, 2}, "observation supports only 01 and 02")
        with open(args.file, encoding="utf-8-sig", newline="") as stream:
            result = audit(stream, args.source, expected)
    except (ValueError, OSError, csv.Error) as exc:
        print(f"Trace rejected: {exc}", file=sys.stderr)
        return 2
    print(json.dumps(result, indent=2))
    return 0 if result["match"] else 1


if __name__ == "__main__":
    sys.exit(main())
