#!/usr/bin/env python3
import os
import re
import sys

bump = sys.argv[1]
if bump not in {"patch", "minor", "major"}:
    raise SystemExit(f"Unsupported bump: {bump}")

versions = []
for tag in os.environ.get("RELEASE_TAGS", "").split():
    match = re.fullmatch(r"v?(\d+)\.(\d+)\.(\d+)", tag)
    if match:
        versions.append(tuple(map(int, match.groups())))

if not versions:
    next_version = (1, 0, 0)
else:
    major, minor, patch = max(versions)
    if bump == "patch":
        patch += 1
    elif bump == "minor":
        minor, patch = minor + 1, 0
    elif bump == "major":
        major, minor, patch = major + 1, 0, 0
    else:
        raise SystemExit(f"Unsupported bump: {bump}")
    next_version = (major, minor, patch)

print(".".join(map(str, next_version)))
