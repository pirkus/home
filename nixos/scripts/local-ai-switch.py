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


def switch(engine, directory, control=systemctl, *, model="stock"):
    target, other = {
        "strata": ("strata.service", "lmstudio.service"),
        "lmstudio": ("lmstudio.service", "strata.service"),
    }[engine]
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (directory / "lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if (directory / "active").exists():
            raise RuntimeError("AI services are disabled while gaming. Exit the game first.")
        selection = directory / "strata-model"
        previous = selection.read_text() if selection.exists() else ""
        selected = f"STRATA_MODEL={model}\n"
        change_model = engine == "strata" and selected != (previous or "STRATA_MODEL=stock\n")
        restore_state = ("active", "activating", "reloading")
        active = control("show", other, "--property=ActiveState", "--value").stdout.strip()
        target_active = False
        if change_model:
            target_active = control("show", target, "--property=ActiveState", "--value").stdout.strip() in restore_state
            selection.write_text(selected)
        try:
            control("stop", other)
            if change_model:
                control("stop", target)
            control("start", target)
            state = control("show", target, "--property=ActiveState", "--value").stdout.strip()
            if state not in ("active", "activating"):
                raise RuntimeError(f"{target} did not start (state: {state}). Check its user journal.")
        except (RuntimeError, subprocess.SubprocessError):
            if change_model:
                selection.write_text(previous)
            control("stop", target)
            if active in restore_state:
                control("start", other)
            elif target_active:
                control("start", target)
            raise
    print(f"Started {target}; stopped {other}.")


def main():
    args = sys.argv[1:]
    if args not in (["strata"], ["strata", "sc117"], ["lmstudio"]):
        print("Usage: local-ai-switch strata [sc117] | lmstudio", file=sys.stderr)
        return 2
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
    try:
        switch(args[0], runtime / "lmstudio-gaming", model=args[1] if len(args) == 2 else "stock")
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"local-ai-switch: {error}", file=sys.stderr)
        if getattr(error, "stderr", None):
            print(error.stderr, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
