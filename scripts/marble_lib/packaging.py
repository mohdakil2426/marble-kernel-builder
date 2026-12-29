"""Package naming, AnyKernel3 banner, ZIP auditing, and release preparation."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
import zlib
from pathlib import Path

from .common import (
    ALLOWED_BUILD_SCOPES,
    DEFAULT_KERNEL_SOURCE_ENV,
    DEFAULT_MARBLE_ENV,
    DEFAULT_RESOLVED_REFS_ENV,
    DEFAULT_SOURCES_JSON,
    RE_ARTIFACT_SCOPE,
    RE_CACHE_LEAK,
    RE_DIGITS,
    RE_IMAGE_TYPE,
    RE_SHA256,
    RE_ZIP_NAME,
    REQUIRED_ZIP_ENTRIES,
    derive_package_family,
    die,
    emit_error,
    emit_warning,
    format_byte_size,
    format_kernel_base,
    format_zip_kernel_segment,
    load_env,
    load_json,
    load_managers_optional,
    manager_zip_token,
    read_kv,
    resolve_kernel_version,
    sanitize_token,
    sha256_file,
    strip_cache_section,
    write_kv_env,
)
from .matrix_summary import _discover_matrix_dirs, generate_matrix_summary

# ── package-name / banner ────────────────────────────────────────────────────


def _resolve_packaging_context() -> dict[str, str]:
    caller_source = os.environ.get("_caller_source") or os.environ.get("KERNEL_SOURCE", "")
    caller_rom = os.environ.get("_caller_rom") or os.environ.get("ROM_FAMILY", "")
    caller_pkg = os.environ.get("_caller_pkg") or os.environ.get("PACKAGE_FAMILY", "")
    caller_kver = os.environ.get("_caller_kver") or os.environ.get("KERNEL_VERSION", "")
    caller_kbase = os.environ.get("_caller_kbase") or os.environ.get("KERNEL_BASE", "")

    merged: dict[str, str] = dict(os.environ)
    for key, value in load_env(DEFAULT_MARBLE_ENV).items():
        merged.setdefault(key, value)

    refs_file = Path(os.environ.get("RESOLVED_REFS_FILE") or DEFAULT_RESOLVED_REFS_ENV)
    if refs_file.is_file():
        merged.update(load_env(refs_file))

    ks_env_file = Path(os.environ.get("KERNEL_SOURCE_ENV_FILE") or DEFAULT_KERNEL_SOURCE_ENV)
    ks_env = load_env(ks_env_file) if ks_env_file.is_file() else {}
    merged.update(ks_env)

    kernel_source = caller_source or merged.get("KERNEL_SOURCE") or "melt"
    rom_family = caller_rom or merged.get("ROM_FAMILY") or ""
    presets = load_json(DEFAULT_SOURCES_JSON) if DEFAULT_SOURCES_JSON.is_file() else None
    preset_entry = (presets.get(kernel_source) or {}) if presets is not None else {}

    if caller_pkg:
        package_family = "LOS" if caller_pkg.upper() == "LOS" else "MELT"
    elif caller_rom:
        package_family = derive_package_family(caller_rom)
    elif ks_env.get("PACKAGE_FAMILY"):
        package_family = "LOS" if ks_env["PACKAGE_FAMILY"].upper() == "LOS" else "MELT"
    elif ks_env.get("ROM_FAMILY"):
        package_family = derive_package_family(ks_env["ROM_FAMILY"])
    elif presets is not None:
        preset_rom = str(preset_entry.get("rom_family") or "")
        package_family = derive_package_family(preset_rom)
    else:
        package_family = derive_package_family(rom_family)

    kernel_dir = merged.get("KERNEL_DIR") or "kernel-source"
    manager = os.environ.get("MANAGER") or merged.get("MANAGER") or "none"
    enable_susfs = os.environ.get("ENABLE_SUSFS") or merged.get("ENABLE_SUSFS") or "false"
    run_number = os.environ.get("GITHUB_RUN_NUMBER") or "local"
    lto = os.environ.get("LTO") or merged.get("LTO") or "thin"

    managers = load_managers_optional()
    mgr_token = manager_zip_token(managers, manager)

    raw_version = (
        merged.get("manager_build_version_name")
        or merged.get("manager_build_tag")
        or merged.get("manager_tag")
        or ""
    ).split("@", 1)[0]
    if not raw_version and merged.get("manager_commit"):
        raw_version = merged["manager_commit"][:7]
    manager_version = sanitize_token(raw_version)

    raw_code = merged.get("manager_build_version_code") or merged.get("manager_version_code") or ""
    manager_code = raw_code if RE_DIGITS.match(raw_code) else ""

    if manager == "none":
        manager_identity = "noroot"
        manager_banner = "noroot"
    else:
        manager_identity = mgr_token
        manager_banner = mgr_token
        if manager_version:
            manager_identity += f"-{manager_version}"
            manager_banner += f" {manager_version}"
        if manager_code:
            manager_identity += f"-code{manager_code}"
            manager_banner += f" (code {manager_code})"

    susfs_segment = ""
    if enable_susfs == "true":
        susfs_raw = merged.get("susfs_reported_version") or merged.get("SUSFS_VERSION") or "unknown"
        susfs_segment = f"_susfs-{sanitize_token(susfs_raw)}"
        susfs_banner = merged.get("susfs_reported_version") or merged.get("SUSFS_VERSION") or "enabled"
    else:
        susfs_banner = "disabled"

    source_token = sanitize_token(kernel_source) or "melt"
    kernel_version = resolve_kernel_version(kernel_dir, caller_kver)
    preset_kbase = str(preset_entry.get("kernel_base") or "")
    kernel_base = (
        caller_kbase
        or ks_env.get("KERNEL_BASE")
        or preset_kbase
        or format_kernel_base({"kernel_source": kernel_source, "kernel_version": kernel_version})
    )
    seg = format_zip_kernel_segment(kernel_base, kernel_version)
    kver_segment = f"_{seg}" if seg else ""

    zip_name = (
        f"AK3_marble_{package_family}_{source_token}{kver_segment}"
        f"_{manager_identity}{susfs_segment}_r{run_number}.zip"
    )

    return {
        "package_family": package_family,
        "kernel_source": kernel_source,
        "kernel_base": kernel_base,
        "kernel_version": kernel_version,
        "kernel_label": seg,
        "manager_banner": manager_banner,
        "susfs_banner": susfs_banner,
        "lto": lto,
        "run_number": run_number,
        "zip_name": zip_name,
    }


def cmd_package_name(args: argparse.Namespace) -> int:
    ctx = _resolve_packaging_context()
    print(ctx["package_family"] if args.print_family else ctx["zip_name"])
    return 0


def cmd_banner(_args: argparse.Namespace) -> int:
    ctx = _resolve_packaging_context()
    lines = [
        "Marble Kernel",
        "────────────────────────────────────────",
        "Device   : Poco F5 / Redmi Note 12 Turbo",
        "Codename : marble | marblein",
        f"Family   : {ctx['package_family']}",
        f"Source   : {ctx['kernel_source']}",
    ]
    if ctx["kernel_label"]:
        lines.append(f"Kernel   : {ctx['kernel_label']}")
    lines.extend(
        [
            f"Manager  : {ctx['manager_banner']}",
            f"SUSFS    : {ctx['susfs_banner']}",
            f"LTO      : {ctx['lto']}",
            f"Run      : r{ctx['run_number']}",
            "────────────────────────────────────────",
            "Flash only matching ROM family.",
            "Backup boot is created before flash.",
        ]
    )
    print("\n".join(lines))
    return 0


# ── audit-zip ────────────────────────────────────────────────────────────────


def cmd_audit_zip(_args: argparse.Namespace) -> int:
    marble_env = load_env(DEFAULT_MARBLE_ENV)
    release_dir_name = os.environ.get("RELEASE_DIR") or marble_env.get("RELEASE_DIR") or "release"
    release_dir = (
        Path(release_dir_name)
        if Path(release_dir_name).is_absolute()
        else Path(os.environ.get("KERNEL_DIR") or "kernel-source") / release_dir_name
    )
    zip_env_path = release_dir / "zip-name.env"
    if not zip_env_path.is_file():
        die(f"Missing {zip_env_path}")

    zip_env = read_kv(zip_env_path)
    zip_name = zip_env.get("zip_name", "").strip()
    expected_zip_sha = zip_env.get("zip_sha256", "").strip()

    if not zip_name:
        die(f"Missing zip_name in {zip_env_path}")
    if (
        "/" in zip_name
        or "\\" in zip_name
        or zip_name in (".", "..")
        or Path(zip_name).name != zip_name
    ):
        die(f"Invalid zip_name in {zip_env_path}: {zip_name}")

    zip_path = release_dir / zip_name
    if not zip_path.is_file() or zip_path.stat().st_size == 0:
        die(f"Flashable zip missing or empty: {zip_path}")

    try:
        with zipfile.ZipFile(zip_path, "r") as zf:
            bad_member = zf.testzip()
            if bad_member is not None:
                die(f"Flashable zip failed CRC check on {bad_member}: {zip_path}")
            entries = zf.namelist()
            entry_set = set(entries)

            missing = False
            for req in REQUIRED_ZIP_ENTRIES:
                if req not in entry_set:
                    emit_error(f"Missing required zip entry: {req}")
                    missing = True
            if "README.md" in entry_set:
                emit_error("README.md should not be included in flashable zip")
                missing = True
            if missing:
                print("::group::Zip entries", file=sys.stderr)
                for entry in entries:
                    print(entry, file=sys.stderr)
                print("::endgroup::", file=sys.stderr)
                return 1

            actual_zip_sha = sha256_file(zip_path)
            if expected_zip_sha and actual_zip_sha.lower() != expected_zip_sha.lower():
                die(
                    f"Flashable zip SHA-256 mismatch: expected {expected_zip_sha}, got {actual_zip_sha}"
                )

            zip_size = zip_path.stat().st_size
            if zip_size < 5_000_000:
                die(f"Flashable zip is unexpectedly small: {zip_size} bytes")

            image_match = "skipped"
            image_file_type = ""
            image_in_release = release_dir / "Image"
            if image_in_release.is_file() and image_in_release.stat().st_size > 0:
                expected_img_sha = sha256_file(image_in_release)
                archived_digest = hashlib.sha256()
                with zf.open("Image", "r") as img_fh:
                    for chunk in iter(lambda: img_fh.read(1024 * 1024), b""):
                        archived_digest.update(chunk)
                archived_img_sha = archived_digest.hexdigest()
                if archived_img_sha != expected_img_sha:
                    die(
                        f"Archived Image SHA-256 mismatch: expected {expected_img_sha}, got {archived_img_sha}"
                    )
                image_match = "true"
                if shutil.which("file"):
                    proc = subprocess.run(
                        ["file", "-b", str(image_in_release)],
                        capture_output=True,
                        text=True,
                        check=False,
                    )
                    if proc.returncode == 0:
                        image_file_type = proc.stdout.strip()
                        if image_file_type and not RE_IMAGE_TYPE.search(image_file_type):
                            emit_warning(f"Image file(1) type unexpected: {image_file_type}")
    except (zipfile.BadZipFile, OSError, zlib.error, RuntimeError) as exc:
        die(f"Flashable zip failed integrity check: {zip_path} ({exc})")

    audit_path = release_dir / "zip-audit.txt"
    write_kv_env(
        audit_path,
        {
            "zip_path": str(zip_path),
            "zip_size": str(zip_size),
            "zip_entries": str(len(entries)),
            "zip_sha256": actual_zip_sha,
            "image_match": image_match,
            "image_file_type": image_file_type,
        },
    )
    print(f"Flashable zip audit passed: {zip_path}")
    return 0

# ── prepare-release ──────────────────────────────────────────────────────────


def _write_lines_atomic(target: Path, lines: list[str]) -> None:
    if target.parent and str(target.parent) != ".":
        target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(
        "w", encoding="utf-8", newline="\n", dir=target.parent or ".", delete=False
    ) as tmp_fh:
        tmp_path = Path(tmp_fh.name)
        if lines:
            tmp_fh.write("\n".join(lines) + "\n")
    tmp_path.replace(target)


def _validate_companion_archive(path: Path, required_entry: str, label: str) -> None:
    if not path.is_file() or path.stat().st_size == 0:
        die(f"Companion {label} missing or empty: {path}")
    try:
        with zipfile.ZipFile(path, "r") as zf:
            bad_member = zf.testzip()
            if bad_member is not None:
                die(f"Companion {label} failed CRC check on {bad_member}: {path}")
            names = zf.namelist()
            if required_entry == "AndroidManifest.xml":
                has_entry = required_entry in names
            else:
                has_entry = any(name.lstrip("./") == required_entry for name in names)
            if not has_entry:
                die(f"Companion {label} missing required entry {required_entry}: {path}")
    except (zipfile.BadZipFile, OSError, zlib.error, RuntimeError) as exc:
        die(f"Companion {label} failed integrity check: {path} ({exc})")


def _iter_companion_files(root: Path, suffix: str) -> list[Path]:
    found: list[Path] = []
    for dirpath, dirnames, filenames in os.walk(root):
        cur = Path(dirpath)
        if (cur / "zip-name.env").is_file():
            dirnames[:] = []
            continue
        dirnames.sort()
        for name in sorted(filenames):
            if name.lower().endswith(suffix):
                found.append(cur / name)
    return found


def _render_companion_manifest_section(companion_dir: Path) -> str:
    manifests = _iter_companion_files(companion_dir, "manifest.json")
    rows: list[str] = []
    for manifest_path in manifests:
        if manifest_path.name != "manifest.json":
            continue
        try:
            payload = json.loads(manifest_path.read_text(encoding="utf-8"))
        except (json.JSONDecodeError, OSError) as exc:
            die(f"Invalid companion manifest.json at {manifest_path}: {exc}")
        if not isinstance(payload, dict):
            die(f"Expected JSON object in companion manifest: {manifest_path}")

        for entry in payload.get("apks") or []:
            if not isinstance(entry, dict):
                continue
            item = str(entry.get("display") or entry.get("manager") or "—")
            tag = str(entry.get("tag") or "—")
            filename = str(entry.get("filename") or "—")
            size_val = entry.get("size_bytes")
            size_cell = format_byte_size(int(size_val)) if isinstance(size_val, int) or str(size_val or "").isdigit() else "—"
            digest = str(entry.get("sha256") or "—")
            rows.append(f"| Manager APK | **{item}** | `{tag}` | `{filename}` | {size_cell} | `{digest}` |")

        mod = payload.get("susfs_module")
        if isinstance(mod, dict):
            item = str(mod.get("display") or mod.get("manager") or "susfs4ksu-module")
            tag = str(mod.get("tag") or "—")
            filename = str(mod.get("filename") or "—")
            size_val = mod.get("size_bytes")
            size_cell = format_byte_size(int(size_val)) if isinstance(size_val, int) or str(size_val or "").isdigit() else "—"
            digest = str(mod.get("sha256") or "—")
            rows.append(f"| SUSFS Module | **{item}** | `{tag}` | `{filename}` | {size_cell} | `{digest}` |")

    if not rows:
        return ""
    return "\n".join(
        [
            "",
            "---",
            "",
            "## Companion Manager APKs & SUSFS Module",
            "",
            "| Kind | Item | Tag | File | Size | SHA-256 |",
            "|:---|:---|:---|:---|:---:|:---|",
            *rows,
            "",
        ]
    )


def _collect_companion_assets(companion_dir: Path) -> tuple[list[str], str]:
    verified: list[str] = []
    seen: set[str] = set()
    for apk_path in _iter_companion_files(companion_dir, ".apk"):
        _validate_companion_archive(apk_path, "AndroidManifest.xml", "APK")
        resolved = str(apk_path.resolve())
        if resolved not in seen:
            seen.add(resolved)
            verified.append(resolved)
            print(f"{apk_path.name}: OK")
    for mod_path in _iter_companion_files(companion_dir, ".zip"):
        _validate_companion_archive(mod_path, "module.prop", "SUSFS module ZIP")
        resolved = str(mod_path.resolve())
        if resolved not in seen:
            seen.add(resolved)
            verified.append(resolved)
            print(f"{mod_path.name}: OK")
    return verified, _render_companion_manifest_section(companion_dir)


def cmd_prepare_release(_args: argparse.Namespace) -> int:
    artifacts_dir = Path(os.environ.get("MATRIX_ARTIFACTS_DIR") or "matrix-artifacts")
    summary_path = Path(os.environ.get("MATRIX_SUMMARY") or "matrix-summary.md")
    assets_file = Path(os.environ.get("RELEASE_ASSETS_FILE") or "release-assets.txt")
    build_scope = os.environ.get("BUILD_SCOPE", "")
    run_number = os.environ.get("SOURCE_RUN_NUMBER", "")

    if not artifacts_dir.is_dir():
        die(f"Matrix artifacts directory not found: {artifacts_dir}")

    artifact_dirs: list[Path] = []
    if (
        (artifacts_dir / "build-info.txt").is_file()
        and (artifacts_dir / "build-info.json").is_file()
        and (artifacts_dir / "zip-name.env").is_file()
    ):
        artifact_dirs.append(artifacts_dir)
    for child in sorted(artifacts_dir.iterdir(), key=lambda p: p.name):
        if child.is_dir() and (child / "zip-name.env").is_file():
            artifact_dirs.append(child)

    if not artifact_dirs:
        die(f"No matrix artifacts found in {artifacts_dir}")

    seen_zip_names: set[str] = set()
    verified_assets: list[str] = []
    detected_scope = ""

    for adir in artifact_dirs:
        artifact_name = adir.name
        m = RE_ARTIFACT_SCOPE.search(artifact_name)
        if m:
            artifact_scope = m.group(1)
        elif adir == artifacts_dir and build_scope in ALLOWED_BUILD_SCOPES:
            artifact_scope = build_scope
        else:
            die(f"Artifact name does not contain a valid build scope: {artifact_name}")

        if detected_scope and artifact_scope != detected_scope:
            die("Target run contains mixed build scopes")
        detected_scope = artifact_scope

        for req_name in ("build-info.txt", "build-info.json", "zip-name.env"):
            if not (adir / req_name).is_file():
                die(f"Missing {req_name} in {adir}")

        try:
            json.loads((adir / "build-info.json").read_text(encoding="utf-8"))
        except (json.JSONDecodeError, OSError):
            die(f"Invalid build-info.json in {adir}")

        zip_env_lines = (adir / "zip-name.env").read_text(encoding="utf-8", errors="replace").splitlines()
        zip_name_entries = [line for line in zip_env_lines if line.startswith("zip_name=")]
        if len(zip_name_entries) != 1:
            die(f"Expected one zip_name entry in {adir / 'zip-name.env'}")
        zip_name = zip_name_entries[0].split("=", 1)[1].rstrip("\r")
        if not RE_ZIP_NAME.match(zip_name):
            die(f"Invalid zip_name metadata in {adir}")
        if zip_name in seen_zip_names:
            die(f"Duplicate promoted ZIP name: {zip_name}")
        seen_zip_names.add(zip_name)

        zip_path = adir / zip_name
        checksum_path = adir / f"{zip_name}.sha256"
        if not zip_path.is_file() or not checksum_path.is_file():
            die(f"Missing ZIP or checksum for {zip_name}")

        artifact_zips = [p for p in adir.iterdir() if p.is_file() and p.name.endswith(".zip")]
        if len(artifact_zips) != 1:
            die(f"Expected exactly one flashable ZIP in {adir}")

        parts = checksum_path.read_text(encoding="utf-8", errors="replace").strip().split()
        if len(parts) != 2:
            die(f"Invalid checksum metadata for {zip_name}")
        expected_hash, expected_name = parts[0], parts[1].lstrip("*")
        if not RE_SHA256.match(expected_hash) or expected_name != zip_name:
            die(f"Invalid checksum metadata for {zip_name}")

        actual_hash = sha256_file(zip_path)
        if actual_hash != expected_hash.lower():
            die(f"Checksum mismatch for {zip_name}")

        print(f"{zip_name}: OK")
        verified_assets.append(str(zip_path.resolve()))

    if not verified_assets:
        die("No verified flashable ZIPs were selected")

    effective_scope = build_scope or detected_scope
    summary_text = generate_matrix_summary(
        artifacts_dir=artifacts_dir,
        summary_path=summary_path,
        build_scope=effective_scope,
        run_number=run_number,
        quiet=True,
    )

    notes_env = os.environ.get("RELEASE_NOTES_FILE", "")
    if notes_env:
        release_notes_path = Path(notes_env)
    elif summary_path.parent and str(summary_path.parent) != ".":
        release_notes_path = summary_path.parent / "matrix-summary-release.md"
    else:
        release_notes_path = Path("matrix-summary-release.md")

    release_notes = strip_cache_section(summary_text)
    companion_dir_str = os.environ.get("COMPANION_ARTIFACTS_DIR", "").strip()
    companion_assets: list[str] | None = None
    if companion_dir_str:
        companion_dir = Path(companion_dir_str)
        if companion_dir.is_dir():
            companion_assets, companion_section = _collect_companion_assets(companion_dir)
            if companion_section:
                release_notes = release_notes.rstrip("\n") + "\n" + companion_section
            companion_assets_file = Path(os.environ.get("COMPANION_ASSETS_FILE") or "companion-assets.txt")
            _write_lines_atomic(companion_assets_file, companion_assets)
            print(f"Prepared {len(companion_assets)} verified companion asset(s)")

    if RE_CACHE_LEAK.search(release_notes):
        die(f"Cache section leaked into release notes file {release_notes_path}")
    if release_notes_path.parent and str(release_notes_path.parent) != ".":
        release_notes_path.parent.mkdir(parents=True, exist_ok=True)
    release_notes_path.write_text(release_notes, encoding="utf-8", newline="\n")

    _write_lines_atomic(assets_file, verified_assets)

    print(f"Prepared {len(verified_assets)} verified release ZIP(s)")
    print(f"Release notes (no CI cache section): {release_notes_path}")
    return 0
