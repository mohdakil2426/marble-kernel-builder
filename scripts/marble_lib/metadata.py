"""Manager log parsing, canonical build-info.json generation, and doc drift checks."""

from __future__ import annotations

import argparse
import json
import os
import re
import shlex
import sys
from pathlib import Path
from typing import Any

from .common import (
    DEFAULT_MANAGERS_JSON,
    DEFAULT_MARBLE_ENV,
    DEFAULT_RESOLVED_REFS_ENV,
    DEFAULT_SOURCES_JSON,
    MANAGER_METADATA_KEYS,
    RE_MGR_CODE,
    RE_MGR_NAME,
    RE_MGR_SIG_HASH,
    RE_MGR_SIG_LIST,
    RE_MGR_SIG_SIZE,
    RE_MGR_SUPPORTED,
    RE_MGR_TAG,
    RE_MGR_VERSION,
    RE_SHA256,
    _unquote_shell_value,
    die,
    emit_error,
    emit_warning,
    load_env,
    load_json,
    read_kv,
)

# ── parse-manager-log ────────────────────────────────────────────────────────


def _resolve_release_dir(marble_env: dict[str, str]) -> Path:
    release_dir_name = os.environ.get("RELEASE_DIR") or marble_env.get("RELEASE_DIR") or "release"
    if Path(release_dir_name).is_absolute():
        return Path(release_dir_name)
    return Path(os.environ.get("KERNEL_DIR") or "kernel-source") / release_dir_name


def cmd_parse_manager_log(_args: argparse.Namespace) -> int:
    if os.environ.get("MANAGER", "") == "none":
        return 0

    marble_env = load_env(DEFAULT_MARBLE_ENV)
    release_dir = _resolve_release_dir(marble_env)
    refs_file = Path(os.environ.get("RESOLVED_REFS_FILE") or DEFAULT_RESOLVED_REFS_ENV)
    build_log = release_dir / "build.log"

    refs_file.parent.mkdir(parents=True, exist_ok=True)
    if not build_log.is_file():
        emit_warning(f"Build log not found at {build_log}; manager build metadata will be unchanged")
        return 0

    parsed = {key: "" for key in MANAGER_METADATA_KEYS}
    for raw_line in build_log.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw_line.rstrip("\r\n")
        if not parsed["manager_build_version_code"]:
            m = RE_MGR_VERSION.search(line)
            if m:
                parsed["manager_build_version_code"] = m.group(1)
                if m.group(2) and not parsed["manager_build_version_name"]:
                    parsed["manager_build_version_name"] = m.group(2).strip()
        if not parsed["manager_build_version_code"]:
            m = RE_MGR_CODE.search(line)
            if m:
                parsed["manager_build_version_code"] = m.group(1)
        if not parsed["manager_build_version_name"]:
            m = RE_MGR_NAME.search(line)
            if m:
                parsed["manager_build_version_name"] = m.group(1).strip()
        if not parsed["manager_build_tag"]:
            m = RE_MGR_TAG.search(line)
            if m:
                parsed["manager_build_tag"] = m.group(1).strip()
        if not parsed["manager_signature_size"]:
            m = RE_MGR_SIG_SIZE.search(line)
            if m:
                parsed["manager_signature_size"] = m.group(1).strip()
        if not parsed["manager_signature_hash"]:
            m = RE_MGR_SIG_HASH.search(line)
            if m:
                parsed["manager_signature_hash"] = m.group(1).strip()
        if not parsed["manager_signature_size"] or not parsed["manager_signature_hash"]:
            m = RE_MGR_SIG_LIST.search(line)
            if m:
                first_pair = m.group(1).strip().split(",", 1)[0]
                if ":" in first_pair:
                    sig_sz, sig_h = first_pair.split(":", 1)
                    sig_sz, sig_h = sig_sz.strip(), sig_h.strip()
                    if not parsed["manager_signature_size"] and sig_sz:
                        parsed["manager_signature_size"] = sig_sz
                    if not parsed["manager_signature_hash"] and re.fullmatch(r"[0-9a-fA-F]+", sig_h):
                        parsed["manager_signature_hash"] = sig_h
        if not parsed["manager_supported_line"]:
            m = RE_MGR_SUPPORTED.search(line)
            if m:
                parsed["manager_supported_line"] = m.group(1).strip().replace(", ", ",")

    if parsed["manager_build_version_name"]:
        parsed["manager_build_version_name"] = re.sub(
            r"-dirty$", "", parsed["manager_build_version_name"]
        )

    existing_lines: list[str] = []
    existing_values: dict[str, str] = {}
    if refs_file.is_file():
        existing_lines = refs_file.read_text(encoding="utf-8", errors="replace").splitlines()
        for line in existing_lines:
            if "=" in line and not line.lstrip().startswith("#"):
                key, raw_val = line.split("=", 1)
                key = key.strip()
                if key in MANAGER_METADATA_KEYS:
                    existing_values[key] = _unquote_shell_value(raw_val)

    updates = {k: v for k, v in parsed.items() if v}
    if updates:
        new_lines: list[str] = []
        written_keys: set[str] = set()
        for line in existing_lines:
            if "=" in line and not line.lstrip().startswith("#"):
                key = line.split("=", 1)[0].strip()
                if key in updates:
                    if key not in written_keys:
                        new_lines.append(f"{key}={shlex.quote(updates[key])}")
                        written_keys.add(key)
                    continue
            new_lines.append(line)
        for key in MANAGER_METADATA_KEYS:
            if key in updates and key not in written_keys:
                new_lines.append(f"{key}={shlex.quote(updates[key])}")
                written_keys.add(key)
        refs_file.write_text("\n".join(new_lines) + "\n", encoding="utf-8", newline="\n")

    effective = {k: (updates.get(k) or existing_values.get(k, "")) for k in MANAGER_METADATA_KEYS}
    code = effective["manager_build_version_code"]
    name = effective["manager_build_version_name"]
    tag = effective["manager_build_tag"]
    if code or name or tag:
        print(f"Manager build metadata: code={code or 'unknown'} name={name or tag or 'unknown'}")
    else:
        emit_warning(f"Manager build metadata not found in {build_log}")
    return 0

