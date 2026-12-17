#!/usr/bin/env python3
"""This repository is the Redroid phone only (2026-12-17 split).

The Cuttlefish phone and its OBS/RTMP camera ingest live in
cuttlefish-cloud-phone; pools, leases and routing in oslo-orchestrator. The
`orchestrator/` copy here stays, frozen, until production moves; these tests
make sure the split does not drift back.
"""
import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

MOVED_TO_CUTTLEFISH = [
    "config/nginx-rtmp.conf",
    "docs/cuttlefish-ingest.md",
    "scripts/cuttlefish-phase1-setup.sh",
    "scripts/cuttlefish-phase1-validate.sh",
    "scripts/cuttlefish-rtmp-bridge.sh",
    "scripts/deploy-cuttlefish-oci.sh",
    "scripts/install-cuttlefish-cloud-phone.sh",
    "scripts/test-cuttlefish-rtmp-bridge.sh",
    "scripts/verify-cuttlefish-ingest.sh",
    "systemd/cuttlefish-cloud-phone.target",
    "systemd/cuttlefish-launch.service",
    "systemd/cuttlefish-rtmp-bridge.service",
    "systemd/nginx-rtmp.service",
    "systemd/control-api.service",
]


def run(args):
    return subprocess.run(args, cwd=ROOT, capture_output=True, text=True, timeout=30)


class RedroidOnlyTests(unittest.TestCase):
    def test_cuttlefish_files_have_moved(self):
        present = [p for p in MOVED_TO_CUTTLEFISH if (ROOT / p).exists()]
        self.assertEqual(present, [], "these live in cuttlefish-cloud-phone now")

    def test_cli_has_no_cuttlefish_commands_and_points_at_the_new_repo(self):
        r = run(["bash", str(ROOT / "cloud-phone"), "help"])
        self.assertEqual(r.returncode, 0, r.stderr)
        commands = set(re.findall(r"^  ([a-z][a-z-]+)\s{2,}", r.stdout, re.M))
        for gone in ("deploy", "verify-ingest"):
            self.assertNotIn(gone, commands)
        for kept in ("deploy-redroid", "redroid-up", "gapps-image", "verify-phone", "test"):
            self.assertIn(kept, commands)
        self.assertIn("cuttlefish-cloud-phone", r.stdout)
        self.assertIn("oslo-orchestrator", r.stdout)

    def test_cli_refuses_moved_commands_with_a_pointer(self):
        r = run(["bash", str(ROOT / "cloud-phone"), "verify-ingest"])
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("cuttlefish-cloud-phone", r.stdout + r.stderr)

    def test_golden_deploy_does_not_call_a_missing_cuttlefish_verifier(self):
        text = (ROOT / "scripts" / "deploy-from-golden.sh").read_text()
        self.assertNotIn("verify-cuttlefish-ingest.sh", text)

    def test_readme_explains_the_three_repos(self):
        text = (ROOT / "README.md").read_text()
        for repo in ("cuttlefish-cloud-phone", "oslo-orchestrator"):
            self.assertIn(f"https://github.com/lehelkovach/{repo}", text)

    def test_agents_md_sends_orchestrator_changes_to_the_new_repo(self):
        text = (ROOT / "AGENTS.md").read_text()
        self.assertIn("Orchestrator changes go to oslo-orchestrator", text)

    def test_no_doc_links_to_moved_pages(self):
        bad = []
        for md in ROOT.rglob("*.md"):
            if ".git" in md.parts or ".AGENT" in md.parts:
                continue
            for target in re.findall(r"\]\(([^)#\s]+)", md.read_text()):
                if target.startswith(("http", "mailto")):
                    continue
                if not (md.parent / target).exists():
                    bad.append(f"{md.relative_to(ROOT)} -> {target}")
        self.assertEqual(bad, [])


if __name__ == "__main__":
    unittest.main()
