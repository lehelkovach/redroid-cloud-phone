#!/usr/bin/env python3
"""MOBILE-READY1: make the go-live of the GApps phone short and mechanical.

What this pins down, offline (no Docker, no `oci`, no real phone):

- the Control API token is generated on the box into a 0600 env file, never
  printed, kept on re-install, migrated from the old env file, and required:
  the Control API refuses to listen beyond loopback without it;
- `verify-redroid-phone.sh` sends the token (and never prints it);
- the systemd Known issues: ADB port, `CONFIG_FILE`, the target's `Wants=`;
- the orchestrator installs as a unit with persistent state and a hibernate
  env file; it generates its own token the same way;
- hibernation: a configurable denylist that only adds to the hard one, idle
  minutes default 10, and OCI auth by instance principal only (no user API
  keys on a box);
- the IAM snippet in docs names exactly the OCI calls hibernate.py makes.
"""

import http.server
import json
import os
import re
import stat
import subprocess
import sys
import tempfile
import threading
import types
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "api"))

from orchestrator import hibernate as hib  # noqa: E402

TOKEN_RE = re.compile(r"^API_TOKEN=([0-9a-f]{64})$", re.M)


def run(cmd, env=None, timeout=30):
    merged = os.environ.copy()
    merged.pop("API_TOKEN", None)
    if env:
        merged.update(env)
    return subprocess.run(cmd, text=True, capture_output=True, env=merged, timeout=timeout)


def ensure(env_file, *extra):
    return run(["bash", str(ROOT / "scripts" / "ensure-api-token.sh"), "--env-file", str(env_file), *extra])


class EnsureApiTokenTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.env = Path(self.dir.name) / "etc" / "control-api.env"

    def test_generates_a_token_0600_and_never_prints_it(self):
        r = ensure(self.env)
        self.assertEqual(r.returncode, 0, r.stderr)
        text = self.env.read_text()
        m = TOKEN_RE.search(text)
        self.assertIsNotNone(m, "a 64-hex API_TOKEN line")
        self.assertEqual(stat.S_IMODE(self.env.stat().st_mode), 0o600)
        self.assertNotIn(m.group(1), r.stdout + r.stderr)
        self.assertIn("generated", r.stdout)

    def test_keeps_an_existing_token_and_other_lines(self):
        self.env.parent.mkdir(parents=True)
        self.env.write_text("API_HOST=10.0.0.9\nAPI_TOKEN=keepme-0123456789\n")
        os.chmod(self.env, 0o644)
        r = ensure(self.env)
        self.assertEqual(r.returncode, 0, r.stderr)
        text = self.env.read_text()
        self.assertIn("API_TOKEN=keepme-0123456789", text)
        self.assertIn("API_HOST=10.0.0.9", text)
        self.assertEqual(stat.S_IMODE(self.env.stat().st_mode), 0o600, "a loose mode is tightened")
        self.assertIn("kept", r.stdout)
        self.assertNotIn("keepme", r.stdout + r.stderr)

    def test_an_empty_assignment_is_replaced(self):
        self.env.parent.mkdir(parents=True)
        self.env.write_text("API_TOKEN=\nLOG_LEVEL=INFO\n")
        r = ensure(self.env)
        self.assertEqual(r.returncode, 0, r.stderr)
        text = self.env.read_text()
        self.assertEqual(len(re.findall(r"^API_TOKEN=", text, re.M)), 1)
        self.assertIsNotNone(TOKEN_RE.search(text))
        self.assertIn("LOG_LEVEL=INFO", text)

    def test_idempotent(self):
        ensure(self.env)
        first = self.env.read_text()
        ensure(self.env)
        self.assertEqual(self.env.read_text(), first)

    def test_migrates_the_live_token_instead_of_rotating_it(self):
        old = Path(self.dir.name) / "default"
        old.write_text('REDROID_NAME="redroid"\nAPI_TOKEN="live-token-abc"\n')
        r = ensure(self.env, "--migrate-from", str(old))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("API_TOKEN=live-token-abc", self.env.read_text())
        self.assertIn("migrated", r.stdout)
        self.assertNotIn("live-token-abc", r.stdout + r.stderr)

    def test_other_variable_name(self):
        r = ensure(self.env, "--var", "ORCH_API_TOKEN")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertRegex(self.env.read_text(), r"(?m)^ORCH_API_TOKEN=[0-9a-f]{64}$")

    def test_dry_run_writes_nothing(self):
        r = ensure(self.env, "--dry-run")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(self.env.exists())


