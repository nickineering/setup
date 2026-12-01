#!/usr/bin/env -S uv run --script --quiet
# /// script
# requires-python = ">=3.13"
# dependencies = ["pyautogui>=0.9.54"]
# ///
"""Never, ever let something time out.

Two idle clocks, so two mechanisms: `caffeinate` asserts against the sleep
timers, which a posted event cannot reset, and the nudge resets `HIDIdleTime`,
which `caffeinate` does not touch. See the README.

The nudge needs Accessibility permission for the terminal running it (System
Settings > Privacy & Security > Accessibility). Without it macOS drops the
posted events silently and apps report you as away; sleep is still held off.
"""

import os
import signal
import subprocess
import sys
from time import sleep

INTERVAL_SECONDS = 60

# lib/colors.sh's warn(), so this looks like the shell scripts in this repo
YELLOW = "\033[33m"
DIM = "\033[38;5;245m"
RESET = "\033[0m"

signals_during_import: list[int] = []


def remember_signal(signum: int, _frame: object) -> None:
    signals_during_import.append(signum)


def exit_quietly(signum: int) -> None:
    """Exit with the shell's 128+N code, leaving the cursor at column 0."""
    if signum == signal.SIGINT and sys.stdout.isatty():
        # The tty echoed "^C" without a newline; zsh marks the gap with "%".
        sys.stdout.write("\n")
    sys.stdout.flush()
    # os._exit would make uv lose a race with its own child and complain.
    sys.exit(128 + signum)


def quiet_exit(signum: int, _frame: object) -> None:
    """Stop on Ctrl-C or `kill` without spilling a traceback."""
    # The signal arrives twice, from the process group and from uv forwarding
    # it. The second lands during shutdown, where SystemExit prints a traceback.
    signal.signal(signal.SIGINT, signal.SIG_IGN)
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    exit_quietly(signum)


signal.signal(signal.SIGINT, remember_signal)
signal.signal(signal.SIGTERM, remember_signal)

# Imported here, behind the handlers above, because pyautogui's macOS backend
# wraps `import Quartz` in a bare `except:` — which turns a Ctrl-C during its
# slow import into a bogus "you must first install pyobjc-core" error.
import pyautogui

if signals_during_import:
    exit_quietly(signals_during_import[0])

signal.signal(signal.SIGINT, quiet_exit)
signal.signal(signal.SIGTERM, quiet_exit)


def nudge() -> None:
    """Move the pointer one pixel and straight back, leaving it where it was."""
    # Leftwards, except at the left edge: macOS clamps a move off the right edge
    # back to the starting pixel, and then nothing moves at all.
    x, y = pyautogui.position()
    pyautogui.moveTo(x - 1 if x > 0 else x + 1, y)
    pyautogui.moveTo(x, y)


def report_failsafe() -> None:
    """Explain the corner-means-stop rule, which a traceback would not."""
    stopped = "awake stopped: the pointer is in a screen corner, which means stop."
    fix = "Move it out of the corner and run awake again."
    warn, dim, reset = (YELLOW, DIM, RESET) if sys.stderr.isatty() else ("", "", "")
    print(f"{warn}⚠ {stopped}{reset}", file=sys.stderr)
    print(f"{dim}  {fix}{reset}", file=sys.stderr)


def hold_display_on() -> subprocess.Popen[bytes]:
    """Assert against display and idle system sleep for as long as we run."""
    # -w ties the assertion to our pid, so even a SIGKILL releases it. Being our
    # child is not enough: an orphan would hold it indefinitely.
    return subprocess.Popen(["caffeinate", "-d", "-i", "-w", str(os.getpid())])


def main() -> None:
    # Bound to a name so the child is not collected while it is still running.
    _assertion = hold_display_on()
    while True:
        try:
            nudge()
        except pyautogui.FailSafeException:
            report_failsafe()
            sys.exit(1)
        sleep(INTERVAL_SECONDS)


if __name__ == "__main__":
    main()
