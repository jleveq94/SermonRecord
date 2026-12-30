#!/usr/bin/env python3
"""Prints a version's title or notes from CHANGELOG.md.

usage: release-notes.py title|notes TAG, or release-notes.py check|version

A tag without its own section gets the newest section, in case a release is published under another number.
"""
import pathlib
import re
import sys

HEADING = re.compile(r"^## (v\d+(?:\.\d+){1,2}): (\S.*)$", re.M)


def sections(text):
    parts = HEADING.split(text)[1:]
    return [(tag, title.strip(), notes.strip()) for tag, title, notes in zip(parts[::3], parts[1::3], parts[2::3])]


def check(text):
    found = sections(text)
    if not found or len(found) != len(re.findall(r"^## ", text, re.M)):
        sys.exit("error: every heading in CHANGELOG.md must look like '## v1.2.3: Title'")
    numbers = [tuple(map(int, tag[1:].split("."))) for tag, _, _ in found]
    if numbers != sorted(set(numbers), reverse=True):
        sys.exit("error: versions in CHANGELOG.md must be newest first, without repeats")
    for tag, title, notes in found:
        if not notes or len(title) > 70:
            sys.exit(f"error: {tag} needs notes and a title of at most 70 characters")
    return found


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in ("title", "notes", "check", "version"):
        sys.exit(__doc__)
    found = check((pathlib.Path(__file__).parent.parent / "CHANGELOG.md").read_text())
    if sys.argv[1] == "check":
        return print(f"Release notes OK: newest is {found[0][0]}: {found[0][1]}")
    if sys.argv[1] == "version":
        return print(found[0][0])
    tag = sys.argv[2].lower()  # "V1.2.0" is an easy slip
    _, title, notes = next((s for s in found if s[0] == tag), found[0])
    if sys.argv[1] == "title":
        return print(f"{tag}: {title}")
    print(f"""{notes}

**Install:** download **SermonRecord.dmg** below, open it, and drag SermonRecord onto Applications. Then double-click **Allow SermonRecord to Open**. Needs macOS 14 or later, on Apple Silicon or Intel. The Companion modules and their readmes are on the disk image too.""")


main()
