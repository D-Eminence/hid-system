"""Writes the image digests that the production release index records as live.

Read-only. Reads production/current.json from the release bucket with the
release scripts' own Store (which refuses an object that is not versioned and
encrypted with the release KMS key) and validate_index, so the digests are the
ones the last verified deployment compared against the running ECS services.
Needs only the existing release-read role: s3:GetObject on
production/current.json and kms:Decrypt through S3.
"""
import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from production_deployment_core import (AWS, COMPONENTS, INDEX_KEY, ReleaseError, Store,  # noqa: E402
                                        atomic_json, validate_index)

# What an operator needs to do for each refusal, in words; the codes are the release scripts' own.
HINTS = {
    "STAGING_RELEASE_BUCKET_REQUIRED": "RELEASE_BUCKET must be hid-staging-releases-659225405023-eu-west-1",
    "STAGING_RELEASE_KEY_REQUIRED": "set the repository variable RELEASE_KMS_KEY_ARN to the release KMS key ARN",
    "AWS_AccessDenied": "the release-read role needs s3:GetObject on production/current.json in the release "
                        "bucket and kms:Decrypt on the release key through S3",
    "AWS_NoSuchKey": "production/current.json does not exist: no verified production release is recorded",
    "WRONG_AWS_ACCOUNT": "the assumed role is not in account 659225405023",
    "ENCRYPTED_VERSIONED_STORAGE_REQUIRED": "the index is not versioned and encrypted with RELEASE_KMS_KEY_ARN",
}


def targets(index, version_id):
    """The images to rescan: the twelve services and the migration task's image."""
    validate_index(index)
    images = [{"component": name, "image_uri": index["backend"][name]["image_uri"],
               "task_definition": index["backend"][name]["task_definition"],
               "source_commit": index["backend"][name].get("source_commit")} for name in COMPONENTS]
    images.append({"component": "database-migration", "image_uri": index["migration_image_uri"],
                   "task_definition": index["migration_task_definition"], "source_commit": None})
    return {"schema": "hid.daily-image-rescan-targets/v1", "index_key": INDEX_KEY,
            "index_version_id": version_id, "backend_release": index.get("backend_release"), "images": images}


def main(output):
    try:
        aws = AWS()
        aws.account()
        index, meta = Store(aws).read(INDEX_KEY)
        result = targets(index, meta["VersionId"])
    except ReleaseError as error:
        code = str(error)
        hint = HINTS.get(code, "see the release error code")
        print(f"::error title=Live production digests not resolved::{code}: {hint}")
        return 1
    atomic_json(output, result)
    for row in result["images"]:
        print(row["component"], row["image_uri"].split("@")[1])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
