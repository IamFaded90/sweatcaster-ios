"""Run one build command with bounded waits and diagnostics; never retry it."""
import argparse
import codecs
import json
import math
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

from resolve_packages import stop


def command_output(command, timeout=10):
    try:
        result = subprocess.run(command, capture_output=True, text=True, timeout=timeout,
                                encoding="utf-8", errors="replace")
        return result.stdout + result.stderr
    except (OSError, subprocess.TimeoutExpired) as error:
        return f"Diagnostic unavailable: {type(error).__name__}\n"


def cpu_seconds(value):
    days, _, clock = value.rpartition("-")
    fields = [float(part) for part in clock.split(":")]
    seconds = 0.0
    for field in fields:
        seconds = seconds * 60 + field
    return seconds + (int(days) * 86400 if days else 0)


def process_snapshot(root_pid):
    # comm (executable name) deliberately excludes command arguments and secrets.
    raw = command_output(["ps", "-axo", "pid=,ppid=,time=,rss=,comm="])
    processes = {}
    for line in raw.splitlines():
        try:
            pid, parent, cpu, rss, name = line.strip().split(None, 4)
            processes[int(pid)] = {"parent": int(parent), "cpu": cpu_seconds(cpu),
                                   "rss_kib": int(rss), "name": name}
        except ValueError:
            continue
    # Xcode's build and asset services can be launched outside the root's
    # process group. Include their children when measuring compiler activity.
    service_names = {"XCBBuildService", "SWBBuildService", "actool", "ibtoold", "AssetCatalogSimulatorAgent"}
    descendants = {root_pid} | {pid for pid, row in processes.items() if Path(row["name"]).name in service_names}
    while True:
        added = {pid for pid, row in processes.items() if row["parent"] in descendants}
        if added <= descendants:
            break
        descendants |= added
    selected = {pid: row for pid, row in processes.items() if pid in descendants}
    return raw, selected, root_pid in processes


def stalled(now, last_output, last_cpu_activity, *, quiet_seconds=1200, cpu_idle_seconds=300):
    # A quiet, CPU-active Swift compiler must not be mistaken for a stuck build.
    return now - last_output >= quiet_seconds and now - last_cpu_activity >= cpu_idle_seconds


def collect_diagnostics(directory, processes):
    directory.mkdir(parents=True, exist_ok=True)
    (directory / "memory.txt").write_text(command_output(["vm_stat"]), encoding="utf-8")
    (directory / "disk.txt").write_text(command_output(["df", "-h"]), encoding="utf-8")
    if sys.platform == "darwin":
        candidates = [(pid, row) for pid, row in processes.items()
                      if Path(row["name"]).name in
                      {"actool", "ibtoold", "AssetCatalogSimulatorAgent", "swift-frontend", "xcodebuild"}]
        # Prefer the tool that stalled in build 119; sampling is read-only and bounded.
        candidates.sort(key=lambda item: Path(item[1]["name"]).name == "xcodebuild")
        for pid, _ in candidates[:3]:
            (directory / f"sample-{pid}.txt").write_text(
                command_output(["sample", str(pid), "3"], timeout=8), encoding="utf-8")


def record_status(diagnostics, log_path, reason, code, elapsed, timeout):
    status = {"reason": reason, "exit_code": code,
              "elapsed_seconds": round(elapsed, 1), "timeout_seconds": timeout}
    try:
        diagnostics.mkdir(parents=True, exist_ok=True)
        (diagnostics / "status.json").write_text(json.dumps(status, indent=2) + "\n", encoding="utf-8")
    except OSError as error:
        print(f"::warning::Build status file could not be written: {type(error).__name__}", flush=True)
    if summary := os.environ.get("GITHUB_STEP_SUMMARY"):
        try:
            with open(summary, "a", encoding="utf-8") as output:
                output.write(f"\nBuild command `{log_path.name}`: **{reason}**, exit {code}, "
                             f"{status['elapsed_seconds']/60:.1f} minutes.\n")
        except OSError as error:
            print(f"::warning::Build summary could not be written: {type(error).__name__}", flush=True)


