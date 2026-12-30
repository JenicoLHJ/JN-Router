#!/usr/bin/env python3
"""Deploy website/ to router.jnqj.net over FTP.

Credentials come from environment variables — never hardcode them:

    FTP_HOST=router.jnqj.net  FTP_USER=router_jnqj_net  FTP_PASS=... python3 scripts/deploy_website.py

Options:
    --dry-run     list the planned uploads without transferring
    --no-probe    skip the PHP execution probe (not recommended)

Safety notes:
    * api/config.php (real secrets) is uploaded ONLY after the probe confirms
      that PHP executes on the server. If the probe shows PHP source being
      served verbatim, the script aborts the config upload and warns loudly.
    * Every upload is verified with the FTP SIZE command (control channel).
    * This server's FileZilla passive data channel has been observed to fail
      with 425; the script reports that condition explicitly.
"""
import ftplib
import os
import sys
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / "website"
PROBE_NAME = "__jn_php_probe.php"
PROBE_BODY = b'<?php echo "JN_PHP_OK";'
CONFIG_REMOTE = "api/config.php"

HOST = os.environ.get("FTP_HOST", "router.jnqj.net")
USER = os.environ.get("FTP_USER", "router_jnqj_net")
PASSWORD = os.environ.get("FTP_PASS", "")
SITE_URL = "https://" + HOST


def human(size: int) -> str:
    return f"{size / 1024:.1f} KB" if size < 1024 * 1024 else f"{size / 1048576:.1f} MB"


def collect_files():
    files = []
    for path in sorted(SITE.rglob("*")):
        if path.is_file() and path.name != ".DS_Store":
            files.append((path, path.relative_to(SITE).as_posix()))
    return files


def connect():
    ftp = ftplib.FTP(HOST, timeout=30)
    ftp.login(USER, PASSWORD)
    ftp.encoding = "utf-8"
    return ftp


def ensure_dir(ftp, remote_dir: str):
    if remote_dir in ("", "."):
        return
    parts = [p for p in remote_dir.split("/") if p not in ("", ".")]
    current = ""
    for part in parts:
        parent = current
        current = f"{current}/{part}" if current else part
        try:
            ftp.cwd(current)
        except ftplib.error_perm:
            try:
                ftp.mkd(current)
            except ftplib.error_perm as exc:
                if "exists" not in str(exc).lower():
                    raise
            ftp.cwd(current)
        finally:
            if parent:
                ftp.cwd(parent)
            else:
                ftp.cwd("/")


def upload(ftp, local: Path, remote: str, dry: bool) -> bool:
    size = local.stat().st_size
    remote_dir = os.path.dirname(remote)
    if not dry:
        ensure_dir(ftp, remote_dir)
        data = local.read_bytes()
        for attempt in range(1, 4):
            try:
                with ftp.storbinary(f"STOR {remote}", __import__("io").BytesIO(data)) :
                    pass
                break
            except ftplib.error_temp as exc:
                if attempt == 3:
                    raise
                time.sleep(1.5 * attempt)
        # verify via SIZE (control channel)
        try:
            remote_size = ftp.size(remote)
            if remote_size != size:
                print(f"  !! SIZE mismatch for {remote}: {remote_size} != {size}")
                return False
        except ftplib.error_perm:
            pass  # SIZE unsupported — trust STOR
    print(f"  {'[dry] ' if dry else ''}{remote}  ({human(size)})")
    return True


def probe_php(ftp) -> str:
    """Returns 'exec' | 'source' | 'missing' based on the probe result."""
    try:
        import io
        with ftp.storbinary(f"STOR {PROBE_NAME}", io.BytesIO(PROBE_BODY)):
            pass
    except ftplib.error_perm as exc:
        print(f"  probe upload failed: {exc}")
        return "missing"
    result = "missing"
    try:
        req = urllib.request.Request(SITE_URL + "/" + PROBE_NAME, headers={"Cache-Control": "no-cache"})
        with urllib.request.urlopen(req, timeout=20) as response:
            body = response.read(4096)
        if b"JN_PHP_OK" in body and b"<?php" not in body:
            result = "exec"
        elif b"<?php" in body or b"JN_ROUTER_API" in body:
            result = "source"
    except Exception as exc:  # noqa: BLE001
        print(f"  probe request failed: {exc}")
    finally:
        try:
            ftp.delete(PROBE_NAME)
        except Exception:  # noqa: BLE001
            pass
    return result


def main() -> int:
    dry_run = "--dry-run" in sys.argv
    no_probe = "--no-probe" in sys.argv
    if not PASSWORD and not dry_run:
        print("FTP_PASS environment variable is required.")
        return 2

    files = collect_files()
    print(f"Planned uploads: {len(files)} file(s) from {SITE}")
    if dry_run:
        for _local, remote in files:
            print(f"  [dry] {remote}")
        return 0

    try:
        ftp = connect()
    except ftplib.error_temp as exc:
        print(f"FTP connection failed: {exc}")
        return 2

    print("Probing PHP execution …")
    probe = "skipped" if no_probe else probe_php(ftp)
    print(f"  PHP probe result: {probe}")
    if probe == "source":
        print("  !! DANGER: the server serves PHP source verbatim.")
        print("  !! api/config.php will NOT be uploaded. Fix the nginx/PHP handler first.")

    failures = 0
    config_uploaded = False
    for local, remote in files:
        if remote == CONFIG_REMOTE and probe != "exec":
            print(f"  -- skipping {remote} (PHP probe: {probe}); upload it manually once PHP executes.")
            continue
        try:
            ok = upload(ftp, local, remote, False)
        except ftplib.error_temp as exc:
            print(f"  !! {remote}: data channel error ({exc}).")
            print("     This usually means the FileZilla passive port range is blocked")
            print("     by the firewall — open the passive range and retry.")
            failures += 1
            continue
        except ftplib.error_perm as exc:
            print(f"  !! {remote}: {exc}")
            failures += 1
            continue
        if not ok:
            failures += 1
        if remote == CONFIG_REMOTE:
            config_uploaded = True

    try:
        ftp.quit()
    except Exception:  # noqa: BLE001
        pass

    print()
    if failures:
        print(f"Finished with {failures} failure(s).")
        return 1
    print("Deploy complete.")
    if config_uploaded:
        print("config.php uploaded (PHP probe: exec).")
    print()
    print("Checklist:")
    print(f"  {SITE_URL}/api/health.php        -> database: ok")
    print(f"  {SITE_URL}/api/version.php       -> data.version")
    print(f"  {SITE_URL}/api/auth/config.php   -> jnqj_enabled/email_enabled true")
    print(f"  {SITE_URL}/api/config.php        -> must NOT reveal secrets")
    return 0


if __name__ == "__main__":
    sys.exit(main())
