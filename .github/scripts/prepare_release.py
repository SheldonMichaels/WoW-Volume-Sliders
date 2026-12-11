"""Check tagged release metadata and keep only the latest changelog section."""

import argparse
from pathlib import Path
import re
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tag", nargs="?", help="Release tag (omit for a preview)")
    tag = parser.parse_args().tag

    changelog = Path("CHANGELOG.md")
    sections = re.split(r"(?m)(?=^## v[0-9])", changelog.read_text(encoding="utf-8"))
    if len(sections) < 2:
        raise SystemExit("CHANGELOG.md must have a version heading such as '## v3.13.0'.")
    latest = sections[1].strip()

    if tag:
        release = re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+(?P<beta>-beta[0-9]*)?", tag)
        if not release:
            raise SystemExit(f"Unsupported release tag {tag!r}. Use vX.Y.Z or vX.Y.Z-betaN.")

        toc = Path("VolumeSliders/VolumeSliders.toc").read_text(encoding="utf-8")
        version = re.search(r"^## Version:[ \t]*(\S+)[ \t]*$", toc, re.MULTILINE)
        if not version or version[1] != tag[1:]:
            raise SystemExit(f"The TOC version must match {tag[1:]!r}.")
        if latest.splitlines()[0].split()[1] != tag:
            raise SystemExit(f"The latest changelog heading must match {tag!r}.")

        if not release["beta"]:
            ancestry = subprocess.run(
                ["git", "merge-base", "--is-ancestor", "HEAD", "refs/remotes/origin/master"],
                check=False,
            )
            if ancestry.returncode:
                raise SystemExit("A stable release must point to a commit on origin/master.")

    changelog.write_text(latest + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
