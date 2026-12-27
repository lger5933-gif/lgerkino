"""Check a downloaded SideStore package against the current source entry."""
import argparse
import json
import zipfile
from pathlib import Path

from update_sidestore_source import inspect_ipa


def verify(source: dict, ipa: Path, expected_build: str) -> dict:
    with zipfile.ZipFile(ipa) as package:
        bad_member = package.testzip()
        if bad_member is not None:
            raise ValueError(f"Corrupt IPA member: {bad_member}")
    meta = inspect_ipa(ipa)
    if meta["bundleIdentifier"] != "com.lgerkino.app" or meta["buildVersion"] != expected_build:
        raise ValueError(f"Unexpected package: {meta['bundleIdentifier']} build {meta['buildVersion']}")
    apps = [app for app in source["apps"] if app["bundleIdentifier"] == meta["bundleIdentifier"]]
    if len(apps) != 1:
        raise ValueError("Expected one matching Lgerkino entry")
    latest = apps[0]["versions"][0]
    for field in ("version", "buildVersion", "minOSVersion", "size", "sha256"):
        if latest.get(field) != meta[field]:
            raise ValueError(f"Mismatch for {field}: source {latest.get(field)}, file {meta[field]}")
    if apps[0]["appPermissions"]["privacy"] != meta["privacy"]:
        raise ValueError("Privacy declarations differ from the IPA")
    return latest


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("build")
    args = parser.parse_args()
    entry = verify(json.loads(args.source.read_text(encoding="utf-8")), args.ipa, args.build)
    print(entry["version"], entry["size"], entry["sha256"])
