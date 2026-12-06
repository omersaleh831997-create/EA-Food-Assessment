"""Image promotion behavior without accessing Docker, ECR, or AWS credentials."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "publish.sh"
SHA = "a" * 40
DIGEST = "sha256:" + "b" * 64
FAKE_CLI = r'''#!/usr/bin/env python3
import fcntl, json, os, sys
from pathlib import Path
path = Path(os.environ["FAKE_STATE"])
args = sys.argv[1:]
tool = Path(sys.argv[0]).name
if tool == "docker" and args[0] == "login":
    # Drain the pipe before locking: the AWS producer also needs the state lock.
    sys.stdin.read()
# Serialize the entire read/modify/write cycle across concurrent mock processes.
lock = path.with_suffix(".lock").open("a")
fcntl.flock(lock, fcntl.LOCK_EX)
state = json.loads(path.read_text())
mode = os.environ.get("FAKE_MODE", "success")
state["calls"].append([tool, *args])
status = 0
if tool == "docker":
    if args[0] == "login":
        pass
    elif args[0] == "tag":
        state["tags"][args[2]] = args[1].split("@", 1)[1] if "@" in args[1] else "sha256:" + "b" * 64
    elif args[0] == "push":
        repository = args[1].split("/", 1)[1].rsplit(":", 1)[0]
        state["images"][repository] = "sha256:" + "c" * 64 if mode == "digest_changed" else state["tags"][args[1]]
    elif args[0] != "pull":
        raise SystemExit("Unexpected Docker operation: " + repr(args))
elif args[:2] == ["sts", "get-caller-identity"]:
    print("123456789012")
elif args[:2] == ["ecr", "get-login-password"]:
    print("fake-ephemeral-login-for-unit-test")
elif args[:2] == ["ecr", "describe-images"]:
    repository = args[args.index("--repository-name") + 1]
    if mode == "access_denied":
        print("AccessDeniedException: test rejection", file=sys.stderr)
        status = 254
    elif repository not in state["images"]:
        print("ImageNotFoundException: test image absent", file=sys.stderr)
        status = 254
    else:
        print(state["images"][repository])
else:
    raise SystemExit("Unexpected AWS operation: " + repr(args))
path.write_text(json.dumps(state))
lock.close()
sys.exit(status)
'''


class PublishTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.work = Path(self.temp.name)
        self.state = self.work / "state.json"
        self.state.write_text(json.dumps({"calls": [], "images": {}, "tags": {}}))
        for name in ["aws", "docker"]:
            path = self.work / name
            path.write_text(FAKE_CLI)
            path.chmod(0o755)
        self.manifest = self.work / "release.json"
        self.manifest.write_text(json.dumps({
            "verified": True, "environment": "staging", "sha": SHA,
            "images": {"orders-api": DIGEST, "notify-svc": DIGEST},
        }))

    def publish(self, environment="production", mode="success"):
        return subprocess.run([str(SCRIPT), environment, SHA, str(self.manifest)],
                              env={**os.environ, "PATH": str(self.work) + ":" + os.environ["PATH"],
                                   "FAKE_STATE": str(self.state), "FAKE_MODE": mode,
                                   "AWS_REGION": "us-east-1"},
                              cwd=self.work, capture_output=True, text=True)

    def calls(self, *prefix):
        return [c for c in json.loads(self.state.read_text())["calls"]
                if c[:len(prefix)] == list(prefix)]

    def set_images(self, environment, digest=DIGEST):
        state = json.loads(self.state.read_text())
        state["images"] = {f"ea-food-{environment}/{service}": digest
                           for service in ["orders-api", "notify-svc"]}
        self.state.write_text(json.dumps(state))

    def test_staging_publishes_both_images(self):
        result = self.publish("staging")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(self.calls("docker", "push")), 2)

    def test_staging_retry_does_not_overwrite_tags(self):
        self.set_images("staging")
        result = self.publish("staging")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls("docker", "push"), [])

    def test_production_copies_exact_staging_digests_without_build(self):
        result = self.publish()
        self.assertEqual(result.returncode, 0, result.stderr)
        pulls = self.calls("docker", "pull")
        self.assertEqual(len(pulls), 2)
        self.assertTrue(all(c[-1].endswith("@" + DIGEST) for c in pulls))
        self.assertEqual(self.calls("docker", "build"), [])
        self.assertEqual(len(self.calls("docker", "push")), 2)

    def test_existing_production_digest_mismatch_is_failure(self):
        self.set_images("production", "sha256:" + "c" * 64)
        result = self.publish()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.calls("docker", "push"), [])

    def test_unverified_manifest_cannot_authenticate(self):
        manifest = json.loads(self.manifest.read_text())
        manifest["verified"] = False
        self.manifest.write_text(json.dumps(manifest))
        self.assertNotEqual(self.publish().returncode, 0)
        self.assertEqual(self.calls(), [])

    def test_invalid_second_digest_cannot_partially_publish(self):
        manifest = json.loads(self.manifest.read_text())
        manifest["images"]["notify-svc"] = "sha256:invalid"
        self.manifest.write_text(json.dumps(manifest))
        self.assertNotEqual(self.publish().returncode, 0)
        self.assertEqual(self.calls(), [])

    def test_access_error_is_not_treated_as_missing_image(self):
        result = self.publish(mode="access_denied")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("AccessDeniedException", result.stderr)
        self.assertEqual(self.calls("docker", "push"), [])

    def test_digest_mismatch_after_push_is_failure(self):
        result = self.publish(mode="digest_changed")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("differs", result.stderr)