class InstallerContractTests(unittest.TestCase):
    def test_redroid_installer_sets_and_requires_the_token(self):
        text = (ROOT / "scripts" / "install-redroid-cloud-phone.sh").read_text()
        self.assertIn("ensure-api-token.sh", text)
        self.assertIn("/etc/cloud-phone/control-api.env", text)
        self.assertIn("--migrate-from /etc/default/redroid-cloud-phone", text)
        # The ADB port the installer was given reaches the Control API.
        self.assertIn('ADB_CONNECT="127.0.0.1:$ADB_PORT"', text)
        self.assertIn("ensure-api-token.sh", text.split("cat > /etc/default/redroid-cloud-phone")[0],
                      "the old file's token is migrated before that file is rewritten")

    def test_redroid_installer_dry_run_says_where_the_token_lives(self):
        r = run(["bash", str(ROOT / "scripts" / "install-redroid-cloud-phone.sh"), "--dry-run", "--adb-port", "5556"])
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("api_token: /etc/cloud-phone/control-api.env (0600, generated on the host, never printed)", r.stdout)
        self.assertIn("adb_connect: 127.0.0.1:5556", r.stdout)
        self.assertIn("api_host: 0.0.0.0", r.stdout)

    def test_redroid_installer_api_host_option(self):
        r = run(["bash", str(ROOT / "scripts" / "install-redroid-cloud-phone.sh"), "--dry-run", "--api-host", "10.0.0.7"])
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("api_host: 10.0.0.7", r.stdout)

    def test_cuttlefish_installer_sets_the_token_too(self):
        text = (ROOT / "scripts" / "install-cuttlefish-cloud-phone.sh").read_text()
        self.assertIn("ensure-api-token.sh", text)
        unit = (ROOT / "systemd" / "control-api.service").read_text()
        self.assertIn("EnvironmentFile=-/etc/cloud-phone/control-api.env", unit)

    def test_orchestrator_installer_dry_run(self):
        r = run(["bash", str(ROOT / "scripts" / "install-orchestrator.sh"), "--dry-run"])
        self.assertEqual(r.returncode, 0, r.stderr)
        out = r.stdout
        self.assertIn("/etc/cloud-phone/orchestrator.env (0600", out)
        self.assertIn("ORCH_API_TOKEN", out)
        self.assertIn("/etc/cloud-phone/hibernate.env", out)
        self.assertIn("ORCH_STATE_DB=/var/lib/cloud-phone-orchestrator/state.sqlite3", out)
        self.assertIn("enable: no", out, "nothing starts unless --enable")
        r2 = run(["bash", str(ROOT / "scripts" / "install-orchestrator.sh"), "--dry-run", "--enable"])
        self.assertIn("enable: yes", r2.stdout)

    def test_orchestrator_installer_text(self):
        text = (ROOT / "scripts" / "install-orchestrator.sh").read_text()
        self.assertIn('ensure-api-token.sh" --env-file "$ORCH_ENV" --var ORCH_API_TOKEN', text)
        self.assertIn("useradd --system", text)
        self.assertIn("cloud-phone-orchestrator.service", text)
        self.assertIn("hibernate.env.example", text)
        self.assertNotRegex(text, r"oci setup|api_key|\.oci/config", "no user API keys on the box")

    def test_hibernate_env_template_is_off_by_default(self):
        text = (ROOT / "config" / "hibernate.env.example").read_text()
        self.assertRegex(text, r"(?m)^ORCH_HIBERNATE_ALLOWLIST=$", "empty allowlist = off")
        self.assertIn("HIBERNATE_IDLE_MIN=10", text)
        self.assertRegex(text, r"(?m)^ORCH_HIBERNATE_OCI_AUTH=instance_principal$")
        self.assertIn("ORCH_HIBERNATE_DENYLIST", text)


