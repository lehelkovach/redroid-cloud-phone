# Change notes

One small file per change, so branches worked on in parallel never edit the same file.
At release the notes are assembled into one changelog entry and moved to `archive/`.

## Rules

- Add the note when the change works, not before: copy `CHANGE-TEMPLATE.md` to
  `YYYY-MM-DD-<slug>.md` (the date of the change and a lower-case, hyphenated slug) in the
  same branch as the change. Unfinished work carries its state in a handoff
  (`.AGENT/handoffs/`), not in a half-filled note.
- Replace every `[fill: ...]` item. Write `none` when no user or operator action is needed.
- Never edit another change's note or a shared changelog to record your change.
- `python3 .AGENT/scripts/check.py` fails when a note is missing a field.

## Release

Assembly happens on a release branch, before the owner tags the release.

1. Any time, to preview the next entry (no version needed, nothing written):
   `python3 .AGENT/scripts/assemble_changes.py`
2. The owner chooses the version. Make a release branch from the main branch and run
   `python3 .AGENT/scripts/assemble_changes.py --version <version> --write`.
   The version is recorded in the new `CHANGELOG.md` heading (or in the file named by
   `--changelog`), and the notes move to `archive/<version>/`.
3. Commit `CHANGELOG.md` and the moved notes on that release branch and merge it like any
   other change.
4. The owner tags the merge commit with the same version, then the outcome check in
   `AGENTS.md` is done where the product runs.

Notes marked `Visible to users: no` are listed under "Internal" in the entry.
