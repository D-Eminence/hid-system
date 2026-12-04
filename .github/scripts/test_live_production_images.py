import contextlib
import importlib.util
import io
import json
import pathlib
import sys
import tempfile
import unittest
from unittest.mock import patch

HERE = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("live_production_images", HERE / "live_production_images.py")
live = importlib.util.module_from_spec(spec)
spec.loader.exec_module(live)
c = sys.modules["production_deployment_core"]  # the release core the reader imports

ACCOUNT, REGION = "659225405023", "eu-west-1"
KEY = "arn:aws:kms:eu-west-1:659225405023:key/11111111-1111-1111-1111-111111111111"
BUCKET = "hid-staging-releases-659225405023-eu-west-1"
REVISION = "f" * 40


def image(name, digest="a"):
    repo = "ehr-api" if name == "database-migration" else name
    return ACCOUNT + ".dkr.ecr." + REGION + ".amazonaws.com/staging/hid/" + repo + "@sha256:" + digest * 64


SIDECAR, OLD = image("identity-api", "9"), image("identity-api", "8")
# The shape of infra/terraform/environments/production.tfvars on dev.
TFVARS = ('activate_production_runtime = true\n\n# Keep unchanged token agents independent.\n'
          f'workload_token_agent_image_uri = "{OLD}"\n\nalert_email = "x"\n'
          f'production_workload_token_agent_image_uri = "{SIDECAR}"\n')


def index():
    return {"schema": "hid.production-index/v1", "account": ACCOUNT, "region": REGION,
            "environment": "production", "verified": True, "backend_release": "backend-1-1-" + "d" * 16,
            "backend": {n: {"image_uri": image(n), "config_sha256": "b" * 64, "source_commit": "c" * 40,
                            "task_definition": "arn:aws:ecs:" + REGION + ":" + ACCOUNT
                            + ":task-definition/hid-production-" + n + ":1"} for n in c.COMPONENTS},
            "migration_image_uri": image("database-migration", "e"),
            "migration_task_definition": "arn:aws:ecs:" + REGION + ":" + ACCOUNT
            + ":task-definition/hid-staging-database-migration:1"}


class FakeAWS:
    """Answers the two reads the reader makes; anything else fails the test."""
    def __init__(self, body, meta=None, account=ACCOUNT, error=None):
        self.body, self.account_id, self.error = body, account, error
        self.meta = meta or {"ServerSideEncryption": "aws:kms", "SSEKMSKeyId": KEY, "VersionId": "v7"}
        self.calls = []

    def call(self, service, operation, arguments=None, *, mutation=False, extra=None):
        self.calls.append((service, operation, mutation))
        assert not mutation
        if (service, operation) == ("sts", "get-caller-identity"):
            return {"Account": self.account_id}
        assert (service, operation) == ("s3api", "get-object") and arguments["Key"] == "production/current.json"
        if self.error:
            raise c.ReleaseError(self.error)
        pathlib.Path(extra[0]).write_text(json.dumps(self.body))
        return self.meta

    def account(self):
        c.AWS.account(self)


