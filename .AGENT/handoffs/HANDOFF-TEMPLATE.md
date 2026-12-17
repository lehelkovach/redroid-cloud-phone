# Handoff — <task>: <short title>

Use this when work must pass to another session before its change note can record the
result. Copy it to `.AGENT/handoffs/<task>.md` (`<task>` is the issue number or a short
slug), commit it on the task's branch, and name that branch in the issue or in your
message to the next person. A handoff on an unmerged branch is not visible from the main
branch; find open ones with `python3 .AGENT/scripts/check.py --handoffs` or
`git log --all --stat -- .AGENT/handoffs`. Never edit this template in place.

- **Date / agent:**
- **Issue or task:** the issue, or "none: the branch is the task record"
- **Branch:**
- **Goal and acceptance criteria:**
- **Completed:**
- **In progress:**
- **Failing tests, if any:** name each one and why it fails.
- **How to verify:** exact commands and expected result.
- **Risks or blockers:**
- **Next action:**

Record secret names only, never values. When the work is finished and its change note
records the result, remove this file in a commit on its branch. That is not deleting data:
the file stays in the branch history. With no issue or pull request, the change note and
the branch history are the record.
