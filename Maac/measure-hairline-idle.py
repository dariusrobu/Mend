#!/usr/bin/env python3
"""Read-only macOS CPU/RAM sampler. Does not launch, quit, or alter any app."""
import argparse
import re
import statistics
import subprocess
import sys
import math

ROW = re.compile(r"^\s*(\d+)\s+([0-9.]+)%?\s+(\S+)\s+(\S+)\s*$")

def parse(output, pids):
    results = {pid: [] for pid in pids}
    for line in output.splitlines():
        match = ROW.match(line)
        if not match:
            continue
        pid, cpu, memory, rss = match.groups()
        pid = int(pid)
        if pid in results:
            results[pid].append((float(cpu), memory, rss))
    # macOS top's first interval has no valid CPU delta.
    return {pid: rows[1:] for pid, rows in results.items()}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mend_pid", type=int, nargs="?", help="Exact running test Mend PID; omit with --baseline")
    parser.add_argument("--baseline", action="store_true", help="WindowServer-only baseline, user closes Mend independently")
    parser.add_argument("--samples", type=int, default=13, help="Includes invalid first sample")
    parser.add_argument("--interval", type=int, default=5, help="Seconds per interval")
    parser.add_argument("--self-test", action="store_true", help="Validate parser against synthetic rows only")
    args = parser.parse_args()
    if args.self_test:
        data = "PID CPU MEM RSIZE\n12 99.0 12M 15M\n34 80.0 80M 120M\n12 0.3 13M 16M\n34 1.2 80M 120M\n12 0.2 13M 16M\n34 1.4 80M 120M"
        assert parse(data, [12, 34]) == {12: [(0.3,"13M","16M"),(0.2,"13M","16M")],34: [(1.2,"80M","120M"),(1.4,"80M","120M")]}
        print("Synthetic CPU/RAM parser test passed; no processes sampled.")
        return
    if args.samples < 3 or args.interval < 2:
        parser.error("Use at least three samples and intervals of at least two seconds.")
    if not args.baseline and not args.mend_pid:
        parser.error("Pass Mend PID or --baseline.")
    ws = subprocess.run(["/usr/bin/pgrep", "-x", "WindowServer"], text=True, capture_output=True)
    windows = [int(x) for x in ws.stdout.split() if x.isdigit()]
    if not windows:
        sys.exit("WindowServer PID unavailable; no sample collected.")
    labels = {windows[0]: "WindowServer"}
    if not args.baseline:
        command = subprocess.run(["/bin/ps", "-p", str(args.mend_pid), "-o", "comm="], text=True, capture_output=True)
        if not command.stdout.strip().endswith("/Mend") and command.stdout.strip() != "Mend":
            sys.exit("PID does not identify a running Mend executable; no sample collected.")
        labels[args.mend_pid] = "Mend"
    command = ["/usr/bin/top", "-l", str(args.samples), "-s", str(args.interval), "-F", "-stats", "pid,cpu,mem,rsize"]
    for pid in labels:
        command += ["-pid", str(pid)]
    print(f"Sampling {', '.join(labels.values())} for approximately {(args.samples-1)*args.interval} seconds.", flush=True)
    result = subprocess.run(command, text=True, capture_output=True)
    if result.returncode:
        sys.exit("top could not sample these processes; check macOS permissions.")
    rows = parse(result.stdout, labels)
    for pid, label in labels.items():
        values = rows[pid]
        if not values:
            print(f"{label}: no usable samples")
            continue
        cpus = [x[0] for x in values]
        p95 = sorted(cpus)[max(0, math.ceil(len(cpus)*0.95)-1)]
        print(f"{label} PID {pid}: {len(cpus)} valid samples; mean CPU {statistics.mean(cpus):.2f}%, median {statistics.median(cpus):.2f}%, p95 {p95:.2f}%, max {max(cpus):.2f}%; last reported memory {values[-1][1]}, resident {values[-1][2]}.")
        if label == "Mend":
            print("Target: " + ("mean below 0.5% in this run" if statistics.mean(cpus) < 0.5 else "mean not below 0.5% in this run"))
    print("WindowServer is shared by all windows. Compare with a baseline on the same display setup, no rendering/video, same app states, and no active interaction. This is not a Hairline-only attribution.")

if __name__ == "__main__":
    main()
