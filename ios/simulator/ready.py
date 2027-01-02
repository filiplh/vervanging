#!/usr/bin/python3
"""Prepare one simulator inside a factory heavy run. Print its UDID on success."""

import argparse
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys
import time


# Both projects use this per-user lock, including worktrees and private device sets.
LOCK = Path.home() / "Library/Caches/ios-simulator-startup.lock"
XCRUN = "/usr/bin/xcrun"  # Bypass the UI session's scoped xcrun adapter.
MIN_IDLE = 35
MAX_CPU = 50  # ps reports 100 per core.
QUIET_SAMPLES = 3
WAIT_LIMIT = 120


def read(*args, timeout=10):
    return subprocess.check_output(args, timeout=timeout, text=True,
                                   env={**os.environ, "LC_ALL": "C"}).strip()


def idle_percent():
    # The first row is the average since boot. The second covers the last two seconds.
    rows = [line.split() for line in read("iostat", "-n", "0", "-w", "2", "-c", "2").splitlines()
            if line.strip() and line.strip()[0].isdigit()]
    if len(rows) != 2 or len(rows[-1]) != 6 or not 0 <= int(rows[-1][2]) <= 100:
        raise RuntimeError("Cannot measure Mac CPU headroom.")
    return int(rows[-1][2])


def simulator_loads():
    """Map each launchd_sim PID to CPU usage including its descendants, across sets."""
    children, cpu, roots = {}, {}, []
    for line in read("ps", "-A", "-o", "pid=,ppid=,pcpu=,ucomm=").splitlines():
        pid, parent, usage, name = line.split(None, 3)
        children.setdefault(parent, []).append(pid)
        cpu[pid] = float(usage)
        if name.strip() == "launchd_sim":
            roots.append(pid)
    if not cpu:
        raise RuntimeError("Cannot count running simulators.")
    loads = {}
    for root in roots:
        family = [root]
        for pid in family:
            family.extend(children.get(pid, ()))
        # A new launchd without services is still starting.
        loads[root] = sum(cpu[p] for p in family) if len(family) > 1 else float("inf")
    return loads


def wait_quiet(deadline, pid=None):
    until = min(deadline, time.monotonic() + WAIT_LIMIT)
    streak = 0
    while time.monotonic() < until:
        idle = idle_percent()
        loads = simulator_loads()
        if pid is None:
            limit = 3 if os.getenv("SIMULATOR_ALLOW_THIRD") == "1" else 2
            if len(loads) >= limit:
                raise RuntimeError(f"{len(loads)} simulators already running. Cold boot deferred.")
            cpu = max(loads.values(), default=0)
        elif pid not in loads:
            raise RuntimeError("Simulator stopped while waiting.")
        else:
            cpu = loads[pid]
        streak = streak + 1 if idle >= MIN_IDLE and cpu <= MAX_CPU else 0
        if streak == QUIET_SAMPLES and time.monotonic() <= until:
            return
    raise RuntimeError("CPU stayed busy. Retry when the Mac and simulator have settled.")


def choose(sc, *, udid=None, model=None, version=None):
    devices = json.loads(read(*sc, "list", "devices", "available", "--json"))["devices"]
    if udid:
        matches = [d for group in devices.values() for d in group if d["udid"] == udid]
    else:
        runtimes = json.loads(read(*sc, "list", "runtimes", "--json"))["runtimes"]
        supported = [r for r in runtimes if r["isAvailable"] and r["name"].startswith("iOS ")
                     and (not version or r["version"] == version)
                     and any(t["name"] == model for t in r.get("supportedDeviceTypes", []))]
        if not supported:
            raise RuntimeError(f"No compatible iOS runtime for {model}.")
        latest = max(supported, key=lambda r: tuple(map(int, r["version"].split("."))))["version"]
        matches = [d for r in supported if r["version"] == latest
                   for d in devices.get(r["identifier"], []) if d["name"] == model
                   and any(t["name"] == model and t["identifier"] == d["deviceTypeIdentifier"]
                           for t in r["supportedDeviceTypes"])]
    if len(matches) != 1:
        raise RuntimeError(f"Expected one available {udid or model}, found {len(matches)}.")
    return matches[0]


def require_heavy_run():
    if not os.environ.get("FACTORY_LOCK_HEAVY"):
        raise RuntimeError("Run under .factory/bin/factory lock heavy --")


def prepare(*, device_set=None, udid=None, model=None, version=None):
    require_heavy_run()
    sc = [XCRUN, "simctl"]
    if device_set is not None:
        folder = Path(device_set).resolve(strict=True)
        default = Path.home() / "Library/Developer/CoreSimulator/Devices"
        if not udid or not folder.is_dir() or (default.exists() and folder.samefile(default)):
            raise RuntimeError("Specify a private simulator directory and a device ID.")
        sc.extend(["--set", str(folder)])
    elif not model or udid:
        raise RuntimeError("A private device requires --set.")
    # Stay inside the UI pack's 300-second step timeout, including contention.
    deadline = time.monotonic() + 270
    LOCK.parent.mkdir(parents=True, exist_ok=True)
    with LOCK.open("a") as lock:
        while True:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.monotonic() >= deadline:
                    raise RuntimeError("Another simulator is still starting.")
                time.sleep(1)
        device = choose(sc, udid=udid, model=model, version=version)
        udid, state = device["udid"], device["state"]
        if state not in ("Booted", "Booting", "Shutdown"):
            raise RuntimeError(f"Simulator is {state}. Retry after the transition.")
        print(f'{device["name"]} is {state}. Waiting for readiness.', file=sys.stderr, flush=True)
        boot = state == "Shutdown"
        if boot:
            wait_quiet(deadline)
        seconds = min(240, deadline - time.monotonic())
        if seconds <= 0:
            raise RuntimeError("Timed out before simulator startup.")
        subprocess.run([*sc, "bootstatus", udid, *(["-b"] if boot else [])],
                       check=True, stdout=subprocess.DEVNULL, timeout=seconds)
        manager = [*sc, "spawn", udid, "launchctl", "managerpid"]
        pid = read(*manager)
        if not pid.isdigit() or int(pid) <= 1:
            raise RuntimeError("Cannot identify the simulator process.")
        wait_quiet(deadline, pid)
        if read(*manager) != pid:
            raise RuntimeError("Simulator restarted while waiting.")
        print(f'Simulator ready (launchd_sim {pid}).', file=sys.stderr, flush=True)
        return udid


def main():
    if sys.argv[1:2] == ["session"]:
        require_heavy_run()
        adapter = Path(__file__).resolve().parent / "bin/xcrun"
        if not adapter.is_file() or not os.access(adapter, os.X_OK) or os.pathsep in str(adapter):
            raise RuntimeError("The UI session needs its executable bin/xcrun adapter.")
        if len(sys.argv) < 3 or not Path(sys.argv[2]).is_file():
            raise RuntimeError("Pass the trusted simulator-session.sh path after session.")
        env = dict(os.environ, PATH=str(adapter.parent) + os.pathsep + os.environ["PATH"])
        os.execve("/bin/sh", ["sh", *sys.argv[2:]], env)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--set", dest="device_set", required=True, type=Path)
    parser.add_argument("udid")
    print(prepare(**vars(parser.parse_args())))


def run(action):
    try:
        action()
    except (OSError, ValueError, KeyError, RuntimeError, subprocess.SubprocessError) as exc:
        sys.exit(f"Simulator check stopped: {exc}")


if __name__ == "__main__":
    run(main)