class LiveImagesTests(unittest.TestCase):
    def run_main(self, aws, tfvars=TFVARS):
        with tempfile.TemporaryDirectory() as folder, patch.object(live, "AWS", lambda: aws), \
                patch.dict("os.environ", {"RELEASE_BUCKET": BUCKET, "RELEASE_KMS_KEY_ARN": KEY}):
            out = pathlib.Path(folder) / "live-images.json"
            pin = pathlib.Path(folder) / "production.tfvars"
            if tfvars is not None:
                pin.write_text(tfvars)
            printed = io.StringIO()
            with contextlib.redirect_stdout(printed):
                code = live.main(str(out), str(pin), REVISION)
            return code, (json.loads(out.read_text()) if out.exists() else None), printed.getvalue()

    def test_every_service_the_migration_image_and_the_pinned_sidecar(self):
        code, result, printed = self.run_main(FakeAWS(index()))
        self.assertEqual(code, 0)
        self.assertEqual(result["index_version_id"], "v7")
        self.assertEqual([r["component"] for r in result["images"]],
                         [*c.COMPONENTS, "database-migration", "workload-token-agent"])
        self.assertTrue(result["images"][-2]["image_uri"].endswith("@sha256:" + "e" * 64))
        sidecar = result["images"][-1]
        # The production pin, not the staging one, and assessed under identity-api's policy.
        self.assertEqual((sidecar["image_uri"], sidecar["assess_as"]), (SIDECAR, "identity-api"))
        self.assertIn("production_workload_token_agent_image_uri", sidecar["pinned_by"])
        self.assertIn(REVISION, sidecar["pinned_by"])
        self.assertTrue(all("@sha256:" in r["image_uri"] for r in result["images"]))
        self.assertNotIn("sha256:", printed)  # digests stay out of the public log

    def test_sidecar_pin_follows_activate_production_runtime(self):
        pin = live.sidecar_target(TFVARS.replace("activate_production_runtime = true",
                                                 "activate_production_runtime = false"), REVISION)
        self.assertEqual(pin["image_uri"], OLD)
        empty = TFVARS.replace(f'production_workload_token_agent_image_uri = "{SIDECAR}"',
                               'production_workload_token_agent_image_uri = ""')
        self.assertIsNone(live.sidecar_target(empty, REVISION))

    def test_unreadable_or_unpinned_sidecar_is_refused_before_any_aws_call(self):
        for tfvars, code_name in ((None, "SIDECAR_PIN_UNREADABLE"),
                                  (TFVARS.replace("activate_production_runtime = true\n", ""), "SIDECAR_PIN_UNREADABLE"),
                                  (TFVARS + f'production_workload_token_agent_image_uri = "{OLD}"\n', "SIDECAR_PIN_UNREADABLE"),
                                  (TFVARS.replace("@sha256:" + "9" * 64, ":latest"), "IMMUTABLE_STAGING_IMAGE_REQUIRED"),
                                  (TFVARS.replace("staging/hid/identity-api@", "staging/hid/ehr-api@"),
                                   "IMMUTABLE_STAGING_IMAGE_REQUIRED")):
            aws = FakeAWS(index())
            code, result, printed = self.run_main(aws, tfvars)
            self.assertEqual((code, result, aws.calls), (1, None, []))
            self.assertIn(code_name, printed)

    def test_only_reads(self):
        aws = FakeAWS(index())
        self.run_main(aws)
        self.assertEqual([call[:2] for call in aws.calls], [("sts", "get-caller-identity"), ("s3api", "get-object")])

    def test_unverified_incomplete_or_tag_only_index_is_refused(self):
        for change in (lambda i: i.update(verified=False), lambda i: i["backend"].pop("gateway"),
                       lambda i: i["backend"]["gateway"].update(image_uri=image("gateway").split("@")[0] + ":latest")):
            value = index()
            change(value)
            code, result, printed = self.run_main(FakeAWS(value))
            self.assertEqual((code, result), (1, None))
            self.assertIn("::error", printed)

    def test_index_under_another_key_or_unversioned_is_refused(self):
        meta = {"ServerSideEncryption": "aws:kms", "SSEKMSKeyId": KEY.replace("1111", "2222"), "VersionId": "v7"}
        code, _, printed = self.run_main(FakeAWS(index(), meta=meta))
        self.assertEqual(code, 1)
        self.assertIn("ENCRYPTED_VERSIONED_STORAGE_REQUIRED", printed)

    def test_missing_permission_names_the_permission(self):
        code, _, printed = self.run_main(FakeAWS(index(), error="AWS_AccessDenied"))
        self.assertEqual(code, 1)
        self.assertIn("s3:GetObject on production/current.json", printed)

    def test_wrong_account_is_refused_before_any_read(self):
        aws = FakeAWS(index(), account="111111111111")
        code, _, printed = self.run_main(aws)
        self.assertEqual(code, 1)
        self.assertEqual(len(aws.calls), 1)
        self.assertIn("WRONG_AWS_ACCOUNT", printed)


if __name__ == "__main__":
    unittest.main()
