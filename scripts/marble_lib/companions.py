"""Companion APK/SUSFS module fetching, APK signing cert extraction, and FinaSU pinning."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import struct
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile
import zlib
from pathlib import Path
from typing import Any

from .common import (
    RE_SHA256,
    die,
    emit_warning,
    sanitize_token,
    sha256_file,
)

APK_SIG_BLOCK_MAGIC = b"APK Sig Block 42"
V2_BLOCK_ID = 0x7109871A
V3_BLOCK_ID = 0xF05368C0
ZIP_EOCD_SIG = b"PK\x05\x06"

RE_HEX_SIZE = re.compile(r"^0x[0-9a-fA-F]+$")
RE_EXCLUDED_APK = re.compile(r"(?:^|[-_.\s])(?:debug|spoofed|wear(?:os)?)(?:[-_.\s]|$)", re.IGNORECASE)

FINASU_STOCK_SIZE_LINE = "KSU_EXPECTED_SIZE := 0x033b"
FINASU_STOCK_HASH_LINE = (
    "KSU_EXPECTED_HASH := c371061b19d8c7d7d6133c6a9bafe198fa944e50c1b31c9d8daa8d7f1fc2d2d6"
)
FINASU_STOCK_MASK_LINE = "KSU_PRESET_MANAGER_MASK := 0xff"
FINASU_PINNED_MASK_LINE = "KSU_PRESET_MANAGER_MASK := 0x00"

MANAGER_APK_SOURCES: dict[str, dict[str, str]] = {
    "kernelsu": {
        "display": "KernelSU",
        "github_repo": "tiann/KernelSU",
    },
    "kernelsu-next": {
        "display": "KernelSU-Next",
        "github_repo": "KernelSU-Next/KernelSU-Next",
    },
    "sukisu-nova": {
        "display": "SukiSU-Nova",
        "github_repo": "SukiSU-Nova/SukiSU-Nova",
        "fallback_forgejo_url": "https://git.nya.shirkneko.top:20003/api/v1/repos/shirkneko/SukiSU/releases/latest",
    },
    "bakasu": {
        "display": "BakaSU",
        "github_repo": "Baka-SU/BakaSU",
    },
    "finasu": {
        "display": "FinaSU",
        "github_repo": "LyraVoid/FinaSU",
    },
}

SUSFS_MODULE_REPO = "sidex15/susfs4ksu-module"


def _u32(buf: bytes, off: int) -> int:
    return struct.unpack_from("<I", buf, off)[0]


def _u64(buf: bytes, off: int) -> int:
    return struct.unpack_from("<Q", buf, off)[0]


def _find_sig_block_magic(data: bytes) -> int:
    """Locate the APK Signing Block magic, preferring the offset right before ZIP EOCD CD."""
    eocd_search_start = max(0, len(data) - (65535 + 22))
    eocd_off = data.rfind(ZIP_EOCD_SIG, eocd_search_start)
    if eocd_off != -1 and eocd_off + 22 <= len(data):
        cd_offset = _u32(data, eocd_off + 16)
        magic_off = cd_offset - len(APK_SIG_BLOCK_MAGIC)
        if magic_off >= 8 and magic_off + len(APK_SIG_BLOCK_MAGIC) <= len(data):
            if data[magic_off : magic_off + len(APK_SIG_BLOCK_MAGIC)] == APK_SIG_BLOCK_MAGIC:
                return magic_off
    return data.rfind(APK_SIG_BLOCK_MAGIC)


def _iter_der_certs(data: bytes) -> list[bytes]:
    magic_off = _find_sig_block_magic(data)
    if magic_off < 8:
        return []

    block_end = magic_off + len(APK_SIG_BLOCK_MAGIC)
    block_size = _u64(data, magic_off - 8)
    # Minimum block body holds header size (8) + footer size (8) + magic (16) = 24 bytes after header.
    if block_size < 24:
        return []

    block_start = block_end - block_size - 8
    pairs_start = block_start + 8
    pairs_end = magic_off - 8
    if block_start < 0 or pairs_start > pairs_end or pairs_end > len(data):
        return []

    if _u64(data, block_start) != block_size:
        return []

    pairs = data[pairs_start:pairs_end]
    certs: list[bytes] = []
    off = 0
    while off + 8 <= len(pairs):
        pair_len = _u64(pairs, off)
        off += 8
        if pair_len < 4 or off + pair_len > len(pairs):
            break
        pair_id = _u32(pairs, off)
        payload = pairs[off + 4 : off + pair_len]
        off += pair_len

        if pair_id not in (V2_BLOCK_ID, V3_BLOCK_ID):
            continue
        if len(payload) < 4:
            continue
        signers_len = _u32(payload, 0)
        signers_end = 4 + signers_len
        if signers_end > len(payload):
            continue

        q = 4
        while q + 4 <= signers_end:
            signer_len = _u32(payload, q)
            q += 4
            if q + signer_len > signers_end or signer_len < 4:
                break
            signer = payload[q : q + signer_len]
            q += signer_len

            sd_len = _u32(signer, 0)
            if 4 + sd_len > len(signer) or sd_len < 8:
                continue
            sd = signer[4 : 4 + sd_len]

            r = 0
            digests_len = _u32(sd, r)
            r += 4 + digests_len
            if r + 4 > len(sd):
                continue
            certs_len = _u32(sd, r)
            r += 4
            if r + certs_len > len(sd):
                continue
            cert_section = sd[r : r + certs_len]

            c = 0
            while c + 4 <= len(cert_section):
                cert_len = _u32(cert_section, c)
                c += 4
                if cert_len == 0 or c + cert_len > len(cert_section):
                    break
                certs.append(cert_section[c : c + cert_len])
                c += cert_len

    return certs


def extract_apk_certs(apk_path: Path) -> list[tuple[str, str]]:
    """Extract unique (size_hex, sha256_hex) signing certs from APK v2/v3 blocks."""
    data = Path(apk_path).read_bytes()
    seen: set[str] = set()
    results: list[tuple[str, str]] = []
    for der in _iter_der_certs(data):
        digest = hashlib.sha256(der).hexdigest()
        if digest in seen:
            continue
        seen.add(digest)
        results.append((f"0x{len(der):04x}", digest))
    return results


def cmd_extract_apk_cert(args: argparse.Namespace) -> int:
    apk_path = Path(args.apk)
    if not apk_path.is_file():
        die(f"APK file not found: {apk_path}")
    certs = extract_apk_certs(apk_path)
    if not certs:
        die(f"No APK v2/v3 signing certificate found in {apk_path}")
    if args.json:
        print(json.dumps([{"size": sz, "sha256": dg} for sz, dg in certs], indent=2))
    else:
        for sz, dg in certs:
            print(f"{sz} {dg}")
    return 0


# ── pin-finasu-cert ──────────────────────────────────────────────────────────


def pin_finasu_cert(kbuild_path: Path, size: str, digest: str) -> str:
    """Pin FinaSU manager cert into slot 1 of kernel/Kbuild with exact-match guards."""
    size_norm = (size or "").strip().lower()
    digest_norm = (digest or "").strip().lower()
    if not RE_HEX_SIZE.fullmatch(size_norm):
        raise ValueError(f"Invalid cert size (expected 0x... hex): {size!r}")
    if not RE_SHA256.fullmatch(digest_norm):
        raise ValueError(f"Invalid cert SHA-256 (expected 64 hex chars): {digest!r}")

    path = Path(kbuild_path)
    if not path.is_file():
        raise ValueError(f"FinaSU Kbuild not found: {path}")

    raw_text = path.read_text(encoding="utf-8", errors="replace")
    lines = raw_text.splitlines()
    stripped = [line.strip() for line in lines]

    target_size_line = f"KSU_EXPECTED_SIZE := {size_norm}"
    target_hash_line = f"KSU_EXPECTED_HASH := {digest_norm}"
    target_mask_line = FINASU_PINNED_MASK_LINE

    if (
        stripped.count(target_size_line) == 1
        and stripped.count(target_hash_line) == 1
        and stripped.count(target_mask_line) == 1
        and FINASU_STOCK_SIZE_LINE not in stripped
        and FINASU_STOCK_HASH_LINE not in stripped
        and FINASU_STOCK_MASK_LINE not in stripped
    ):
        return "already-pinned"

    replacements = {
        FINASU_STOCK_SIZE_LINE: target_size_line,
        FINASU_STOCK_HASH_LINE: target_hash_line,
        FINASU_STOCK_MASK_LINE: target_mask_line,
    }
    for stock_line in replacements:
        count = stripped.count(stock_line)
        if count != 1:
            raise ValueError(
                f"Expected exactly 1 occurrence of '{stock_line}' in {path}, found {count} "
                "(upstream Kbuild anchor moved or already pinned to different values)"
            )

    new_lines: list[str] = []
    for line in lines:
        key = line.strip()
        if key in replacements:
            indent = line[: len(line) - len(line.lstrip())]
            new_lines.append(f"{indent}{replacements[key]}")
        else:
            new_lines.append(line)

    new_stripped = [line.strip() for line in new_lines]
    for stock_line in replacements:
        if stock_line in new_stripped:
            raise ValueError(f"Stock placeholder line still present after pinning: '{stock_line}'")
    for target_line in (target_size_line, target_hash_line, target_mask_line):
        if new_stripped.count(target_line) != 1:
            raise ValueError(f"Pinned line verification failed for '{target_line}'")

    ending = "\n" if raw_text.endswith("\n") or raw_text.endswith("\r\n") else ""
    path.write_text("\n".join(new_lines) + ending, encoding="utf-8", newline="\n")
    return "pinned"


def cmd_pin_finasu_cert(args: argparse.Namespace) -> int:
    kbuild_path = Path(args.kbuild_path)
    try:
        status = pin_finasu_cert(kbuild_path, args.size, args.hash)
    except ValueError as exc:
        die(str(exc))
    print(f"FinaSU Kbuild {status}: {kbuild_path} (size={args.size.lower()}, hash={args.hash.lower()})")
    return 0


# ── fetch-companions ─────────────────────────────────────────────────────────


def _parse_bool_arg(raw: str) -> bool:
    norm = raw.strip().lower()
    if norm in ("true", "1", "yes"):
        return True
    if norm in ("false", "0", "no"):
        return False
    raise argparse.ArgumentTypeError(f"expected true or false, got {raw!r}")


def _github_token() -> str:
    return (os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN") or "").strip()


def _is_github_host(url: str) -> bool:
    host = (urllib.parse.urlparse(url).hostname or "").lower()
    return host == "github.com" or host == "api.github.com" or host.endswith(".github.com")


def _request_headers(url: str, *, accept: str = "*/*") -> dict[str, str]:
    headers = {
        "User-Agent": "marble-kernel-builder/1.0",
        "Accept": accept,
    }
    token = _github_token()
    if token and _is_github_host(url):
        headers["Authorization"] = f"Bearer {token}"
    return headers


def _http_get_json(url: str, *, timeout: int = 30, retries: int = 3) -> dict[str, Any]:
    last_exc: Exception | None = None
    for attempt in range(retries):
        req = urllib.request.Request(url, headers=_request_headers(url, accept="application/json"))
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                raw = resp.read().decode("utf-8", errors="replace")
            data = json.loads(raw)
            if not isinstance(data, dict):
                raise ValueError(f"Expected JSON object from {url}")
            return data
        except urllib.error.HTTPError as exc:
            last_exc = exc
            if exc.code == 404:
                break
        except (urllib.error.URLError, TimeoutError, OSError, json.JSONDecodeError, ValueError) as exc:
            last_exc = exc
        if attempt + 1 < retries:
            time.sleep(2 ** attempt)
    raise RuntimeError(f"GET {url} failed: {last_exc}")


def _http_download(url: str, dest: Path, *, timeout: int = 120, retries: int = 3) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    last_exc: Exception | None = None
    for attempt in range(retries):
        tmp_path: Path | None = None
        req = urllib.request.Request(url, headers=_request_headers(url))
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                with tempfile.NamedTemporaryFile(
                    mode="wb", dir=dest.parent, prefix=f".{dest.name}.", suffix=".part", delete=False
                ) as tmp_fh:
                    tmp_path = Path(tmp_fh.name)
                    for chunk in iter(lambda: resp.read(65536), b""):
                        tmp_fh.write(chunk)
            tmp_path.replace(dest)
            return
        except urllib.error.HTTPError as exc:
            last_exc = exc
            if tmp_path is not None:
                tmp_path.unlink(missing_ok=True)
            if exc.code == 404:
                break
        except (urllib.error.URLError, TimeoutError, OSError) as exc:
            last_exc = exc
            if tmp_path is not None:
                tmp_path.unlink(missing_ok=True)
        if attempt + 1 < retries:
            time.sleep(2 ** attempt)
    raise RuntimeError(f"Download {url} failed: {last_exc}")


def _validate_zip_has_entry(path: Path, required_entry: str) -> bool:
    if not path.is_file() or path.stat().st_size == 0:
        return False
    try:
        with zipfile.ZipFile(path, "r") as zf:
            if zf.testzip() is not None:
                return False
            names = zf.namelist()
            if required_entry == "AndroidManifest.xml":
                return required_entry in names
            return any(name.lstrip("./") == required_entry for name in names)
    except (zipfile.BadZipFile, OSError, zlib.error, RuntimeError):
        return False


def _select_apk_asset(assets: list[dict[str, Any]]) -> dict[str, Any] | None:
    candidates: list[tuple[tuple[int, int, str], dict[str, Any]]] = []
    for asset in assets:
        if not isinstance(asset, dict):
            continue
        name = str(asset.get("name") or "")
        url = str(asset.get("browser_download_url") or "")
        if not name.lower().endswith(".apk") or not url:
            continue
        if RE_EXCLUDED_APK.search(name):
            continue
        lower = name.lower()
        if "arm64-v8a" in lower or "arm64" in lower:
            rank = 0
        elif "universal" in lower:
            rank = 1
        elif "release" in lower:
            rank = 2
        else:
            rank = 3
        candidates.append(((rank, len(name), lower), asset))
    if not candidates:
        return None
    candidates.sort(key=lambda item: item[0])
    return candidates[0][1]


def _select_susfs_module_asset(assets: list[dict[str, Any]]) -> dict[str, Any] | None:
    candidates: list[tuple[tuple[int, str], dict[str, Any]]] = []
    for asset in assets:
        if not isinstance(asset, dict):
            continue
        name = str(asset.get("name") or "")
        url = str(asset.get("browser_download_url") or "")
        lower = name.lower()
        if "ksu_module_susfs" in lower and lower.endswith(".zip") and url:
            candidates.append(((len(name), lower), asset))
    if not candidates:
        return None
    candidates.sort(key=lambda item: item[0])
    return candidates[0][1]


def _fetch_release_asset(
    release_url: str,
    selector: Any,
    label: str,
) -> tuple[str, str, str] | None:
    data = _http_get_json(release_url)
    tag = str(data.get("tag_name") or "").strip()
    assets = data.get("assets")
    if not isinstance(assets, list):
        emit_warning(f"{label}: release JSON at {release_url} had no assets list")
        return None
    asset = selector(assets)
    if not asset:
        emit_warning(f"{label}: no matching asset found in release {tag or 'latest'} ({release_url})")
        return None
    return tag, str(asset.get("name") or ""), str(asset.get("browser_download_url") or "")


def _write_github_output(path_str: str, values: dict[str, str]) -> None:
    if not path_str:
        return
    target = Path(path_str)
    if target.parent and str(target.parent) != ".":
        target.parent.mkdir(parents=True, exist_ok=True)
    with target.open("a", encoding="utf-8", newline="\n") as fh:
        for key, value in values.items():
            fh.write(f"{key}={value}\n")


def _fetch_manager_apk(manager_id: str, spec: dict[str, str], apks_dir: Path) -> dict[str, Any] | None:
    gh_url = f"https://api.github.com/repos/{spec['github_repo']}/releases/latest"
    picked: tuple[str, str, str] | None = None
    try:
        picked = _fetch_release_asset(gh_url, _select_apk_asset, spec["display"])
    except RuntimeError as exc:
        emit_warning(f"Failed to query {spec['display']} GitHub release: {exc}")

    if picked is None and spec.get("fallback_forgejo_url"):
        try:
            picked = _fetch_release_asset(
                spec["fallback_forgejo_url"], _select_apk_asset, f"{spec['display']} (Forgejo fallback)"
            )
        except RuntimeError as exc:
            emit_warning(f"Failed to query {spec['display']} Forgejo fallback release: {exc}")

    if picked is None:
        return None

    tag, raw_name, url = picked
    stem = sanitize_token(Path(raw_name).stem) or manager_id
    filename = f"{stem}.apk"
    dest = apks_dir / filename
    try:
        _http_download(url, dest)
    except RuntimeError as exc:
        emit_warning(f"Failed to download {spec['display']} APK from {url}: {exc}")
        return None

    if not _validate_zip_has_entry(dest, "AndroidManifest.xml"):
        dest.unlink(missing_ok=True)
        emit_warning(f"Downloaded {spec['display']} APK failed ZIP/AndroidManifest.xml validation: {url}")
        return None

    entry: dict[str, Any] = {
        "manager": manager_id,
        "display": spec["display"],
        "tag": tag,
        "filename": filename,
        "size_bytes": dest.stat().st_size,
        "sha256": sha256_file(dest),
        "url": url,
    }
    if manager_id == "finasu":
        certs = extract_apk_certs(dest)
        if certs:
            cert_size, cert_hash = certs[0]
            entry["cert_size"] = cert_size
            entry["cert_hash"] = cert_hash
        else:
            emit_warning(f"Could not extract v2/v3 signing certificate from FinaSU APK: {dest}")
    return entry


def _fetch_susfs_module(susfs_dir: Path) -> dict[str, Any] | None:
    gh_url = f"https://api.github.com/repos/{SUSFS_MODULE_REPO}/releases/latest"
    try:
        picked = _fetch_release_asset(gh_url, _select_susfs_module_asset, "SUSFS4KSU Module")
    except RuntimeError as exc:
        emit_warning(f"Failed to query {SUSFS_MODULE_REPO} release: {exc}")
        return None
    if picked is None:
        return None

    tag, _raw_name, url = picked
    tag_tok = sanitize_token(tag) or "latest"
    filename = f"susfs-module-{tag_tok}.zip"
    dest = susfs_dir / filename
    try:
        _http_download(url, dest)
    except RuntimeError as exc:
        emit_warning(f"Failed to download SUSFS module ZIP from {url}: {exc}")
        return None

    if not _validate_zip_has_entry(dest, "module.prop"):
        dest.unlink(missing_ok=True)
        emit_warning(f"Downloaded SUSFS module ZIP failed ZIP/module.prop validation: {url}")
        return None

    return {
        "manager": "susfs4ksu-module",
        "display": "SUSFS4KSU Module",
        "tag": tag,
        "filename": filename,
        "size_bytes": dest.stat().st_size,
        "sha256": sha256_file(dest),
        "url": url,
    }


def cmd_fetch_companions(args: argparse.Namespace) -> int:
    out_dir = Path(args.out_dir)
    apks_dir = out_dir / "apks"
    susfs_dir = out_dir / "susfs"
    out_dir.mkdir(parents=True, exist_ok=True)

    managers: list[str] = []
    seen: set[str] = set()
    for part in args.managers.split(","):
        name = part.strip().lower()
        if not name or name == "none" or name in seen:
            continue
        seen.add(name)
        managers.append(name)

    apks: list[dict[str, Any]] = []
    finasu_cert_size = ""
    finasu_cert_hash = ""

    for manager_id in managers:
        spec = MANAGER_APK_SOURCES.get(manager_id)
        if not spec:
            emit_warning(f"Unknown companion manager '{manager_id}'; skipping")
            continue
        entry = _fetch_manager_apk(manager_id, spec, apks_dir)
        if entry is None:
            continue
        apks.append(entry)
        if manager_id == "finasu":
            finasu_cert_size = str(entry.get("cert_size") or "")
            finasu_cert_hash = str(entry.get("cert_hash") or "")
        print(f"Fetched companion APK: {entry['filename']} ({entry['tag'] or 'unknown'})")

    susfs_module: dict[str, Any] | None = None
    if args.has_susfs:
        susfs_module = _fetch_susfs_module(susfs_dir)
        if susfs_module is not None:
            print(f"Fetched SUSFS module: {susfs_module['filename']} ({susfs_module['tag'] or 'unknown'})")

    manifest = {
        "apks": apks,
        "susfs_module": susfs_module,
    }
    manifest_path = out_dir / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8", newline="\n")
    print(f"Wrote {manifest_path} ({len(apks)} APK(s), susfs_module={'yes' if susfs_module else 'no'})")

    if args.github_output:
        _write_github_output(
            args.github_output,
            {
                "has_apks": "true" if apks else "false",
                "has_susfs_module": "true" if susfs_module is not None else "false",
                "susfs_module_tag": str(susfs_module["tag"]) if susfs_module is not None else "",
                "finasu_cert_size": finasu_cert_size,
                "finasu_cert_hash": finasu_cert_hash,
            },
        )
    return 0
