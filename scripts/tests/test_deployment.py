"""Behavioral tests with a fake AWS CLI; these never contact AWS."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]
FAKE_AWS = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
args = sys.argv[1:]
state_path = Path(os.environ["FAKE_STATE"])
state = json.loads(state_path.read_text())
mode = os.environ.get("FAKE_MODE", "success")
cluster = "ea-food-" + os.environ.get("FAKE_ENVIRONMENT", "staging")
services = ["orders-api", "notify-svc"]
def option(name):
    return args[args.index(name) + 1]
def arn(service, revision):
    return f"arn:aws:ecs:us-east-1:123456789012:task-definition/{cluster}-{service}:{revision}"
def emit(value):
    print(json.dumps(value) if not isinstance(value, str) else value)
state["calls"].append(args)
command = args[:2]
if command == ["ssm", "get-parameter"]:
    emit(json.dumps({"cluster": cluster, "base_url": "https://mock.invalid", "task_count": 0 if mode == "invalid_count" else (2 if cluster.endswith("production") else 1),
         "templates": {s: arn(s, 1) for s in services}}))
elif command == ["sts", "get-caller-identity"]:
    emit("123456789012")
elif command == ["ecr", "describe-images"]:
    emit("sha256:" + "b" * 64)
elif command == ["ecs", "describe-services"]:
    service = option("--services").replace(cluster + "-", "")
    revision = state[service]
    if mode == "circuit_rollback" and revision == 2:
        revision = 1
    emit({"failures": [{"reason": "MISSING"}] if mode == "describe_service_fail" else [], "services": [{"taskDefinition": arn(service, revision),
          "desiredCount": state.get("desired", 1), "runningCount": state.get("desired", 1), "pendingCount": 0,
          "networkConfiguration": {"awsvpcConfiguration": {"subnets": ["subnet-mock"], "securityGroups": ["sg-mock"], "assignPublicIp": "DISABLED"}},
          "deployments": [{"taskDefinition": arn(service, revision), "rolloutState": "COMPLETED"}]}]})
elif command == ["ecs", "describe-task-definition"]:
    task = option("--task-definition")
    service = "orders-api" if "orders-api" in task else "notify-svc"
    emit({"family": cluster + "-" + service, "status": "ACTIVE", "containerDefinitions": [{"name": service, "image": "mock:" + "a" * 40}],
          "networkMode": "awsvpc", "requiresCompatibilities": ["FARGATE"], "cpu": "256", "memory": "512"})
elif command == ["ecs", "register-task-definition"]:
    definition = json.loads(Path(option("--cli-input-json")[7:]).read_text())
    service = definition["containerDefinitions"][0]["name"]
    emit(arn(service, 2))
elif command == ["ecs", "run-task"]:
    emit({"failures": [{"reason": "CAPACITY"}], "tasks": []} if mode == "run_task_fail" else
         {"failures": [], "tasks": [{"taskArn": "arn:mock:migration"}]})
elif command == ["ecs", "describe-tasks"]:
    emit({"failures": [], "tasks": [{"containers": [{"name": "orders-api", "exitCode": None if mode == "missing_exit_code" else (1 if mode == "migration_fail" else 0)}]}]})
elif command == ["ecs", "update-service"]:
    service = option("--service").replace(cluster + "-", "")
    state[service] = int(option("--task-definition").rsplit(":", 1)[1])
    state["desired"] = int(option("--desired-count"))
    emit({})
elif command == ["ecs", "wait"]:
    if mode == "wait_fail":
        state_path.write_text(json.dumps(state))
        sys.exit(255)
elif command == ["ecs", "stop-task"]:
    emit({})
else:
    raise SystemExit("Unexpected AWS command: " + repr(args))
state_path.write_text(json.dumps(state))
'''
FAKE_CURL = r'''#!/usr/bin/env python3
import json, os, sys
if os.environ.get("FAKE_MODE") == "smoke_fail":
    sys.exit(22)
print(json.dumps({"orders": []} if sys.argv[-1].endswith("/orders") else {"status": "ok"}))
'''


class DeploymentTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.work = Path(self.temp.name)
        self.state = self.work / "state.json"
        self.state.write_text(json.dumps({"orders-api": 1, "notify-svc": 1, "calls": []}))
        for name, source in [("aws", FAKE_AWS), ("curl", FAKE_CURL)]:
            path = self.work / name
            path.write_text(source)
            path.chmod(0o755)
        self.env = {**os.environ, "PATH": str(self.work) + ":" + os.environ["PATH"],
                    "FAKE_STATE": str(self.state), "AWS_REGION": "us-east-1"}

    def run_script(self, name, *args, mode="success", environment="staging"):
        return subprocess.run([str(SCRIPTS / name), environment, *args], cwd=self.work,
                              env={**self.env, "FAKE_MODE": mode, "FAKE_ENVIRONMENT": environment}, capture_output=True, text=True)

    def test_success_and_rollback(self):
        result = self.run_script("deploy.sh", "a" * 40)
        self.assertEqual(result.returncode, 0, result.stderr)
        manifest = json.loads((self.work / "release.json").read_text())
        self.assertTrue(manifest["verified"])
        calls = json.loads(self.state.read_text())["calls"]
        self.assertEqual(sum(c[:2] == ["ecs", "run-task"] for c in calls), 1)
        result = self.run_script("rollback.sh", "release-before.json")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.state.read_text())["orders-api"], 1)

    def test_failed_migration_never_updates_services(self):
        result = self.run_script("deploy.sh", "a" * 40, mode="migration_fail")
        self.assertNotEqual(result.returncode, 0)
        calls = json.loads(self.state.read_text())["calls"]
        self.assertFalse(any(c[:2] == ["ecs", "update-service"] for c in calls))
        self.assertFalse((self.work / "release.json").exists())

    def test_circuit_breaker_is_not_success(self):
        result = self.run_script("deploy.sh", "a" * 40, mode="circuit_rollback")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("possible circuit-breaker rollback", result.stderr)
        self.assertFalse((self.work / "release.json").exists())

    def test_wait_failure_stops_migration(self):
        result = self.run_script("deploy.sh", "a" * 40, mode="wait_fail")
        self.assertNotEqual(result.returncode, 0)
        calls = json.loads(self.state.read_text())["calls"]
        self.assertTrue(any(c[:2] == ["ecs", "stop-task"] for c in calls))

    def test_rollback_failure_is_nonzero(self):
        self.assertEqual(self.run_script("deploy.sh", "a" * 40).returncode, 0)
        result = self.run_script("rollback.sh", "release-before.json", mode="smoke_fail")
        self.assertNotEqual(result.returncode, 0)

    def test_invalid_sha_is_rejected_before_changes(self):
        result = self.run_script("deploy.sh", "latest")
        self.assertNotEqual(result.returncode, 0)
        calls = json.loads(self.state.read_text())["calls"]
        self.assertFalse(any(c[:2] == ["ecs", "register-task-definition"] for c in calls))

    def test_rollback_rejects_wrong_environment(self):
        (self.work / "bad.json").write_text(json.dumps({"environment": "production", "previous": {}}))
        result = self.run_script("rollback.sh", "bad.json")
        self.assertNotEqual(result.returncode, 0)

    def test_failed_retry_removes_old_success_manifest(self):
        self.assertEqual(self.run_script("deploy.sh", "a" * 40).returncode, 0)
        result = self.run_script("deploy.sh", "b" * 40, mode="migration_fail")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.work / "release.json").exists())

    def test_unhealthy_baseline_cannot_be_used_for_rollback(self):
        result = self.run_script("deploy.sh", "a" * 40, mode="smoke_fail")
        self.assertNotEqual(result.returncode, 0)
        manifest = json.loads((self.work / "release-before.json").read_text())
        self.assertFalse(manifest["baseline_verified"])
        self.assertNotEqual(self.run_script("rollback.sh", "release-before.json").returncode, 0)
        calls = json.loads(self.state.read_text())["calls"]
        self.assertFalse(any(c[:2] == ["ecs", "update-service"] for c in calls))

    def test_bootstrap_has_no_rollback_baseline(self):
        state = json.loads(self.state.read_text())
        state["desired"] = 0
        self.state.write_text(json.dumps(state))
        result = self.run_script("deploy.sh", "a" * 40)
        self.assertEqual(result.returncode, 0, result.stderr)
        manifest = json.loads((self.work / "release.json").read_text())
        self.assertEqual(manifest["previous"], {})
        self.assertFalse(manifest["baseline_verified"])
        self.assertTrue(manifest["verified"])
        self.assertNotEqual(self.run_script("rollback.sh", "release-before.json").returncode, 0)

    def test_production_uses_locked_migration_without_sample_data(self):
        result = self.run_script("deploy.sh", "a" * 40, environment="production")
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = json.loads(self.state.read_text())["calls"]
        task = next(c for c in calls if c[:2] == ["ecs", "run-task"])
        overrides = json.loads(task[task.index("--overrides") + 1])
        self.assertEqual(overrides["containerOverrides"][0]["command"],
                         ["python", "manage.py", "migrate_release"])
        self.assertEqual(json.loads(self.state.read_text())["desired"], 2)

    def test_migration_start_failure_never_updates_services(self):
        result = self.run_script("deploy.sh", "a" * 40, mode="run_task_fail")
        self.assertNotEqual(result.returncode, 0)
        calls = json.loads(self.state.read_text())["calls"]
        self.assertFalse(any(c[:2] == ["ecs", "update-service"] for c in calls))

    def test_missing_migration_exit_code_is_failure(self):
        result = self.run_script("deploy.sh", "a" * 40, mode="missing_exit_code")
        self.assertNotEqual(result.returncode, 0)
        calls = json.loads(self.state.read_text())["calls"]
        self.assertFalse(any(c[:2] == ["ecs", "update-service"] for c in calls))

    def test_rollback_description_failure_prevents_all_updates(self):
        self.assertEqual(self.run_script("deploy.sh", "a" * 40).returncode, 0)
        state = json.loads(self.state.read_text())
        state["calls"] = []
        self.state.write_text(json.dumps(state))
        result = self.run_script("rollback.sh", "release-before.json", mode="describe_service_fail")
        self.assertNotEqual(result.returncode, 0)
        calls = json.loads(self.state.read_text())["calls"]
        self.assertFalse(any(c[:2] == ["ecs", "update-service"] for c in calls))

    def test_invalid_configured_count_cannot_scale_down_service(self):
        result = self.run_script("deploy.sh", "a" * 40, mode="invalid_count")
        self.assertNotEqual(result.returncode, 0)
        calls = json.loads(self.state.read_text())["calls"]
        self.assertFalse(any(c[:2] == ["ecs", "register-task-definition"] for c in calls))
