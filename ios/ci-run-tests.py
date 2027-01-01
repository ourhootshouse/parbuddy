#!/usr/bin/env python3
"""Run simulator tests; reboot the simulator and retry once after a hang or launch timeout."""
import os
import re
import signal
import subprocess
import sys
import threading
import time

CASE = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' (started|passed|failed|skipped)")
FAIL = re.compile(r"error: -\[(\w+)\.(\w+) (\w+)\] : (.*)")


def key(m):
    return "/".join(m.group(i) for i in (1, 2, 3))


def reset_simulator(dest):
    udid = dest.split("id=", 1)[1]
    for cmd, timeout in [
        (["xcrun", "simctl", "shutdown", udid], 30),
        (["xcrun", "simctl", "boot", udid], 60),
        (["xcrun", "simctl", "bootstatus", udid, "-b"], 120),
    ]:
        try:
            subprocess.run(cmd, timeout=timeout, check=False)
        except subprocess.TimeoutExpired:
            print("Simulator command timed out:", " ".join(cmd), flush=True)


def stop(proc):
    if proc.poll() is not None:
        return
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    try:
        proc.wait(timeout=10)
    except subprocess.TimeoutExpired:
        pass
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    proc.wait()


def run(cmd, limit):
    state = {
        "last": time.monotonic(),
        "testing": False,
        "launch": False,
        "stalled": False,
        "passed": set(),
        "failed": set(),
        "launch_failed": set(),
        "real_failed": set(),
        "active": None,
    }
    proc = subprocess.Popen(
        cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, errors="replace", bufsize=1, start_new_session=True,
    )

    def read():
        for line in proc.stdout:
            sys.stdout.write(line)
            sys.stdout.flush()
            m = CASE.search(line)
            if m:
                state["testing"] = True
                state["last"] = time.monotonic()
                name = key(m)
                action = m.group(4)
                if action == "started":
                    state["active"] = name
                elif action in ("passed", "skipped"):
                    state["passed"].add(name)
                    state["active"] = None
                elif action == "failed":
                    state["failed"].add(name)
                    state["active"] = None
            f = FAIL.search(line)
            if f:
                name = key(f)
                if "Failed to launch" in f.group(4) and "Timed out" in f.group(4):
                    state["launch_failed"].add(name)
                    state["launch"] = True
                else:
                    state["real_failed"].add(name)
            elif "Timed out while launching application" in line:
                state["launch"] = True
            if "Test Suite '" in line:
                state["testing"] = True
                state["last"] = time.monotonic()

    reader = threading.Thread(target=read, daemon=True)
    reader.start()
    started = time.monotonic()
    while proc.poll() is None:
        now = time.monotonic()
        if state["launch"]:
            print("CI: application launch timed out; stopping this attempt.", flush=True)
            stop(proc)
            break
        idle = now - state["last"]
        if (state["testing"] and idle > limit) or (not state["testing"] and now - started > 1200):
            print("CI: no test progress. Stopping stalled attempt. Active test:", state["active"], flush=True)
            state["stalled"] = True
            stop(proc)
            break
        time.sleep(1)
    reader.join(timeout=5)
    return proc.returncode, state


def main():
    if len(sys.argv) < 3:
        raise SystemExit("usage: ci-run-tests.py <stall-seconds> <xcodebuild args...>")
    limit = float(sys.argv[1])
    args = sys.argv[2:]
    dest = args[args.index("-destination") + 1]
    cmd = ["xcodebuild"] + args
    code, first = run(cmd, limit)
    if code == 0 and not first["launch"] and not first["stalled"]:
        return 0

    launch_only = bool(first["launch_failed"]) and not first["real_failed"]
    if not (first["stalled"] or first["launch"] or launch_only):
        return code or 1

    print("CI: rebooting simulator and retrying unfinished tests once.", flush=True)
    reset_simulator(dest)
    retry = list(args)
    if "-resultBundlePath" in retry:
        i = retry.index("-resultBundlePath") + 1
        previous = retry[i]
        if os.path.exists(previous):
            os.rename(previous, previous + ".first")
    skips = ["-skip-testing:" + name for name in sorted(first["passed"])]
    # Keep the action at the end is unnecessary; xcodebuild accepts options before/after.
    retry = skips + retry
    if first["real_failed"]:
        # Already recorded real failures remain failures; don't mask them by skipping?
        # Re-running them is unnecessary, but preserve the overall failure below.
        pass
    code2, second = run(["xcodebuild"] + retry, limit)
    if first["real_failed"]:
        print("CI: first attempt had test failures:", ", ".join(sorted(first["real_failed"])), flush=True)
        return 1
    unexpected = first["failed"] - first["launch_failed"]
    if unexpected:
        print("CI: first attempt had failed tests:", ", ".join(sorted(unexpected)), flush=True)
        return 1
    if second["stalled"] or second["launch"]:
        return 1
    return code2


if __name__ == "__main__":
    sys.exit(main())
