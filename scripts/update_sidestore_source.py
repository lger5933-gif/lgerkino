#!/usr/bin/env python3
"""Generate or update a SideStore / AltStore v2 source JSON (apps.json) from an .ipa archive."""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import plistlib
import zipfile
from pathlib import Path
from typing import Any


APP_DESCRIPTION = (
    "在 iPhone 和 iPad 上浏览片单，查找影视、直播和哔哩哔哩内容，也可以打开自己的云盘媒体。\n\n"
    "• 发现与在看　按地区、年份和类型筛选，收藏想看的作品，从上次进度继续播放。\n"
    "• 播放与字幕　切换线路和分集，导入字幕，按设备和片源选择画质增强与智能补帧。\n"
    "• 离线缓存　按片名或集数查找任务，批量暂停、继续或重试。支持直链和部分未加密的 HLS 点播流。\n"
    "• 音乐　查看同步歌词、调整歌词时间，离线保存可下载的完整曲目。\n\n"
    "部分功能需要自行配置媒体来源或登录相应服务。播放效果取决于设备、网络和媒体格式。"
)


def inspect_ipa(ipa_path: Path) -> dict[str, Any]:
    """Extract bundle metadata, privacy usage descriptions, size, and SHA-256 directly from the IPA."""
    if not ipa_path.is_file():
        raise FileNotFoundError(f"IPA file not found: {ipa_path}")

    size = ipa_path.stat().st_size
    sha256 = hashlib.sha256(ipa_path.read_bytes()).hexdigest()

    info_plist: dict[str, Any] | None = None
    with zipfile.ZipFile(ipa_path, "r") as zf:
        for name in zf.namelist():
            parts = name.split("/")
            if len(parts) == 3 and parts[0] == "Payload" and parts[1].endswith(".app") and parts[2] == "Info.plist":
                info_plist = plistlib.loads(zf.read(name))
                break

    if info_plist is None:
        raise ValueError(f"Could not locate Payload/*.app/Info.plist inside {ipa_path}")

    privacy = {
        key: str(value)
        for key, value in sorted(info_plist.items())
        if key.startswith("NS") and key.endswith("UsageDescription") and isinstance(value, str)
    }

    return {
        "name": str(info_plist.get("CFBundleDisplayName") or info_plist.get("CFBundleName") or "Lgerkino"),
        "bundleIdentifier": str(info_plist.get("CFBundleIdentifier") or "com.lgerkino.app"),
        "version": str(info_plist.get("CFBundleShortVersionString") or "1.0.0"),
        "buildVersion": str(info_plist.get("CFBundleVersion") or "1"),
        "minOSVersion": str(info_plist.get("MinimumOSVersion") or "16.0"),
        "size": size,
        "sha256": sha256,
        "privacy": privacy,
    }


def load_existing_versions(existing_path: Path | None, bundle_id: str) -> list[dict[str, Any]]:
    if not existing_path or not existing_path.is_file():
        return []
    try:
        data = json.loads(existing_path.read_text(encoding="utf-8"))
        for app in data.get("apps", []):
            if app.get("bundleIdentifier") == bundle_id:
                versions = app.get("versions", [])
                if isinstance(versions, list):
                    return [v for v in versions if isinstance(v, dict)]
    except Exception:
        return []
    return []


def build_source_json(
    meta: dict[str, Any],
    download_url: str,
    icon_url: str,
    website: str,
    release_notes: str,
    existing_versions: list[dict[str, Any]],
    max_versions: int,
    release_date: str | None = None,
) -> dict[str, Any]:
    now_iso = release_date or dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    new_entry: dict[str, Any] = {
        "version": meta["version"],
        "buildVersion": meta["buildVersion"],
        "date": now_iso,
        "localizedDescription": release_notes.strip() or f"Lgerkino v{meta['version']} (Build {meta['buildVersion']})",
        "downloadURL": download_url,
        "size": meta["size"],
        "sha256": meta["sha256"],
        "minOSVersion": meta["minOSVersion"],
    }

    deduped = [
        v
        for v in existing_versions
        if not (
            str(v.get("version")) == new_entry["version"]
            and str(v.get("buildVersion", "")) == new_entry["buildVersion"]
        )
    ]
    versions = [new_entry] + deduped
    if max_versions > 0:
        versions = versions[:max_versions]

    return {
        "name": "Lgerkino 自用影院源",
        "identifier": "com.lgerkino.sidestore.source",
        "subtitle": "Lgerkino iOS / iPadOS 原生聚合影院自动发布源",
        "description": (
            "由 GitHub Actions 自动构建并同步发布的 Lgerkino 软件源。"
            "在 iPhone 或 iPad 的 SideStore 中添加软件源，即可查看版本并安装更新。"
        ),
        "iconURL": icon_url,
        "website": website,
        "tintColor": "#FF4D88",
        "featuredApps": [meta["bundleIdentifier"]],
        "apps": [
            {
                "name": meta["name"],
                "bundleIdentifier": meta["bundleIdentifier"],
                "developerName": "Lgerkino",
                "subtitle": "影视、直播与音乐 · iPhone 和 iPad",
                "localizedDescription": APP_DESCRIPTION,
                "iconURL": icon_url,
                "tintColor": "#FF4D88",
                "category": "entertainment",
                "screenshotURLs": [],
                "versions": versions,
                "appPermissions": {
                    "entitlements": [],
                    "privacy": meta["privacy"],
                },
            }
        ],
        "news": [],
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Update SideStore/AltStore v2 apps.json from an IPA.")
    parser.add_argument("--ipa", required=True, help="Path to the .ipa file")
    parser.add_argument("--download-url", required=True, help="Direct HTTPS download URL for the .ipa")
    parser.add_argument("--icon-url", required=True, help="Direct HTTPS URL for app/source icon.png")
    parser.add_argument("--website", default="https://github.com/lger5933-gif/lgerkino-releases", help="Source website URL")
    parser.add_argument("--output", required=True, help="Output path for apps.json")
    parser.add_argument("--existing", default="", help="Optional existing apps.json to preserve version history")
    parser.add_argument("--release-notes", default="", help="Changelog text for this release")
    parser.add_argument("--release-date", default="", help="Optional ISO-8601 UTC timestamp")
    parser.add_argument("--max-versions", type=int, default=15, help="Maximum historical versions to retain")
    args = parser.parse_args()

    ipa_path = Path(args.ipa)
    meta = inspect_ipa(ipa_path)
    existing_path = Path(args.existing) if args.existing else None
    existing_versions = load_existing_versions(existing_path, meta["bundleIdentifier"])

    source = build_source_json(
        meta=meta,
        download_url=args.download_url,
        icon_url=args.icon_url,
        website=args.website,
        release_notes=args.release_notes,
        existing_versions=existing_versions,
        max_versions=args.max_versions,
        release_date=args.release_date or None,
    )

    out_path = Path(args.output)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(source, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    print(
        f"Updated {out_path}: {meta['name']} v{meta['version']} (build {meta['buildVersion']}), "
        f"size={meta['size']}, privacy_keys={list(meta['privacy'].keys())}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