# ── validate-build-info ──────────────────────────────────────────────────────

REQUIRED_BUILD_INFO_SECTIONS = (
    "source",
    "workflow",
    "compiler",
    "runner",
    "cache",
    "build",
    "manager",
    "susfs",
    "artifact",
)


def validate_build_info_data(data: dict[str, Any]) -> None:
    if not isinstance(data, dict):
        raise ValueError("build-info.json root must be a JSON object")

    issues: list[str] = []
    for section in REQUIRED_BUILD_INFO_SECTIONS:
        if not isinstance(data.get(section), dict):
            issues.append(f"missing or invalid object section '{section}'")

    source = data.get("source") if isinstance(data.get("source"), dict) else {}
    manager = data.get("manager") if isinstance(data.get("manager"), dict) else {}
    susfs = data.get("susfs") if isinstance(data.get("susfs"), dict) else {}
    artifact = data.get("artifact") if isinstance(data.get("artifact"), dict) else {}

    for sec_name, sec_obj, key in (
        ("source", source, "repo"),
        ("source", source, "commit"),
        ("artifact", artifact, "zip_name"),
    ):
        value = sec_obj.get(key)
        if not isinstance(value, str) or not value.strip():
            issues.append(f"'{sec_name}.{key}' must be a non-empty string")

    zip_sha = artifact.get("zip_sha256")
    if zip_sha not in (None, ""):
        if not isinstance(zip_sha, str) or not RE_SHA256.match(zip_sha):
            issues.append(f"'artifact.zip_sha256' must be a valid 64-char hex SHA-256, got {zip_sha!r}")

    if not isinstance(susfs.get("enabled"), bool):
        issues.append("'susfs.enabled' must be a boolean")

    if not isinstance(source.get("config_fragments"), list):
        issues.append("'source.config_fragments' must be a list")

    mgr_build = manager.get("build")
    if not isinstance(mgr_build, dict) or not isinstance(mgr_build.get("supported"), list):
        issues.append("'manager.build.supported' must be a list")

    if issues:
        raise ValueError("; ".join(issues))