def run(command, log_path, diagnostics, *, timeout=9000, quiet_seconds=1200,
        cpu_idle_seconds=300, interval=60, poll=0.25, snapshot=process_snapshot,
        collect=collect_diagnostics):
    log_path.parent.mkdir(parents=True, exist_ok=True)
    diagnostics.mkdir(parents=True, exist_ok=True)
    started = last_output = last_cpu_activity = time.monotonic()
    previous_cpu = {}
    next_snapshot = started
    processes = {}
    sampled = False
    reason = "completed"
    code = 1
    process = None
    previous_handler = signal.getsignal(signal.SIGTERM)
    decoder = codecs.getincrementaldecoder("utf-8")(errors="replace")

    def interrupted(signum, frame):
        raise KeyboardInterrupt

    def try_collect(location):
        try:
            collect(diagnostics / location, processes)
        except (OSError, subprocess.SubprocessError) as error:
            print(f"::warning::Build diagnostics unavailable: {type(error).__name__}", flush=True)

    signal.signal(signal.SIGTERM, interrupted)
    try:
        with log_path.open("wb") as writer, log_path.open("rb") as reader:
            process = subprocess.Popen(command, stdout=writer, stderr=subprocess.STDOUT,
                                       start_new_session=os.name == "posix")
            while True:
                data = reader.read(1024 * 1024)
                now = time.monotonic()
                if data:
                    last_output = now
                    sys.stdout.write(decoder.decode(data))
                    sys.stdout.flush()
                result = process.poll()
                if result is not None:
                    # Drain the final output before reporting success/failure.
                    if data:
                        continue
                    code = result if result >= 0 else 128 - result
                    reason = "completed" if code == 0 else "command_failed"
                    break
                if now >= next_snapshot:
                    raw, processes, valid = snapshot(process.pid)
                    current_cpu = {pid: row["cpu"] for pid, row in processes.items()}
                    # Missing ps data must never cause a false idle termination.
                    if not valid or any(cpu > previous_cpu.get(pid, -1) for pid, cpu in current_cpu.items()):
                        last_cpu_activity = now
                    previous_cpu = current_cpu
                    try:
                        with (diagnostics / "processes.log").open("a", encoding="utf-8") as output:
                            output.write(f"\nElapsed {now - started:.0f}s; quiet {now - last_output:.0f}s\n{raw}")
                    except OSError as error:
                        print(f"::warning::Process log unavailable: {type(error).__name__}", flush=True)
                    print(f"\n[build] Elapsed {(now-started)/60:.1f} min; "
                          f"last compiler output {(now-last_output)/60:.1f} min ago; "
                          f"tracked RSS {sum(row['rss_kib'] for row in processes.values()) // 1024} MiB.", flush=True)
                    next_snapshot = now + interval
                if time.monotonic() - started >= timeout:
                    reason, code = "time_budget_exhausted", 124
                    break
                if stalled(now, last_output, last_cpu_activity, quiet_seconds=quiet_seconds,
                           cpu_idle_seconds=cpu_idle_seconds):
                    reason, code = "no_output_and_no_cpu_progress", 124
                    break
                if not sampled and now - last_output >= min(600, quiet_seconds):
                    print("::warning::Build output is quiet; collecting process samples before deciding whether it is stuck.", flush=True)
                    try_collect("quiet")
                    sampled = True
                time.sleep(poll)
    except KeyboardInterrupt:
        reason, code = "cancelled", 130
    except OSError as error:
        if process is None:
            reason, code = "launch_failed", 127
        else:
            reason, code = "log_read_failed", 1
        print(f"::error::Build wrapper error ({reason}): {type(error).__name__}", flush=True)
    finally:
        try:
            if code not in (0, 130):
                try_collect("exit")
        finally:
            try:
                if process is not None:
                    stop(process)
            except (OSError, subprocess.SubprocessError) as error:
                print(f"::warning::Build process cleanup failed: {type(error).__name__}", flush=True)
            finally:
                signal.signal(signal.SIGTERM, previous_handler)
        if remaining := decoder.decode(b"", final=True):
            print(remaining, end="", flush=True)
        record_status(diagnostics, log_path, reason, code, time.monotonic() - started, timeout)
    if code:
        print(f"::error::Build command stopped: {reason} (exit {code}). See diagnostics for {log_path.name}.", flush=True)
    return code


def available_budget(requested, job_started, now, *, job_minutes=240, reserve_minutes=15):
    # The simulator job may need a larger cold-build budget than the device job.
    # Reserve cleanup/cache time independently of the cache upload's own deadline.
    if not all(math.isfinite(value) for value in (job_minutes, reserve_minutes)):
        raise ValueError("Job and reserve budgets must be finite")
    if not 0 < reserve_minutes < job_minutes:
        raise ValueError("Reserve must be positive and shorter than the job")
    remaining = (job_minutes - reserve_minutes) * 60 - (now - job_started)
    return min(requested, max(0, remaining)) if job_started else requested


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--log", type=Path, required=True)
    parser.add_argument("--diagnostics", type=Path, required=True)
    parser.add_argument("--minutes", type=float, default=150)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command or not math.isfinite(args.minutes) or args.minutes <= 0:
        parser.error("A command and a positive time budget are required")
    try:
        started = float(os.environ.get("FADEDAI_JOB_STARTED", "0"))
        if not math.isfinite(started) or started < 0:
            raise ValueError
    except ValueError:
        parser.error("FADEDAI_JOB_STARTED must be a nonnegative Unix timestamp")
    try:
        budget = available_budget(
            args.minutes * 60, started, time.time(),
            job_minutes=float(os.environ.get("FADEDAI_JOB_LIMIT_MINUTES", "240")),
            reserve_minutes=float(os.environ.get("FADEDAI_JOB_RESERVE_MINUTES", "15")))
    except ValueError as error:
        parser.error(f"Invalid build budget: {error}")
    print(f"Build command budget: {budget / 60:.1f} minutes; cleanup time is reserved.", flush=True)
    if budget <= 0:
        record_status(args.diagnostics, args.log, "time_budget_exhausted", 124, 0, 0)
        print("::error::Build budget exhausted; leaving time to preserve diagnostics.")
        return 124
    return run(command, args.log, args.diagnostics, timeout=budget)


if __name__ == "__main__":
    sys.exit(main())
