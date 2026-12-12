#!/usr/bin/env python3
"""Switch GPU inference services, sharing the gaming-mode lock."""
import fcntl
import os
from pathlib import Path
import subprocess
import sys


def systemctl(*args):
    return subprocess.run(["systemctl", "--user", *args], check=True,
                          capture_output=True, text=True, timeout=180)


def switch(engine, directory, control=systemctl):
    target, other = {
        "strata": ("strata.service", "lmstudio.service"),
        "lmstudio": ("lmstudio.service", "strata.service"),
    }[engine]
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (directory / "lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if (directory / "active").exists():
            raise RuntimeError("AI services are disabled while gaming. Exit the game first.")
        active = control("show", other, "--property=ActiveState", "--value").stdout.strip()
        control("stop", other)
        try:
            control("start", target)
            state = control("show", target, "--property=ActiveState", "--value").stdout.strip()
            if state not in ("active", "activating"):
                raise RuntimeError(f"{target} did not start (state: {state}). Check its user journal.")
        except (RuntimeError, subprocess.SubprocessError):
            control("stop", target)
            if active in ("active", "activating", "reloading"):
                control("start", other)
            raise
    print(f"Started {target}; stopped {other}.")


def main():
    args = sys.argv[1:]
    if args not in (["strata"], ["lmstudio"]):
        print("Usage: local-ai-switch strata|lmstudio", file=sys.stderr)
        return 2
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
    try:
        switch(args[0], runtime / "lmstudio-gaming")
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"local-ai-switch: {error}", file=sys.stderr)
        if getattr(error, "stderr", None):
            print(error.stderr, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
