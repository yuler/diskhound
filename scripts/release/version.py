"""Choose a version for an immutable tested commit. Run from the repository root."""
import json
import os
import re
import subprocess
from pathlib import Path


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def bump(previous, changes):
    if not previous:
        return "0.1.0"
    major, minor, patch = map(int, previous.removeprefix("v").split("."))
    priority = 0
    for title, labels in changes:
        overrides = set(labels) & {"release:major", "release:minor", "release:patch"}
        if len(overrides) > 1:
            raise ValueError("Conflicting release labels")
        if overrides:
            rank = {"release:major": 2, "release:minor": 1, "release:patch": 0}[overrides.pop()]
        else:
            rank = 2 if "breaking change" in labels else int("✨" in title)
        priority = max(priority, rank)
    if priority == 2:
        return f"{major + 1}.0.0"
    if priority == 1:
        return f"{major}.{minor + 1}.0"
    return f"{major}.{minor}.{patch + 1}"


def plan():
    sha = run("git", "rev-parse", "HEAD")
    repo = os.environ["GITHUB_REPOSITORY"]
    releases = json.loads(run("gh", "api", f"repos/{repo}/releases?per_page=100"))
    published = [r["tag_name"] for r in releases if not r["draft"] and not r["prerelease"]
                 and re.fullmatch(r"v\d+\.\d+\.\d+", r["tag_name"])]
    previous = max(published, key=lambda t: tuple(map(int, t[1:].split("."))), default=None)
    if previous:
        run("git", "merge-base", "--is-ancestor", previous, sha)
    ref = f"{previous}..{sha}" if previous else sha
    log = run("git", "log", "--first-parent", "--format=%H %s", ref, "--", "cli", "macos", "scripts/release", "scripts/macos-bundle.sh")
    if not log:
        return
    changes = []
    if previous:
        for line in log.splitlines():
            commit, title = line.split(" ", 1)
            prs = json.loads(run("gh", "api", f"repos/{repo}/commits/{commit}/pulls"))
            labels = [label["name"].lower() for pr in prs if pr["merged_at"] for label in pr["labels"]]
            changes.append((title, labels))
    version = bump(previous, changes)
    build = int(run("git", "rev-list", "--count", sha)) + 1
    with Path(os.environ["GITHUB_OUTPUT"]).open("a") as out:
        print("version=" + version, file=out)
        print("build=" + str(build), file=out)
    print(f"Planned v{version} ({build}) for {sha}")


if __name__ == "__main__":
    plan()