def cmd_validate_build_info(args: argparse.Namespace) -> int:
    if getattr(args, "path", None):
        target = Path(args.path)
    else:
        marble_env = load_env(DEFAULT_MARBLE_ENV)
        target = _resolve_release_dir(marble_env) / "build-info.json"

    if not target.is_file():
        die(f"build-info.json not found: {target}")
    try:
        data = json.loads(target.read_text(encoding="utf-8"))
    except (json.JSONDecodeError, OSError) as exc:
        die(f"Failed to read {target}: {exc}")
    try:
        validate_build_info_data(data)
    except ValueError as exc:
        die(f"Invalid build-info.json ({target}): {exc}")

    print(f"Validated {target}")
    return 0


# ── write-build-info ─────────────────────────────────────────────────────────


def cmd_write_build_info(_args: argparse.Namespace) -> int:
    marble_env = load_env(DEFAULT_MARBLE_ENV)
    release_dir = _resolve_release_dir(marble_env)
    build_info_path = release_dir / "build-info.txt"
    zip_env_path = release_dir / "zip-name.env"
    json_path = release_dir / "build-info.json"

    if not build_info_path.is_file() or not zip_env_path.is_file():
        die("Missing build-info.txt or zip-name.env for JSON metadata")

    info = read_kv(build_info_path)
    zip_info = read_kv(zip_env_path)
    supported = [
        item.strip() for item in info.get("manager_supported_line", "").split(",") if item.strip()
    ]
    fragments = info.get("config_fragments", "").split()

    data = {
        "source": {
            "repo": info.get("source_repo", ""),
            "ref": info.get("source_ref", ""),
            "commit": info.get("source_commit", ""),
            "preset": info.get("kernel_source", ""),
            "display": info.get("kernel_source_display", ""),
            "author": info.get("kernel_source_author", ""),
            "kernel_base": info.get("kernel_base", ""),
            "rom_family": info.get("rom_family", ""),
            "rom_support": info.get("rom_support", ""),
            "supported_rom_label": info.get("supported_rom_label", ""),
            "defconfig_mode": info.get("defconfig_mode", ""),
            "defconfig": info.get("defconfig", ""),
            "base_defconfig": info.get("base_defconfig", ""),
            "config_fragments": fragments,
        },
        "workflow": {
            "run": info.get("workflow_run", ""),
            "runner_image_os": info.get("runner_image_os", ""),
            "runner_image_version": info.get("runner_image_version", ""),
        },
        "compiler": {
            "android_clang_version": info.get("android_clang_version", ""),
            "android_clang_commit": info.get("android_clang_commit", ""),
            "toolchain_digest": info.get("toolchain_digest", ""),
        },
        "runner": {
            "nproc": info.get("runner_nproc") or info.get("nproc", ""),
            "mem_total_gib": info.get("runner_mem_total_gib") or info.get("mem_total_gib", ""),
            "swap_gib": info.get("runner_swap_gib") or info.get("swap_gib", ""),
            "disk_available_before_build_gib": info.get("disk_available_before_build_gib", ""),
            "jobs_used": info.get("jobs_used", ""),
            "peak_rss_mb": info.get("peak_rss_mb", ""),
        },
        "cache": {
            "backend": info.get("cache_backend", ""),
            "restore_tier": info.get("cache_restore_tier", ""),
            "ccache_key": info.get("ccache_key", ""),
            "ccache_hit": info.get("ccache_hit", ""),
            "thinlto_cache_key": info.get("thinlto_cache_key", ""),
            "thinlto_cache_hit": info.get("thinlto_cache_hit", ""),
            "thinlto_cache_files": info.get("thinlto_cache_files", ""),
            "thinlto_cache_bytes": info.get("thinlto_cache_bytes", ""),
        },
        "build": {
            "lto": info.get("lto", ""),
            "toolchain": info.get("toolchain", ""),
            "package_family": info.get("package_family", ""),
            "quality_channel": info.get("quality_channel", ""),
            "quality_label": info.get("quality_label", ""),
            "scope": info.get("build_scope", ""),
            "date_epoch": info.get("source_date_epoch", ""),
            "timestamp": info.get("build_timestamp", ""),
        },
        "manager": {
            "name": info.get("manager", ""),
            "repo": info.get("manager_repo", ""),
            "ref": info.get("manager_ref", ""),
            "commit": info.get("manager_commit", ""),
            "tag": info.get("manager_tag", ""),
            "version_code": info.get("manager_version_code", ""),
            "version_method": info.get("manager_version_method", ""),
            "setup_path": info.get("manager_setup_path", ""),
            "build": {
                "version_code": info.get("manager_build_version_code", ""),
                "version_name": info.get("manager_build_version_name", ""),
                "tag": info.get("manager_build_tag", ""),
                "signature_size": info.get("manager_signature_size", ""),
                "signature_hash": info.get("manager_signature_hash", ""),
                "supported": supported,
            },
        },
        "susfs": {
            "enabled": info.get("enable_susfs", "false") == "true",
            "version": info.get("susfs_version", ""),
            "kernel_branch": info.get("susfs_kernel_branch", ""),
            "ref": info.get("susfs_ref", ""),
            "commit": info.get("susfs_commit", ""),
            "reported_version": info.get("susfs_reported_version", ""),
            "url": info.get("susfs_url", ""),
        },
        "artifact": {
            "zip_name": zip_info.get("zip_name", ""),
            "zip_sha256": zip_info.get("zip_sha256", ""),
            "zip_size_bytes": zip_info.get("zip_size_bytes") or info.get("zip_size_bytes", ""),
            "anykernel3_commit": info.get("anykernel3_commit", ""),
        },
    }

    try:
        validate_build_info_data(data)
    except ValueError as exc:
        die(f"Generated invalid build-info.json ({json_path}): {exc}")

    json_path.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8", newline="\n")
    print(f"Wrote {json_path}")
    return 0

