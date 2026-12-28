"""Writes the image digests running in production that the daily rescan checks.

Read-only. Reads production/current.json from the release bucket with the
release scripts' own Store (which refuses an object that is not versioned and
encrypted with the release KMS key) and validate_index, so the service and
migration digests are the ones the last verified deployment compared against
the running ECS services. Needs only the existing release-read role:
s3:GetObject on production/current.json and kms:Decrypt through S3.

The release index has no field for the workload-token-agent sidecar. The deploy
replaces only each service's own container, so the sidecar keeps the digest that
Terraform pins (production_workload_token_agent_image_uri in
infra/terraform/environments/production.tfvars on dev, from which production is
applied). That pin is read from a checkout of dev and added as one more target.
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from production_deployment_core import (AWS, COMPONENTS, INDEX_KEY, ReleaseError, Store,  # noqa: E402
                                        atomic_json, image, validate_index)

SIDECAR = "workload-token-agent"
TFVARS = "infra/terraform/environments/production.tfvars"

# What an operator needs to do for each refusal, in words; the codes are the release scripts' own.
HINTS = {
    "STAGING_RELEASE_BUCKET_REQUIRED": "RELEASE_BUCKET must be hid-staging-releases-659225405023-eu-west-1",
    "STAGING_RELEASE_KEY_REQUIRED": "set the repository variable RELEASE_KMS_KEY_ARN to the release KMS key ARN",
    "AWS_AccessDenied": "the release-read role needs s3:GetObject on production/current.json in the release "
                        "bucket and kms:Decrypt on the release key through S3",
    "AWS_NoSuchKey": "production/current.json does not exist: no verified production release is recorded",
    "WRONG_AWS_ACCOUNT": "the assumed role is not in account 659225405023",
    "ENCRYPTED_VERSIONED_STORAGE_REQUIRED": "the index is not versioned and encrypted with RELEASE_KMS_KEY_ARN",
    "SIDECAR_PIN_UNREADABLE": "the workload-token-agent pin in " + TFVARS + " on dev could not be read exactly",
    "IMMUTABLE_STAGING_IMAGE_REQUIRED": "an image is not a digest-pinned staging/hid image in account 659225405023",
}


def _assignment(text, name):
    """The one top-level `name = value` in a tfvars file: a quoted string, true or false."""
    found = re.findall(r'^[ \t]*' + name + r'[ \t]*=[ \t]*("[^"\n]*"|true|false)[ \t]*(?:#.*)?$', text, re.M)
    if len(found) != 1:
        raise ReleaseError("SIDECAR_PIN_UNREADABLE")
    return found[0]


def sidecar_target(text, revision):
    """The sidecar image Terraform pins for production, as main.tf chooses it; None when it is the identity-api image."""
    active = _assignment(text, "activate_production_runtime")
    name = "production_workload_token_agent_image_uri" if active == "true" else "workload_token_agent_image_uri"
    uri = _assignment(text, name).strip('"')
    if not uri:
        return None  # Terraform then runs the identity-api service image, which is already a target.
    image("identity-api", uri)
    if not re.fullmatch(r"[a-f0-9]{40}", revision or ""):
        raise ReleaseError("SIDECAR_PIN_UNREADABLE")
    return {"component": SIDECAR, "assess_as": "identity-api", "image_uri": uri, "task_definition": None,
            "source_commit": None, "pinned_by": f"{name} in {TFVARS} on dev at {revision}"}


def targets(index, version_id, sidecar=None):
    """The images to rescan: the twelve services, the migration task's image and the pinned sidecar."""
    validate_index(index)
    images = [{"component": name, "image_uri": index["backend"][name]["image_uri"],
               "task_definition": index["backend"][name]["task_definition"],
               "source_commit": index["backend"][name].get("source_commit")} for name in COMPONENTS]
    images.append({"component": "database-migration", "image_uri": index["migration_image_uri"],
                   "task_definition": index["migration_task_definition"], "source_commit": None})
    if sidecar:
        images.append(sidecar)
    return {"schema": "hid.daily-image-rescan-targets/v1", "index_key": INDEX_KEY,
            "index_version_id": version_id, "backend_release": index.get("backend_release"), "images": images}


def main(output, tfvars, revision):
    try:
        try:
            text = pathlib.Path(tfvars).read_text()
        except OSError:
            raise ReleaseError("SIDECAR_PIN_UNREADABLE") from None
        sidecar = sidecar_target(text, revision)
        aws = AWS()
        aws.account()
        index, meta = Store(aws).read(INDEX_KEY)
        result = targets(index, meta["VersionId"], sidecar)
    except ReleaseError as error:
        code = str(error)
        hint = HINTS.get(code, "see the release error code")
        print(f"::error title=Live production digests not resolved::{code}: {hint}")
        return 1
    atomic_json(output, result)
    # Names only: the digests stay in the encrypted report.
    print("Targets:", ", ".join(row["component"] for row in result["images"]))
    return 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:4]))
