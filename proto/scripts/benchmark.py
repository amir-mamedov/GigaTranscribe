"""Measure a foreground transcription command and its descendants. Emit JSON only."""
import argparse
import json
import math
import platform
import re
import subprocess
import sys
import tempfile
import time

import psutil

INTERVAL = 0.05


def host():
    chip = platform.processor() or platform.machine()
    if sys.platform == "darwin":
        chip = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    return dict(chip=chip, ram_bytes=psutil.virtual_memory().total, os=platform.platform())


def stages(log):
    match = re.search(r"(?:Speakers|Спикеры) (\d+) (?:s|с), (?:transcribing|распознавание) (\d+) (?:s|с)", log)
    if match:
        # The CLI starts its first timer before decoding audio.
        return dict(decode_and_diarization_s=int(match[1]), recognition_s=int(match[2]))
    return None


def measure(command):
    peak, samples, max_processes = 0, 0, 0
    with tempfile.TemporaryFile() as log:
        start = time.perf_counter()
        with subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT) as child:
            root = psutil.Process(child.pid)
            while child.poll() is None:
                try:
                    tree = [root, *root.children(recursive=True)]
                except psutil.NoSuchProcess:
                    break
                rss = 0
                for process in tree:
                    try:
                        rss += process.memory_info().rss
                    except psutil.NoSuchProcess:
                        pass
                peak = max(peak, rss)
                samples += 1
                max_processes = max(max_processes, len(tree))
                try:
                    child.wait(timeout=INTERVAL)
                except subprocess.TimeoutExpired:
                    pass
        elapsed = time.perf_counter() - start
        if child.returncode:
            raise SystemExit(f"Command exited with status {child.returncode}")
        if not peak:
            raise SystemExit("Command too short to sample")
        log.seek(0)
        times = stages(log.read().decode("utf-8", "replace"))
    return dict(elapsed_s=elapsed, peak_tree_rss_bytes=peak, samples=samples,
                max_processes=max_processes, stages=times)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--duration", required=True, type=float, help="Audio duration in seconds")
    parser.add_argument("--speakers", required=True, type=int, help="Known speaker count")
    parser.add_argument("--label", choices=["short", "long"], required=True)
    parser.add_argument("--runs", type=int, default=2)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command or min(args.duration, args.speakers, args.runs) <= 0 or not math.isfinite(args.duration):
        parser.error("Provide a command, positive duration, speakers and run count")
    info = host()
    for i in range(args.runs):
        result = measure(command)
        print(json.dumps(dict(**info, **result, label=args.label, duration_s=args.duration,
                              speakers=args.speakers, run=i + 1, cache="warm" if i else "first",
                              sample_interval_s=INTERVAL, rtf=result["elapsed_s"] / args.duration)), flush=True)


if __name__ == "__main__":
    main()
