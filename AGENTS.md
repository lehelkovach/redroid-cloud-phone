# Agent Instructions for redroid-cloud-phone

<!-- Length budget: 1000 words, enforced by .AGENT/scripts/check.py. Keep this line. -->

A Redroid (Android in Docker) phone with Google Play (MindTheGapps baked into the image), driven by the Control API (`api/`). Cameras live in cuttlefish-cloud-phone; pools, leases and routing live in oslo-orchestrator (the copy under `orchestrator/` here is frozen until production moves). People: [README.md](README.md). Commands and logs:
[.AGENT/RUNBOOK.md](.AGENT/RUNBOOK.md). Tests and ladder: [CONTRIBUTING.md](CONTRIBUTING.md). Product direction for the whole family:
OSLO's `CLAUDE.md` (osl-oc-agent).

## Layout

- `api/server.py`: Control API (Flask, port 8080). `api/agent_api.py` is legacy and not deployed.
- `orchestrator/server.py`: orchestrator (Flask, port 8090); `procedures.py`, `runtimes.py`, `rules.py`.
- `scripts/`: Bash, all reached through `./cloud-phone <command>`. Shared logging in `scripts/lib/log.sh`.
- `systemd/`, `docker/`, `config/`: what the installers put on hosts.
- `tests/`: unittest suites run by `scripts/run-tests.sh`; fakes in `tests/fixtures/`.

## Before you push (the gate)

```bash
pip install -r api/requirements.txt -r orchestrator/requirements.txt coverage pytest
./cloud-phone test --coverage --fail-under 60
for s in scripts/*.sh scripts/lib/*.sh cloud-phone; do bash -n "$s"; done
```

Offline tests must not call Docker, `oci` or a real phone.

## Start of every job

- Read this file, any more specific `AGENTS.md` below it, the task, and any handoff or
  report that concerns it. Resume from these files, not from memory.
- Check the branch and working tree. Preserve work that is not yours.
- Branches: work on a task branch, merge into `dev`, release `dev` into `main`.

## Authority

May do without asking:

- create branches, commit, push task branches, and open pull requests into `dev`;
- merge into `dev`, and from `dev` into `main`, when the gate below is green on the
  exact commit (the owner's standing order, 2026-12-02);
- run the offline suites and the live read-only checks (`/health`, `/logs`) as often
  as needed.

Always needs the owner's own words (quoted, never inferred from an ambiguous reply):

- sending, posting or publishing anything in the owner's or the organization's name;
- spending money: purchases, paid services, new cloud resources;
- deleting data or rewriting shared history (removing your own finished handoff is not
  deleting data; see Handoff); deleting branches;
- changing production, its configuration, secrets or access;
- creating or resizing OCI instances, or pushing images to a registry;
- signing in to Google accounts on a phone, or Play purchases;
- moving production orchestration off this repository's `orchestrator/` copy.

If unsure, treat an action as the second kind. Record a standing permission here with
its date.

## Definition of done

1. A failing test first, then the change, then that test passing.
2. The full test run (`./cloud-phone test --coverage --fail-under 60`) is green on the exact commit being
   merged. When other branches are open, combine them first on an integration branch
   (not the main branch) and run it there too.
3. The claim in the pull request is what the tests show and nothing more. Say what was
   not verified (live rungs need a host).
4. A measurement is reported with its size and method, never rounded up.

## Logs

- Every new code path logs: Python through `cloudphone_logging` (`configure(name, log_type=LABEL)`),
  shell through `scripts/lib/log.sh` (`log_info`, `log_error`, ...), with a label from
  `docs/logging.md`. Errors log at ERROR with what failed and the next step; routine
  steps at INFO; per-call detail at DEBUG.
- Read logs at runtime, not only in tests: `GET /logs?type=LABEL,LABEL&n=200` on the
  running service, then the systemd journal. Android's own logs stay in `adb logcat`;
  do not re-log them.
- Never log a token, key, stream key or personal data; name a secret only by its
  variable.

## Rules for this repository

- **Orchestrator changes go to oslo-orchestrator, not to `orchestrator/` here.**
  The copy here is kept only until production runs from oslo-orchestrator; fix a
  production bug in both and say so in the change note.
- The Control API (`api/`) is shared with cuttlefish-cloud-phone. A change to a
  route's shape goes to both repositories in the same release train.
- Never commit a GApps zip; scripts download it from `GAPPS_ZIP_URL`.
- Known bugs are listed in [ROADMAP.md](ROADMAP.md); check there before
  "fixing" behaviour that looks wrong.

## Evidence and honesty

- Write each audit, diagnosis, measurement or review to
  `.AGENT/reports/YYYY-MM-DD-<slug>.md` and add it to the index in
  `.AGENT/reports/README.md` in the same change.
- Label illustrative numbers as illustrative. A target is not a result.
- Keep observed facts, inferences and what someone said apart; say which one a
  conclusion rests on.

## Outcome check

Tests guard the code, not the outcome.

- Where it runs: OCI A1 host `cloud-phone-gapps-a1` (Redroid with GApps, verified 2026-10-30)
- What to read there: `GET /health` (look at `gapps.ready`) and `GET /logs?type=API,ADB,RDR,GAP` on the Control API; `docker logs redroid`; Android's own log with `adb logcat`
- How often: after every deploy or image build, and before a lease is handed to OSLO

A user-facing change is done when its effect is seen there, or its note says it was not
checked.

## Handoff

- Add one change note when the change works: copy `.AGENT/changes/CHANGE-TEMPLATE.md` to
  `.AGENT/changes/YYYY-MM-DD-<slug>.md`. Release steps are in `.AGENT/changes/README.md`.
- The task record is the issue or pull request; without a tracker, it is the branch and
  its change note.
- Unfinished work goes in a handoff: copy `.AGENT/handoffs/HANDOFF-TEMPLATE.md` to
  `.AGENT/handoffs/<task>.md`, commit it on the task's branch, and name that branch
  in the issue or your message to the next person. Find open work with
  `python3 .AGENT/scripts/check.py --handoffs`.
- Once the change note records the result, remove the handoff in a commit on its branch.
- A session ends with its work committed and pushed. A branch may end with failing tests
  only if a handoff names the failing test.
- Before finishing, run `python3 .AGENT/scripts/check.py`.

## Safety

Never print or commit secrets or personal data; name a secret only by its variable.
