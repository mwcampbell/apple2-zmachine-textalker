#!/usr/bin/env python3
"""Run a disk image in headless MAME, following a script of steps.

usage: run_mame.py DISK STEPSFILE LOGFILE [--wav FILE] [--slot N] [--no-echo]
Step language (one per line): idle [timeout] | type TEXT | keys TEXT (waits for idle
before each key; \\r = Return in both) |
ctrl LETTER | key NAME (see ports) | wait SECONDS | screen | swap IMAGE | peek ADDR N |
save FILE | ports | more (press a key at each MORE; use after
idle) | fast MILLISECONDS TEXT
"""
import argparse, os, shutil, subprocess, sys
here = os.path.dirname(os.path.abspath(__file__))
p = argparse.ArgumentParser()
p.add_argument("disk"); p.add_argument("steps"); p.add_argument("log")
p.add_argument("--wav"); p.add_argument("--slot", default="5"); p.add_argument("--no-echo", action="store_true")
p.add_argument("--timeout", type=int, default=600); p.add_argument("--machine", default="apple2ee")
a = p.parse_args()
mame = shutil.which("mame") or "/usr/games/mame"
cmd = [mame, a.machine, "-rompath", os.path.join(here, "..", "roms"), "-sl4", "", "-flop1", a.disk,
       "-video", "none", "-nothrottle", "-skip_gameinfo", "-seconds_to_run", "3000",
       "-sound", "none", "-autoboot_delay", "0", "-autoboot_script", os.path.join(here, "harness.lua"),
       "-nvram_directory", "/tmp/a2nvram", "-cfg_directory", "/tmp/a2cfg"]
if not a.no_echo: cmd += ["-sl" + a.slot, "echoii"]
if a.wav: cmd += ["-wavwrite", os.path.abspath(a.wav)]
env = dict(os.environ, A2_SCRIPT=os.path.abspath(a.steps), A2_LOG=os.path.abspath(a.log), SDL_VIDEODRIVER="dummy")
r = subprocess.run(cmd, env=env, timeout=a.timeout, capture_output=True, text=True)
if r.returncode or "rror" in r.stderr: sys.stderr.write(r.stdout[-2000:] + r.stderr[-2000:])
print(open(a.log).read(), end="")