class SystemdKnownIssueTests(unittest.TestCase):
    def unit(self, name):
        return (ROOT / "systemd" / name).read_text()

    def test_target_wants_the_redroid_control_api(self):
        t = self.unit("redroid-cloud-phone.target")
        self.assertRegex(t, r"(?m)^Wants=control-api-redroid\.service$")
        self.assertNotRegex(t, r"(?m)^Wants=.*\bcontrol-api\.service")

    def test_control_api_reads_config_file_and_the_token_file(self):
        u = self.unit("control-api-redroid.service")
        self.assertIn("Environment=CONFIG_FILE=/etc/cloud-phone/config.json", u)
        self.assertNotIn("CLOUD_PHONE_CONFIG", u)
        self.assertIn("EnvironmentFile=-/etc/cloud-phone/control-api.env", u)
        # The token file comes after the defaults file, so it wins.
        self.assertLess(u.index("EnvironmentFile=-/etc/default/redroid-cloud-phone"),
                        u.index("EnvironmentFile=-/etc/cloud-phone/control-api.env"))
        self.assertNotRegex(u, r"API_TOKEN=\S")

    def test_control_api_connects_to_the_configured_adb_port(self):
        u = self.unit("control-api-redroid.service")
        pre = [line for line in u.splitlines() if line.startswith("ExecStartPre=")]
        self.assertTrue(pre)
        self.assertTrue(all("adb connect 127.0.0.1:5555" not in line for line in pre), "no hard-coded ADB port")
        self.assertTrue(any("$${ADB_CONNECT" in line for line in pre))
        post = [line for line in u.splitlines() if line.startswith("ExecStartPost=")]
        self.assertTrue(any("$${API_PORT" in line for line in post), "health check follows API_PORT")

    def test_cuttlefish_unit_uses_config_file(self):
        self.assertNotIn("CLOUD_PHONE_CONFIG", self.unit("control-api.service"))

    def test_orchestrator_unit_reads_the_hibernate_file_and_is_instance_principal(self):
        u = self.unit("cloud-phone-orchestrator.service")
        self.assertIn("EnvironmentFile=-/etc/cloud-phone/hibernate.env", u)
        self.assertIn("Environment=ORCH_HIBERNATE_OCI_AUTH=instance_principal", u)
        self.assertIn("StateDirectory=cloud-phone-orchestrator", u)
        self.assertIn("ORCH_STATE_DB=/var/lib/cloud-phone-orchestrator/", u)
        # The hibernate file is read after orchestrator.env. A file can set
        # ORCH_HIBERNATE_OCI_AUTH to something else, but that only turns
        # hibernation off (HibernateConfigTests); it never reaches API keys.
        self.assertLess(u.index("EnvironmentFile=/etc/cloud-phone/orchestrator.env"),
                        u.index("EnvironmentFile=-/etc/cloud-phone/hibernate.env"))


class ControlApiStartupTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        import server as api  # api/server.py
        cls.api = api

    def test_no_token_beyond_loopback_is_refused(self):
        for host in ("0.0.0.0", "10.0.0.5", "::", "203.0.113.4"):
            why = self.api.startup_refusal(host, "", env={})
            self.assertIsNotNone(why, host)
            self.assertIn("API_TOKEN", why)

    def test_token_or_loopback_starts(self):
        self.assertIsNone(self.api.startup_refusal("0.0.0.0", "tok", env={}))
        self.assertIsNone(self.api.startup_refusal("127.0.0.1", "", env={}))
        self.assertIsNone(self.api.startup_refusal("::1", "", env={}))

    def test_explicit_opt_out_for_a_lab(self):
        self.assertIsNone(self.api.startup_refusal("0.0.0.0", "", env={"API_ALLOW_NO_TOKEN": "1"}))

    def test_config_file_name(self):
        self.assertEqual(self.api.config_file_path({"CONFIG_FILE": "/a.json"}), "/a.json")
        self.assertEqual(self.api.config_file_path({"CLOUD_PHONE_CONFIG": "/b.json"}), "/b.json")
        self.assertEqual(self.api.config_file_path({}), "/etc/cloud-phone/config.json")


