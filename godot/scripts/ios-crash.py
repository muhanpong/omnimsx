#!/usr/bin/env python3
"""Prints the reason and the crashed thread's calls of an Apple crash report (.ips)."""
import json
import sys

head, body = open(sys.argv[1], encoding="utf-8").read().split("\n", 1)
report = json.loads(body)
print("crash:", report.get("exception"), report.get("termination"), report.get("asi"))
images = report["usedImages"]
for thread in report["threads"]:
    if not thread.get("triggered"):
        continue
    print("thread:", thread.get("name", thread.get("queue", "")))
    for frame in thread["frames"][:40]:
        print("  %s+0x%x %s" % (images[frame["imageIndex"]].get("name"), frame["imageOffset"], frame.get("symbol", "")))
