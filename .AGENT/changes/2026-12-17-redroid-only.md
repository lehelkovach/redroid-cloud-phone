# Redroid only: Cuttlefish moved out, orchestrator frozen here

- **Date:** 2026-12-17
- **What changed:** The Cuttlefish phone, its OBS → RTMP camera ingest scripts, nginx-rtmp config and Cuttlefish systemd units moved to cuttlefish-cloud-phone (with history). `./cloud-phone deploy` and `verify-ingest` now print where they went. Golden-image deploys of a Cuttlefish host check its Control API `/health` instead of calling the moved verifier. The README explains the three repositories; AGENTS.md follows agent-repo-boilerplate 2.1 and sends orchestrator changes to oslo-orchestrator.
- **Why:** The owner asked for one repository per phone image and the orchestrator in its own repository, so OSLO and outside users can find and use each.
- **Verified by:** `tests/test_redroid_only.py` (written first; failed 7/7 before the change); the full gate `./cloud-phone test --coverage --fail-under 60`. Not verified: a live golden deploy.
- **User or operator action:** Camera phones: use cuttlefish-cloud-phone. Production orchestration still runs from `orchestrator/` here until the owner approves the move to oslo-orchestrator.
- **Visible to users:** yes
