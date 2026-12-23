#!/usr/bin/env python3
"""Copies the notices of Tailscale and its Go modules from conterm-x, whose
list covers the iOS build too."""
import sys

MARK = "\n---\n\n## Tailscale and what it is made of\n"
theirs = open(sys.argv[1] + "/NOTICE.md").read()
ours = open("NOTICE.md").read()
open("NOTICE.md", "w").write(ours.split(MARK)[0].rstrip() + "\n" + MARK + theirs.split(MARK)[1])
