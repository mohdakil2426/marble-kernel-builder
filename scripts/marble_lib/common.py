"""Shared constants, regexes, config/env loaders, and formatting helpers."""

from __future__ import annotations

import hashlib
import json
import os
import re
import shlex
import sys
from pathlib import Path
from typing import Any

SUMMARY_CACHE_START = "<!-- marble-ci-cache-start -->"
SUMMARY_CACHE_END = "<!-- marble-ci-cache-end -->"

DEFAULT_MARBLE_ENV = Path("config/marble.env")
DEFAULT_SOURCES_JSON = Path("config/kernel-sources.json")
DEFAULT_MANAGERS_JSON = Path("config/managers.json")
DEFAULT_KERNEL_SOURCE_ENV = Path("release/kernel-source.env")
DEFAULT_RESOLVED_REFS_ENV = Path("release/resolved-refs.env")

ALLOWED_TOOLCHAINS = ("android-r416183b", "llvm-22.1.8")
ALLOWED_BUILD_SCOPES = ("image-only", "full")
ALLOWED_LTO_MODES = ("none", "thin", "full")
ALLOWED_SUSFS_VERSIONS = ("latest", "v2.4.0", "v2.2.0", "v2.1.0", "custom")
REQUIRED_SUSFS_KERNEL_BRANCH = "gki-android12-5.10"
ALLOWED_SUSFS_KERNEL_BRANCHES = ("gki-android12-5.10", "gki-android15-6.6")

REQUIRED_ZIP_ENTRIES = (
    "Image",
    "anykernel.sh",
    "banner",
    "LICENSE",
    "META-INF/com/google/android/update-binary",
    "META-INF/com/google/android/updater-script",
    "tools/ak3-core.sh",
    "tools/busybox",
    "tools/magiskboot",
)

MANAGER_METADATA_KEYS = (
    "manager_build_version_code",
    "manager_build_version_name",
    "manager_build_tag",
    "manager_signature_size",
    "manager_signature_hash",
    "manager_supported_line",
)

RE_REPO = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")
RE_REF = re.compile(r"^(?!-)[A-Za-z0-9._/-]+$")
RE_SUSFS_VER = re.compile(r"^v[0-9]+\.[0-9]+\.[0-9]+$")
RE_ZIP_NAME = re.compile(r"^[A-Za-z0-9._-]+\.zip$")
RE_ARTIFACT_SCOPE = re.compile(r"-(image-only|full)-r[0-9]+$")
RE_SHA256 = re.compile(r"^[a-fA-F0-9]{64}$")
RE_DIGITS = re.compile(r"^[0-9]+$")
RE_KVER_TRIPLE = re.compile(r"^([0-9]+\.[0-9]+)\.([0-9]+)$")
RE_CACHE_LEAK = re.compile(r"marble-ci-cache|^## .*Cache$", re.MULTILINE)
RE_IMAGE_TYPE = re.compile(r"ARM|aarch64|MSB|LSB|Linux|ELF", re.IGNORECASE)

RE_MGR_VERSION = re.compile(
    r"-- (?:KernelSU(?:-Next)?|SukiSU(?:-(?:Ultra|Nova))?|ReSukiSU|BakaSU|FinaSU) version:\s*(\d+)(?:\s+\[([^\]]+)\])?"
)
RE_MGR_CODE = re.compile(r"-- (?:ReSukiSU|BakaSU) version code:\s*(\d+)")
RE_MGR_NAME = re.compile(r"-- (?:(?:ReSukiSU|BakaSU) version name|KernelSU version full):\s*(.+)")
RE_MGR_TAG = re.compile(
    r"-- (?:KernelSU(?:-Next)?|SukiSU(?:-(?:Ultra|Nova))?|ReSukiSU|BakaSU|FinaSU) tag:\s*(.+)"
)
RE_MGR_SIG_SIZE = re.compile(
    r"-- (?:Custom )?(?:KernelSU(?:-Next)?|SukiSU(?:-(?:Ultra|Nova))?|ReSukiSU|BakaSU|FinaSU) Manager signature size:\s*(\S+)"
)
RE_MGR_SIG_HASH = re.compile(
    r"-- (?:Custom )?(?:KernelSU(?:-Next)?|SukiSU(?:-(?:Ultra|Nova))?|ReSukiSU|BakaSU|FinaSU) Manager signature hash:\s*([0-9a-fA-F]+)"
)
RE_MGR_SIG_LIST = re.compile(
    r"-- (?:Custom )?(?:KernelSU(?:-Next)?|SukiSU(?:-(?:Ultra|Nova))?|ReSukiSU|BakaSU|FinaSU) Manager signatures:\s*(\S+)"
)
RE_MGR_SUPPORTED = re.compile(r"-- Supported(?: Unofficial)? Managers?:\s*(.+)")

