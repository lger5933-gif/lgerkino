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
    "Lgerkino 2.3 是一款专为 iPhone 与 iPad（iOS 16+ / iOS 26 Liquid Glass）打造的纯原生聚合影院客户端：\n"
    "• 闪退修复与全局通透质感统一：彻底修复片源货架/播放源/Bilibili 专区跳转闪退，修复发现页右上角胶囊定位与现在观看横幅裁切，统一全局通透液态玻璃画布\n"
    "• 内嵌式 16:9 直播详情页 & B站社区完全体：支持顶部液态玻璃 5 合 1 胶囊 HUD、无缝展开横屏全屏、封面动态取色画布、UP 主关注与个人空间、5 枚圆形玻璃动作盘与热评楼中楼抽屉\n"
    "• 硬核播放增强：内置 HLS 采集站插播广告净网过滤代理、断流自动换源容灾，以及 .srt/.vtt/.ass 外挂字幕解析与样式调节\n"
    "• 离线缓存、网盘直览与开发者热重载：支持 MP4/HLS/B站视频与离线弹幕缓存导出、Alist/WebDAV 网盘文件夹直连浏览器，以及局域网 yingxia serve CLI 热重载兼容\n"
    "• 全站聚合与双端同步：发现页豆瓣/Bangumi/TMDB 8 站矢量评分徽章、内置 NodeMobile 直跑猫源 (.js.md5)、AngelLive 直播与 LAN/Gist/WebDAV 双向同步"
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
            "在 iPhone 与 iPad 的 SideStore 中订阅本源后，即可一键安装与无损覆盖更新。"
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
                "subtitle": "iPhone & iPad 纯原生聚合影院 · 直播 · 弹幕 · Bilibili",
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
