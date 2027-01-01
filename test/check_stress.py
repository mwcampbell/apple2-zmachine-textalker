#!/usr/bin/env python3
"""Check that each entry spoken in a stress run is intact.  usage: check_stress.py LOG"""
import re, sys
from make_stress import line
text = ""
for l in open(sys.argv[1]):
    m = re.match(r"\s*[\d.]+ SAY\s+\[(.*)\]$", l.rstrip("\n"))
    if m: text += re.sub(r"<[0-9A-F]{2}>", "", m[1].replace("f", "")) + ("\n" if "<0D>" in m[1] else "")
text = text.replace("(MORE)", "")
got = [re.sub(r"\s+", " ", t).strip() for t in re.findall(r"ENTRY[^.]*\.", text)]
bad = 0
for g in got:
    i = int(re.match(r"ENTRY (\d+)", g)[1])
    if g != line(i).upper(): bad += 1; print("BAD", g, "\n   ", line(i).upper())
print(len(got), "entries spoken,", bad, "wrong;", "checksum:", re.findall(r"CHECKSUM IS \w+", text), "calls:", re.findall(r"CALLS ARE \w+", text))
sys.exit(bool(bad) or not got or "CHECKSUM IS RIGHT" not in text or "CALLS ARE RIGHT" not in text)
