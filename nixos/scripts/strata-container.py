#!/usr/bin/env python3
"""Own a detached Docker container through startup, cancellation and shutdown."""
import os
import signal
import socket
import subprocess
import sys
import time


def main():
    stopping = False

    def stop(_signum, _frame):
        nonlocal stopping
        stopping = True

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    container = None
    logs = None
    waiter = None
    try:
        # Keep the Docker client alive during cancellation: the daemon can
        # finish creating the container even after its client has been killed.
        # KillMode=process makes SIGTERM reach this supervisor alone.
        created = subprocess.run(["docker", "run", "--detach", *sys.argv[1:]],
                                 check=True, capture_output=True, text=True)
        container = created.stdout.strip()
        if stopping:
            return 0
        logs = subprocess.Popen(["docker", "logs", "--follow", container])
        waiter = subprocess.Popen(["docker", "wait", container],
                                  stdout=subprocess.PIPE, text=True)
        address = os.environ.get("NOTIFY_SOCKET")
        if address:
            if address.startswith("@"):
                address = "\0" + address[1:]
            with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as notify:
                notify.sendto(b"READY=1\nSTATUS=Downloading or loading Qwen3.8-Flash-Next", address)
        while waiter.poll() is None:
            if stopping:
                return 0
            time.sleep(0.2)
        result = waiter.communicate()[0].strip()
        return int(result) if result.isdigit() else 1
    except subprocess.CalledProcessError as error:
        print(error.stderr or str(error), file=sys.stderr, flush=True)
        return 1
    finally:
        if container:
            # --rm removes only this run's disposable container, never its data volume.
            subprocess.run(["docker", "stop", "--timeout", "120", container],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                           timeout=130)
            # Wait for --rm cleanup before allowing another service start.
            for _ in range(100):
                exists = subprocess.run(["docker", "inspect", container],
                                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                if exists.returncode:
                    break
                time.sleep(0.1)
        for process in (logs, waiter):
            if process is not None:
                if process.poll() is None:
                    process.terminate()
                process.wait(timeout=10)


if __name__ == "__main__":
    sys.exit(main())
