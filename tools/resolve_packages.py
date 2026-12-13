"""Resolve Xcode packages with bounded network waits and preserved diagnostics."""
import argparse
import os
from pathlib import Path
import queue
import signal
import subprocess
import sys
import threading
import time


def stop(process):
    # Xcode launches Git helpers. Stop the whole attempt, not just its parent.
    if os.name == 'posix':
        try:
            os.killpg(process.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
    elif process.poll() is None:
        process.terminate()
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait(timeout=5)
    finally:
        if os.name == 'posix':
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass


def attempt(command, log, *, timeout=1200, idle=600, env=None):
    # Binary Swift packages can download for several minutes without log output.
    process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               text=True, encoding='utf-8', errors='replace', env=env,
                               start_new_session=os.name == 'posix')
    lines = queue.Queue()

    def read():
        try:
            for line in process.stdout:
                lines.put(line)
        finally:
            lines.put(None)

    reader = threading.Thread(target=read, daemon=True)
    reader.start()
    started = last_output = time.monotonic()
    ended = False
    try:
        while True:
            try:
                line = lines.get(timeout=0.1)
                if line is None:
                    ended = True
                else:
                    last_output = time.monotonic()
                    log.write(line); log.flush()
                    print(line, end='', flush=True)
            except queue.Empty:
                pass
            code = process.poll()
            if code is not None and ended and lines.empty():
                return code
            now = time.monotonic()
            if now - started >= timeout or now - last_output >= idle:
                reason = 'total time limit' if now - started >= timeout else 'no progress output'
                message = f'Package resolution stopped: {reason}.\n'
                log.write(message); log.flush()
                print('::warning::' + message.strip(), flush=True)
                return 124
    finally:
        stop(process)
        reader.join(timeout=5)
        process.stdout.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--packages', type=Path, required=True)
    parser.add_argument('--log', type=Path, required=True)
    args = parser.parse_args()
    args.packages.mkdir(parents=True, exist_ok=True)
    args.log.parent.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, GIT_TERMINAL_PROMPT='0', GIT_HTTP_LOW_SPEED_LIMIT='1024',
               GIT_HTTP_LOW_SPEED_TIME='120')
    command = ['xcodebuild', '-resolvePackageDependencies', '-project', 'SweatCaster.xcodeproj',
               '-scheme', 'SweatCaster', '-clonedSourcePackagesDirPath', str(args.packages),
               '-scmProvider', 'system']
    with args.log.open('w+', encoding='utf-8') as log:
        return resolve(command, log, env)


def resolve(command, log, env):
    # Both jobs allow 42 minutes. Keep two minutes for process cleanup.
    deadline = time.monotonic() + 2400
    for number in range(1, 4):
        remaining = int(deadline - time.monotonic())
        if number > 1 and remaining < 60:
            break
        offset = log.tell()
        print(f'Resolving packages, attempt {number}, {remaining}s left.', flush=True)
        code = attempt(command, log, timeout=min(1200, remaining), env=env)
        if code == 0:
            return 0
        log.seek(offset)
        output = log.read().lower()
        log.seek(0, os.SEEK_END)
        transient = any(marker in output for marker in (
            'curl 56', 'operation timed out', 'could not resolve host',
            'connection reset', 'early eof', 'bytes of body are still expected'))
        if number == 3 or (number == 2 and not transient):
            break
        if transient:
            # Retry in the same checkout with less concurrent Git traffic.
            env = env.copy()
            index = int(env.get('GIT_CONFIG_COUNT', '0'))
            for key, value in [('http.version', 'HTTP/1.1'), ('http.maxRequests', '2')]:
                env[f'GIT_CONFIG_KEY_{index}'] = key
                env[f'GIT_CONFIG_VALUE_{index}'] = value
                index += 1
            env['GIT_CONFIG_COUNT'] = str(index)
            time.sleep(10 * number)
    print(f'::error::Package resolution failed (exit {code}). See FadedAI-Packages.log.', flush=True)
    return code



if __name__ == '__main__':
    sys.exit(main())
