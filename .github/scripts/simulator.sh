#!/bin/bash
# simulator.sh "iPhone 17|iPhone 16": starts the first of these that's installed and prints its id.
# A trailing * matches any ending. Mac only.
WANTED=$1 python3 - <<'PY'
import fnmatch, json, os, re, subprocess, sys
listed = subprocess.run(["xcrun", "simctl", "list", "devices", "available", "--json"], capture_output=True, check=True)
found = []
for runtime, devices in json.loads(listed.stdout)["devices"].items():
    version = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if version: found += [(int(version[1]), int(version[2]), d["name"], d["udid"]) for d in devices]
for want in os.environ["WANTED"].split("|"):
    hits = sorted(d for d in found if fnmatch.fnmatchcase(d[2], want))
    if hits:
        major, minor, name, udid = hits[-1]
        print(f"{name}, iOS {major}.{minor}", file=sys.stderr)
        subprocess.run(["xcrun", "simctl", "boot", udid], capture_output=True)
        print(udid)
        break
else:
    sys.exit(f"none of {os.environ['WANTED']} in {sorted({d[2] for d in found})}")
PY