# ── Shared helpers ───────────────────────────────────────────────────────────


def emit_error(message: str) -> None:
    print(f"::error::{message}", file=sys.stderr)


def emit_warning(message: str) -> None:
    print(f"::warning::{message}", file=sys.stderr)


def die(message: str, code: int = 1) -> None:
    emit_error(message)
    raise SystemExit(code)


def load_json(path: str | Path) -> dict[str, Any]:
    with Path(path).open("r", encoding="utf-8") as fh:
        data = json.load(fh)
    if not isinstance(data, dict):
        die(f"Expected JSON object in {path}")
    return data


def _unquote_shell_value(raw: str) -> str:
    raw = raw.strip()
    if not raw:
        return ""
    try:
        parts = shlex.split(raw)
    except ValueError:
        return raw
    return parts[0] if len(parts) == 1 else raw


def read_kv(path: str | Path) -> dict[str, str]:
    values: dict[str, str] = {}
    file_path = Path(path)
    if not file_path.is_file():
        return values
    for raw in file_path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.rstrip("\r")
        if not line or line.lstrip().startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key.strip()] = value
    return values


def load_env(path: str | Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for key, raw_value in read_kv(path).items():
        values[key] = _unquote_shell_value(raw_value)
    return values


def write_kv_env(
    path: str | Path,
    values: dict[str, str],
    *,
    quote: bool = False,
    append: bool = False,
) -> None:
    target = Path(path)
    if target.parent and str(target.parent) != ".":
        target.parent.mkdir(parents=True, exist_ok=True)
    mode = "a" if append else "w"
    with target.open(mode, encoding="utf-8", newline="\n") as fh:
        for key, value in values.items():
            encoded = shlex.quote(value) if quote else value
            fh.write(f"{key}={encoded}\n")


def append_github_kv(
    env_var: str,
    values: dict[str, str],
    *,
    require_exists: bool = False,
) -> None:
    target_str = os.environ.get(env_var, "")
    if not target_str or target_str == "/dev/null":
        return
    target = Path(target_str)
    if require_exists:
        if not target.exists():
            return
    elif not target.exists() and not target.parent.exists():
        return
    with target.open("a", encoding="utf-8", newline="\n") as fh:
        for key, value in values.items():
            fh.write(f"{key}={value}\n")


def sanitize_token(value: str) -> str:
    cleaned = re.sub(r"[^A-Za-z0-9._-]+", "-", value or "")
    return cleaned.strip("-")


def short_commit(value: str) -> str:
    if not value or value == "unknown":
        return "unknown"
    return value[:7]


def format_kernel_base(info: dict[str, str]) -> str:
    explicit = (info.get("kernel_base") or "").strip()
    if explicit:
        return explicit
    kver = (info.get("kernel_version") or "").strip()
    if kver.startswith("6.6."):
        return "android15-6.6"
    if (info.get("kernel_source") or "").strip() == "synkaeon-6.6":
        return "android15-6.6"
    return "android12-5.10"


def derive_susfs_kernel_branch(kernel_base: str, explicit: str = "") -> str:
    if explicit and explicit.strip():
        return explicit.strip()
    base = (kernel_base or "").strip()
    if base.startswith("android15-6.6") or base.endswith("-6.6"):
        return "gki-android15-6.6"
    return REQUIRED_SUSFS_KERNEL_BRANCH


def format_zip_kernel_segment(kernel_base: str, kernel_version: str) -> str:
    kver = (kernel_version or "").strip()
    if not kver:
        return ""
    base = (kernel_base or "").strip()
    m = RE_KVER_TRIPLE.match(kver)
    if m:
        major_minor, sublevel = m.group(1), m.group(2)
        resolved_base = base or format_kernel_base({"kernel_version": kver})
        if resolved_base.endswith(f"-{major_minor}"):
            return sanitize_token(f"{resolved_base}-{sublevel}")
        return sanitize_token(f"{resolved_base}-{kver}")
    return sanitize_token(f"{base}-{kver}" if base else kver)


def is_valid_git_ref(ref: str) -> bool:
    """Validate a git ref string against empty values, newlines, leading '-', and invalid sequences."""
    if not ref or "\n" in ref or "\r" in ref:
        return False
    if ".." in ref or "//" in ref or "@{" in ref or ref.startswith("/") or ref.endswith("/") or ref.endswith(".lock"):
        return False
    return bool(RE_REF.match(ref))


def badge_encode(value: str) -> str:
    return value.replace(" ", "_").replace("#", "%23").replace("-", "--")


def format_byte_size(num_bytes: int | float) -> str:
    size = float(num_bytes)
    if size < 1024:
        return f"{int(size)}B"
    for unit in ("K", "M", "G", "T"):
        size /= 1024.0
        if size < 1024.0 or unit == "T":
            return f"{size:.1f}{unit}" if size < 10 else f"{size:.0f}{unit}"
    return f"{size:.0f}T"


def format_size(path: str | Path) -> str:
    file_path = Path(path)
    if not file_path.is_file():
        return "—"
    return format_byte_size(file_path.stat().st_size)


def sha256_file(path: str | Path) -> str:
    digest = hashlib.sha256()
    with Path(path).open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def strip_cache_section(text: str) -> str:
    lines = text.splitlines()
    out: list[str] = []
    skipping = False
    for line in lines:
        if SUMMARY_CACHE_START in line:
            skipping = True
            continue
        if skipping:
            if SUMMARY_CACHE_END in line:
                skipping = False
            continue
        out.append(line)
    return "\n".join(out) + ("\n" if text.endswith("\n") else "")


def resolve_kernel_version(kernel_dir: str | Path, explicit: str = "") -> str:
    if explicit:
        return sanitize_token(explicit)
    makefile = Path(kernel_dir) / "Makefile"
    if not makefile.is_file():
        return ""
    fields: dict[str, str] = {}
    for raw in makefile.read_text(encoding="utf-8", errors="replace").splitlines():
        m = re.match(r"^(VERSION|PATCHLEVEL|SUBLEVEL)\s*=\s*(\S+)", raw)
        if m:
            fields.setdefault(m.group(1), m.group(2).strip())
    maj = fields.get("VERSION", "")
    minor = fields.get("PATCHLEVEL", "")
    sub = fields.get("SUBLEVEL", "")
    if RE_DIGITS.match(maj) and RE_DIGITS.match(minor) and RE_DIGITS.match(sub):
        return f"{maj}.{minor}.{sub}"
    return ""


def load_managers_optional(path: Path = DEFAULT_MANAGERS_JSON) -> dict[str, Any]:
    if not path.is_file():
        return {}
    return load_json(path)


def manager_display_name(managers: dict[str, Any], name: str) -> str:
    entry = managers.get(name) or {}
    return str(entry.get("display") or name)


def manager_zip_token(managers: dict[str, Any], name: str) -> str:
    entry = managers.get(name) or {}
    return str(entry.get("zip_token") or sanitize_token(name))


def manager_app_url(managers: dict[str, Any], name: str) -> str:
    entry = managers.get(name) or {}
    return str(entry.get("app_url") or "")


def manager_supports_susfs(managers: dict[str, Any], name: str) -> bool:
    entry = managers.get(name) or {}
    return bool(entry.get("supports_susfs", False)) and bool(entry.get("susfs_ref"))


def derive_package_family(rom_family: str) -> str:
    return "LOS" if (rom_family or "").lower() == "los" else "MELT"


def quality_label_for(kernel_source: str, rom_family: str = "") -> str:
    if rom_family:
        return "los-experimental" if rom_family.lower() == "los" else "melt-stable-candidate"
    return "melt-stable-candidate" if (kernel_source or "melt") == "melt" else "los-experimental"


def format_ccache_hits(stats_file: Path | None) -> str:
    if not stats_file or not stats_file.is_file():
        return "n/a"
    lines = stats_file.read_text(encoding="utf-8", errors="replace").splitlines()
    for line in lines:
        if re.match(r"^\s+Hits:", line):
            return re.sub(r"^[^:]*:\s*", "", line)
    for line in lines:
        if re.search(r"hit rate|Hits:", line, re.IGNORECASE):
            return re.sub(r"^[^:]*:\s*", "", line)
    return "see ccache-stats.txt"


def emit_cache_section(
    ccache_hit: str,
    thinlto_hit: str,
    stats_file: Path | None,
    *,
    cache_backend: str = "",
    cache_restore_tier: str = "",
) -> list[str]:
    stats_text = (
        stats_file.read_text(encoding="utf-8", errors="replace").rstrip("\n")
        if stats_file and stats_file.is_file()
        else "(ccache-stats.txt not available)"
    )
    rows = [
        f"| 🗄️ **Cache backend** | `{cache_backend or 'unknown'}` |",
    ]
    if cache_restore_tier:
        rows.append(f"| 🎯 **Restore tier** | `{cache_restore_tier}` |")
    rows.extend(
        [
            f"| 📦 **ccache hit** | `{ccache_hit or 'unknown'}` |",
            f"| 🧵 **ThinLTO hit** | `{thinlto_hit or 'n/a'}` |",
        ]
    )
    return [
        SUMMARY_CACHE_START,
        "## 💾 Cache",
        "",
        "> CI diagnostics only — this section is **not** included in GitHub Release notes.",
        "",
        "| | |",
        "|:---|:---|",
        *rows,
        "",
        "### ccache -s",
        "",
        "```text",
        stats_text,
        "```",
        "",
        SUMMARY_CACHE_END,
        "",
    ]


def susfs_module_note() -> list[str]:
    return [
        "### SUSFS userspace module",
        "",
        "If this build includes **SUSFS**, flash the kernel ZIP **and** install a compatible SUSFS userspace module for your manager (for example [sidex15/susfs4ksu-module](https://github.com/sidex15/susfs4ksu-module/releases)). Kernel patches alone are not enough for full hide functionality.",
    ]


def read_artifact_info(artifact_dir: Path) -> dict[str, str]:
    """Read build metadata preferring build-info.json overlaid on build-info.txt."""
    info = read_kv(artifact_dir / "build-info.txt")
    json_path = artifact_dir / "build-info.json"
    if not json_path.is_file():
        return info
    try:
        data = json.loads(json_path.read_text(encoding="utf-8"))
    except (json.JSONDecodeError, OSError):
        return info
    if not isinstance(data, dict):
        return info

    src = data.get("source") or {}
    wf = data.get("workflow") or {}
    comp = data.get("compiler") or {}
    runner = data.get("runner") or {}
    cache = data.get("cache") or {}
    bld = data.get("build") or {}
    mgr = data.get("manager") or {}
    mgr_b = mgr.get("build") or {}
    susfs = data.get("susfs") or {}

    def overlay(key: str, value: Any) -> None:
        if value is None:
            return
        if isinstance(value, bool):
            info[key] = "true" if value else "false"
        elif isinstance(value, list):
            joined = ",".join(str(x) for x in value if str(x))
            if joined:
                info[key] = joined
        else:
            s = str(value)
            if s:
                info[key] = s

    overlay("source_repo", src.get("repo"))
    overlay("source_ref", src.get("ref"))
    overlay("source_commit", src.get("commit"))
    overlay("kernel_source", src.get("preset"))
    overlay("kernel_source_display", src.get("display"))
    overlay("kernel_source_author", src.get("author"))
    overlay("kernel_base", src.get("kernel_base"))
    overlay("rom_family", src.get("rom_family"))
    overlay("rom_support", src.get("rom_support"))
    overlay("supported_rom_label", src.get("supported_rom_label"))
    overlay("defconfig_mode", src.get("defconfig_mode"))
    overlay("defconfig", src.get("defconfig"))
    overlay("base_defconfig", src.get("base_defconfig"))
    if isinstance(src.get("config_fragments"), list) and src["config_fragments"]:
        info["config_fragments"] = " ".join(str(x) for x in src["config_fragments"])

    overlay("workflow_run", wf.get("run"))
    overlay("runner_image_os", wf.get("runner_image_os"))
    overlay("runner_image_version", wf.get("runner_image_version"))

    overlay("android_clang_version", comp.get("android_clang_version"))
    overlay("android_clang_commit", comp.get("android_clang_commit"))
    overlay("toolchain_digest", comp.get("toolchain_digest"))

    overlay("nproc", runner.get("nproc"))
    overlay("mem_total_gib", runner.get("mem_total_gib"))
    overlay("swap_gib", runner.get("swap_gib"))
    overlay("disk_available_before_build_gib", runner.get("disk_available_before_build_gib"))
    overlay("jobs_used", runner.get("jobs_used"))
    overlay("peak_rss_mb", runner.get("peak_rss_mb"))

    overlay("ccache_key", cache.get("ccache_key"))
    overlay("ccache_hit", cache.get("ccache_hit"))
    overlay("thinlto_cache_key", cache.get("thinlto_cache_key"))
    overlay("thinlto_cache_hit", cache.get("thinlto_cache_hit"))
    overlay("thinlto_cache_files", cache.get("thinlto_cache_files"))
    overlay("thinlto_cache_bytes", cache.get("thinlto_cache_bytes"))
    overlay("cache_backend", cache.get("backend"))
    overlay("cache_restore_tier", cache.get("restore_tier"))

    overlay("lto", bld.get("lto"))
    overlay("toolchain", bld.get("toolchain"))
    overlay("package_family", bld.get("package_family"))
    overlay("quality_channel", bld.get("quality_channel"))
    overlay("quality_label", bld.get("quality_label"))
    overlay("build_scope", bld.get("scope"))

    overlay("manager", mgr.get("name"))
    overlay("manager_repo", mgr.get("repo"))
    overlay("manager_ref", mgr.get("ref"))
    overlay("manager_commit", mgr.get("commit"))
    overlay("manager_tag", mgr.get("tag"))
    overlay("manager_version_code", mgr.get("version_code"))
    overlay("manager_version_method", mgr.get("version_method"))
    overlay("manager_setup_path", mgr.get("setup_path"))
    overlay("manager_build_version_code", mgr_b.get("version_code"))
    overlay("manager_build_version_name", mgr_b.get("version_name"))
    overlay("manager_build_tag", mgr_b.get("tag"))
    overlay("manager_signature_size", mgr_b.get("signature_size"))
    overlay("manager_signature_hash", mgr_b.get("signature_hash"))
    overlay("manager_supported_line", mgr_b.get("supported"))

    if "enabled" in susfs:
        overlay("enable_susfs", bool(susfs.get("enabled")))
    overlay("susfs_version", susfs.get("version"))
    overlay("susfs_kernel_branch", susfs.get("kernel_branch"))
    overlay("susfs_ref", susfs.get("ref"))
    overlay("susfs_commit", susfs.get("commit"))
    overlay("susfs_reported_version", susfs.get("reported_version"))
    overlay("susfs_url", susfs.get("url"))

    art = data.get("artifact") or {}
    overlay("anykernel3_commit", art.get("anykernel3_commit"))
    overlay("zip_size_bytes", art.get("zip_size_bytes"))
    return info