class _FakePhone(http.server.BaseHTTPRequestHandler):
    token = "s3cret-token-xyz"
    seen = []

    def log_message(self, *a):
        pass

    def _send(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        auth = self.headers.get("Authorization", "")
        type(self).seen.append((self.path, auth))
        ok = auth == f"Bearer {self.token}"
        if self.path == "/health":
            self._send(200, {"status": "healthy" if ok else "unauthorized",
                             "auth": {"required": True, "presented": bool(auth), "ok": ok},
                             "gapps": {"ready": True}})
        elif self.path == "/status":
            self._send(200 if ok else 401, {"success": ok})
        else:
            self._send(404, {})


class VerifyScriptTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), _FakePhone)
        cls.port = cls.srv.server_address[1]
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()

    def setUp(self):
        _FakePhone.seen = []
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)

    def verify(self, *args, env=None):
        base = {"API_PORT": str(self.port)}
        base.update(env or {})
        return run(["bash", str(ROOT / "scripts" / "verify-redroid-phone.sh"), *args], env=base)

    def test_sends_the_token_from_a_file_and_never_prints_it(self):
        tf = Path(self.dir.name) / "control-api.env"
        tf.write_text(f"API_TOKEN={_FakePhone.token}\n")
        r = self.verify("--vm", "127.0.0.1", "--token-file", str(tf))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("PASS", r.stdout)
        self.assertIn(("/status", f"Bearer {_FakePhone.token}"), _FakePhone.seen)
        self.assertNotIn(_FakePhone.token, r.stdout + r.stderr)

    def test_token_from_the_environment(self):
        r = self.verify("--vm", "127.0.0.1", env={"API_TOKEN": _FakePhone.token})
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_local_reads_the_box_token_file(self):
        tf = Path(self.dir.name) / "control-api.env"
        tf.write_text(f'API_TOKEN="{_FakePhone.token}"\n')
        r = self.verify("--local", env={"CONTROL_API_ENV_FILE": str(tf)})
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_no_or_wrong_token_fails_and_says_so(self):
        r = self.verify("--vm", "127.0.0.1", env={"CONTROL_API_ENV_FILE": "/nonexistent"})
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("token", (r.stdout + r.stderr).lower())
        r = self.verify("--vm", "127.0.0.1", env={"API_TOKEN": "wrong"})
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("rejected", (r.stdout + r.stderr).lower())
        self.assertNotIn("wrong", r.stdout.replace("rejected", ""))


class FakeOci:
    """Just enough of the `oci` module to see which auth hibernate.py uses."""

    def __init__(self, instance_principal_ok=True):
        self.used = []
        ok = instance_principal_ok
        fake = self

        class Signer:
            region = "us-phoenix-1"

            def __init__(self):
                if not ok:
                    raise RuntimeError("no instance principal here")
                fake.used.append("instance_principal")

        def from_file(**kw):
            fake.used.append("config_file")
            return {}

        self.auth = types.SimpleNamespace(signers=types.SimpleNamespace(InstancePrincipalsSecurityTokenSigner=Signer))
        self.config = types.SimpleNamespace(from_file=from_file)
        self.core = types.SimpleNamespace(ComputeClient=lambda cfg, signer=None: ("client", signer is not None))


