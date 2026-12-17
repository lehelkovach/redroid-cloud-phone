#!/usr/bin/env python3
"""Assemble `.AGENT/changes/` notes into one release entry.

Prints the entry by default. With --write, adds it to the top of the changelog and moves
the assembled notes to `.AGENT/changes/archive/<version>/`. Standard library only.
"""

from __future__ import annotations

import argparse
import datetime
import re
import sys
from pathlib import Path


CHANGES = Path(".AGENT/changes")
SKIP = {"README.md", "CHANGE-TEMPLATE.md"}
REQUIRED_FIELDS = ("What changed", "Why", "Verified by", "User or operator action")
FIELD = re.compile(r"^\s*[-*]\s+\*\*(?P<name>[^*]+?):\*\*\s*(?P<value>.*)$")


def parse_note(path: Path) -> tuple[str, dict[str, str]]:
    title = ""
    fields: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith("# ") and not title:
            title = line[2:].strip()
            continue
        match = FIELD.match(line)
        if match:
            fields[match.group("name").strip()] = match.group("value").strip()
    return title or path.stem, fields


def is_filled(value: str | None) -> bool:
    return (
        bool(value)
        and not re.fullmatch(r"<[^>]*>", value or "")
        and "[fill:" not in (value or "")
    )


def note_paths(root: Path) -> list[Path]:
    directory = root / CHANGES
    if not directory.is_dir():
        return []
    return sorted(p for p in directory.glob("*.md") if p.name not in SKIP)


def missing_fields(fields: dict[str, str]) -> list[str]:
    return [name for name in REQUIRED_FIELDS if not is_filled(fields.get(name))]


def build_entry(version: str, date: str, notes: list[tuple[str, dict[str, str]]]) -> str:
    lines = [f"## {version} — {date}", ""]
    actions = [
        (title, fields["User or operator action"])
        for title, fields in notes
        if fields["User or operator action"].strip().rstrip(".").lower() != "none"
    ]
    if actions:
        lines += ["### Action required", ""]
        lines += [f"- **{title}:** {action}" for title, action in actions]
        lines.append("")
    def bullet(title: str, fields: dict[str, str]) -> str:
        return (f"- **{title}.** {fields['What changed']} Why: {fields['Why']} "
                f"Verified by: {fields['Verified by']}")

    def internal(fields: dict[str, str]) -> bool:
        return fields.get("Visible to users", "").strip().rstrip(".").lower() == "no"

    visible = [bullet(t, f) for t, f in notes if not internal(f)]
    hidden = [bullet(t, f) for t, f in notes if internal(f)]
    if visible:
        lines += ["### Changes", ""] + visible + [""]
    if hidden:
        lines += ["### Internal (not visible to users)", ""] + hidden + [""]
    return "\n".join(lines).rstrip("\n") + "\n"


def insert_entry(changelog: Path, entry: str) -> None:
    if not changelog.exists():
        changelog.write_text(f"# Changelog\n\n{entry}", encoding="utf-8")
        return
    content = changelog.read_text(encoding="utf-8")
    lines = content.splitlines(keepends=True)
    if lines and lines[0].startswith("# "):
        index = 1
        while index < len(lines) and not lines[index].strip():
            index += 1
        head = lines[0] + "\n"
        rest = "".join(lines[index:])
        changelog.write_text(head + entry + ("\n" + rest if rest else ""), encoding="utf-8")
    else:
        changelog.write_text(entry + "\n" + content, encoding="utf-8")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--root", type=Path, default=Path("."), help="repository root")
    parser.add_argument("--version", help="release version or name, e.g. 1.4.0")
    parser.add_argument("--date", default=datetime.date.today().isoformat(),
                        help="release date (default: today)")
    parser.add_argument("--changelog", default="CHANGELOG.md",
                        help="changelog path relative to the root (default: CHANGELOG.md)")
    parser.add_argument("--write", action="store_true",
                        help="write the changelog and archive the notes; default is print only")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    root = args.root.resolve()
    if args.write and not args.version:
        print("ERROR: --write needs --version")
        return 2

    paths = note_paths(root)
    if not paths:
        print("No change notes to assemble.")
        return 0

    notes: list[tuple[str, dict[str, str]]] = []
    problems: list[str] = []
    for path in paths:
        title, fields = parse_note(path)
        for name in missing_fields(fields):
            problems.append(f"{path.relative_to(root)}: missing or empty field: {name}")
        notes.append((title, fields))
    if problems:
        for problem in problems:
            print(f"FAIL: {problem}")
        print("Nothing written. Complete the notes and run again.")
        return 1

    entry = build_entry(args.version or "Unreleased", args.date, notes)
    print(entry, end="")
    if not args.write:
        print(f"\nDry run: {len(paths)} note(s). Re-run with --write to update "
              f"{args.changelog} and archive the notes.")
        return 0

    archive = root / CHANGES / "archive" / args.version
    clashes = [p.name for p in paths if (archive / p.name).exists()]
    if clashes:
        print(f"ERROR: already archived under {archive}: {', '.join(clashes)}")
        return 1
    insert_entry(root / args.changelog, entry)
    archive.mkdir(parents=True, exist_ok=True)
    for path in paths:
        path.rename(archive / path.name)
    print(f"\nWrote {args.changelog}; moved {len(paths)} note(s) to "
          f"{archive.relative_to(root)}/.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
