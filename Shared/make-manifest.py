"""Writes content-manifest.json: the 5etools commit and the git blob hash of every bundled file.

Usage: python3 make-manifest.py <repo dir> <output file> <prefix filter: "data/" or "">
The in-app updater compares these hashes with GitHub to download only changed files.
"""
import json
import subprocess
import sys

repo, out, mode = sys.argv[1], sys.argv[2], sys.argv[3]

def run(*args):
    return subprocess.check_output(["git", "-C", repo, *args], text=True)

commit = run("rev-parse", "HEAD").strip()
date = run("log", "-1", "--format=%cI").strip()
files = {}
for line in run("ls-tree", "-r", "HEAD").splitlines():
    meta, path = line.split("\t", 1)
    _, kind, sha = meta.split()
    if kind == "blob":
        files[path] = sha

json.dump({"commit": commit, "date": date, "files": files}, open(out, "w"))