# ── check-docs ───────────────────────────────────────────────────────────────


def cmd_check_docs(_args: argparse.Namespace) -> int:
    sources = load_json(DEFAULT_SOURCES_JSON)
    managers = load_json(DEFAULT_MANAGERS_JSON)
    doc_paths = [Path("README.md"), Path("docs/versions.md"), Path("docs/ARCHITECTURE.md")]

    issues: list[str] = []
    for doc in doc_paths:
        if not doc.is_file():
            issues.append(f"Missing documentation file: {doc}")
            continue
        text = doc.read_text(encoding="utf-8", errors="replace")
        preset_count = len(sources)
        if preset_count != 7 and re.search(r"\b(?:seven|7) source presets\b", text, re.IGNORECASE):
            issues.append(
                f"{doc}: mentions 7/seven source presets, but config/kernel-sources.json has {preset_count}"
            )
        for preset_id in sorted(sources):
            if preset_id not in text:
                issues.append(f"{doc}: missing kernel source preset ID '{preset_id}'")
        for mgr_id in sorted(managers):
            if mgr_id not in text:
                issues.append(f"{doc}: missing manager ID '{mgr_id}'")

    if issues:
        for issue in issues:
            emit_error(issue)
        print(f"Doc drift check failed with {len(issues)} issue(s).", file=sys.stderr)
        return 1

    print(
        f"Doc check passed: {len(doc_paths)} files cover {len(sources)} source presets and {len(managers)} managers."
    )
    return 0