class HibernateConfigTests(unittest.TestCase):
    def test_defaults(self):
        cfg = hib.config_from_env({})
        self.assertEqual(cfg["idle_seconds"], 600, "idle minutes default 10")
        self.assertEqual(cfg["oci_auth"], "instance_principal")
        self.assertEqual(cfg["denylist"], [])
        self.assertEqual(cfg["allowlist"], [])

    def test_denylist_only_adds(self):
        cfg = hib.config_from_env({"ORCH_HIBERNATE_DENYLIST": "cloud-phone-agent-6c58, ocid1.instance.oc1.phx.x"})
        self.assertTrue(hib.is_protected("cloud-phone-agent-6c58", None, cfg))
        self.assertTrue(hib.is_protected("CLOUD-PHONE-AGENT-6c58", None, cfg))
        self.assertTrue(hib.is_protected("whatever", "ocid1.instance.oc1.phx.x", cfg))
        self.assertFalse(hib.is_protected("cloud-phone-gapps-a1", None, cfg))
        # The hard list stands whatever the config says.
        for name in ("ksg-main-eb91", "omnistream-1", "cloud-phone-orch-6c58"):
            self.assertTrue(hib.is_protected(name, None, cfg), name)

    def test_a_denylisted_host_is_never_managed(self):
        cfg = hib.config_from_env({"ORCH_HIBERNATE_ALLOWLIST": "cloud-phone-gapps-a1,cloud-phone-agent-6c58",
                                   "ORCH_HIBERNATE_DENYLIST": "cloud-phone-agent-6c58"})
        h = hib.Hibernator(config=cfg, compute=object(), records=lambda: [
            {"id": "r1", "instance_ocid": "ocid1.instance.oc1.phx.a", "name": "cloud-phone-agent-6c58"},
            {"id": "r2", "instance_ocid": "ocid1.instance.oc1.phx.b", "name": "cloud-phone-gapps-a1"},
        ])
        h.config["resolve_every"] = 10 ** 9
        h._resolved_at = 0
        h._clock = lambda: 1.0
        self.assertEqual(h.refresh(), ["ocid1.instance.oc1.phx.b"])

    def test_auth_other_than_instance_principal_turns_hibernation_off(self):
        cfg = hib.config_from_env({"ORCH_HIBERNATE_ALLOWLIST": "cloud-phone-gapps-a1",
                                   "ORCH_HIBERNATE_OCI_AUTH": "config_file"})
        h = hib.Hibernator(config=cfg, compute=object())
        self.assertFalse(h.active)
        snap = h.snapshot()
        self.assertFalse(snap["active"])
        self.assertIn("instance_principal", snap["reason"])

    def test_snapshot_names_the_config(self):
        cfg = hib.config_from_env({"ORCH_HIBERNATE_ALLOWLIST": "cloud-phone-gapps-a1",
                                   "ORCH_HIBERNATE_DENYLIST": "a,b"})
        snap = hib.Hibernator(config=cfg, compute=object()).snapshot()
        self.assertEqual(snap["oci_auth"], "instance_principal")
        self.assertEqual(snap["idle_minutes"], 10)
        self.assertEqual(snap["denylist_entries"], 2)

    def test_compute_client_is_instance_principal_only(self):
        fake = FakeOci()
        sys.modules["oci"] = fake
        self.addCleanup(sys.modules.pop, "oci", None)
        client = hib.default_compute_client({"ORCH_OCI_PROVIDER_AUTH": "config"})
        self.assertEqual(client, ("client", True))
        self.assertEqual(fake.used, ["instance_principal"])

    def test_no_instance_principal_is_an_error_not_a_fallback_to_api_keys(self):
        fake = FakeOci(instance_principal_ok=False)
        sys.modules["oci"] = fake
        self.addCleanup(sys.modules.pop, "oci", None)
        with self.assertRaises(RuntimeError):
            hib.default_compute_client({})
        self.assertNotIn("config_file", fake.used)

    def test_orchestrator_uses_the_hibernate_client_not_the_provider_one(self):
        from orchestrator import server as orch
        calls = []
        orig = hib.default_compute_client
        hib.default_compute_client = lambda env=None: calls.append("hib") or "c"
        self.addCleanup(setattr, hib, "default_compute_client", orig)
        self.assertEqual(orch._hibernate_compute(), "c")
        self.assertEqual(calls, ["hib"])


class IamSnippetTests(unittest.TestCase):
    """The documented least-privilege policy covers exactly what the code calls."""

    def test_doc_names_every_oci_call_hibernate_makes(self):
        code = (ROOT / "orchestrator" / "hibernate.py").read_text()
        calls = set(re.findall(r"self\.compute\(\)\.(\w+)\(", code))
        self.assertEqual(calls, {"get_instance", "list_instances", "instance_action"})
        doc = (ROOT / "docs" / "deploy-oci.md").read_text()
        section = doc.split("### Least-privilege IAM for the waker")[1].split("\n## ")[0]
        for op in ("GetInstance", "ListInstances", "InstanceAction"):
            self.assertIn(op, section)
        self.assertIn("instance.id = '<waker instance OCID>'", section)
        self.assertIn("request.permission = 'INSTANCE_POWER_ACTIONS'", section)
        self.assertIn("target.resource.tag.", section)
        self.assertIn("NOT applied", section)
        self.assertNotRegex(section, r"manage\s+instance", "the waker needs no manage verb")
        self.assertNotRegex(section, r"ocid1\.[a-z]+\.oc1\.[a-z0-9.]*[a-z0-9]{20,}", "no real OCID in docs")


if __name__ == "__main__":
    unittest.main()
