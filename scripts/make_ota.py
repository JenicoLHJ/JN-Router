#!/usr/bin/env python3
"""Generates ota.json and release-body.md for GitHub Releases."""
import argparse
import hashlib
import json
import os
import sys
from datetime import datetime, timezone


def file_sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def human_size(size):
    value = float(size)
    for unit in ("B", "KB", "MB", "GB"):
        if value < 1024 or unit == "GB":
            return ("%.0f %s" if unit == "B" else "%.2f %s") % (value, unit)
        value /= 1024.0
    return "%.2f GB" % value


def main():
    parser = argparse.ArgumentParser(description="Build JN-Router OTA manifest")
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--dist", required=True)
    parser.add_argument("--repo", default="JenicoLHJ/JN-Router")
    parser.add_argument("--notes-file", default="")
    parser.add_argument("--output", required=True)
    parser.add_argument("--release-body", default="")
    args = parser.parse_args()

    version = args.version.strip()
    build = args.build.strip()
    repo = args.repo.strip()
    tag = "v" + version
    dist = os.path.abspath(args.dist)

    zip_name = "JN-Router-%s.zip" % version
    dmg_name = "JN-Router-%s.dmg" % version
    zip_path = os.path.join(dist, zip_name)
    dmg_path = os.path.join(dist, dmg_name)
    for required in (zip_path, dmg_path):
        if not os.path.isfile(required):
            sys.stderr.write("缺少打包产物: %s\n" % required)
            return 1

    base_url = "https://github.com/%s/releases/download/%s" % (repo, tag)
    notes = ""
    if args.notes_file and os.path.isfile(args.notes_file):
        with open(args.notes_file, "r", encoding="utf-8") as handle:
            notes = handle.read().strip()
    if not notes:
        notes = "JN-Router %s 正式版本。" % version

    published_at = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    zip_sha = file_sha256(zip_path)
    dmg_sha = file_sha256(dmg_path)
    zip_size = os.path.getsize(zip_path)
    dmg_size = os.path.getsize(dmg_path)

    manifest = {
        "version": version,
        "build": build,
        "publishedAt": published_at,
        "minimumSystemVersion": "13.4",
        "notes": notes,
        "releaseURL": "https://github.com/%s/releases/tag/%s" % (repo, tag),
        "zip": {
            "url": "%s/%s" % (base_url, zip_name),
            "sha256": zip_sha,
            "size": zip_size,
        },
        "dmg": {
            "url": "%s/%s" % (base_url, dmg_name),
            "sha256": dmg_sha,
            "size": dmg_size,
        },
    }

    with open(args.output, "w", encoding="utf-8") as handle:
        json.dump(manifest, handle, ensure_ascii=False, indent=2)
        handle.write("\n")

    # Optional checksum file for the OTA manifest itself is not created here;
    # the app verifies the zip SHA-256 and sizes carried inside the manifest.

    if args.release_body:
        lines = [notes, "", "## 发布产物", ""]
        artifacts = [
            (dmg_name, dmg_size, dmg_sha, "macOS 磁盘映像（推荐）"),
            (zip_name, zip_size, zip_sha, "macOS 应用归档（OTA 更新使用）"),
        ]
        source_tgz = "JN-Router-%s-source.tar.gz" % version
        source_zip = "JN-Router-%s-source.zip" % version
        for name in (source_tgz, source_zip):
            path = os.path.join(dist, name)
            if os.path.isfile(path):
                artifacts.append((name, os.path.getsize(path), file_sha256(path), "源码备份"))
        if os.path.isfile(os.path.join(dist, "ota.json")):
            ota_path = os.path.join(dist, "ota.json")
            artifacts.append(("ota.json", os.path.getsize(ota_path), file_sha256(ota_path), "OTA 升级清单"))
        lines.append("| 文件 | 大小 | SHA-256 | 说明 |")
        lines.append("| --- | --- | --- | --- |")
        for name, size, sha, desc in artifacts:
            lines.append("| `%s` | %s | `%s` | %s |" % (name, human_size(size), sha, desc))
        lines.append("")
        lines.append("> 本版本由 GitHub Actions 自动构建、自测、打包并发布。安装包使用 ad-hoc 签名，未经过 Apple 公证；首次打开请在「访达」中右键选择「打开」。")
        lines.append("> OTA 清单地址：https://github.com/%s/releases/latest/download/ota.json" % repo)
        with open(args.release_body, "w", encoding="utf-8") as handle:
            handle.write("\n".join(lines) + "\n")

    print("OTA manifest: version=%s build=%s zip=%dB dmg=%dB" % (version, build, zip_size, dmg_size))
    return 0


if __name__ == "__main__":
    sys.exit(main())
