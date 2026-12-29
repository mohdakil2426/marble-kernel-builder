"""Source resolution, toolchain selection, input validation, and matrix generation."""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

from .common import (
    ALLOWED_BUILD_SCOPES,
    ALLOWED_LTO_MODES,
    ALLOWED_SUSFS_KERNEL_BRANCHES,
    ALLOWED_SUSFS_VERSIONS,
    ALLOWED_TOOLCHAINS,
    DEFAULT_KERNEL_SOURCE_ENV,
    DEFAULT_MANAGERS_JSON,
    DEFAULT_SOURCES_JSON,
    RE_REPO,
    RE_SUSFS_VER,
    REQUIRED_SUSFS_KERNEL_BRANCH,
    append_github_kv,
    derive_package_family,
    derive_susfs_kernel_branch,
    die,
    emit_error,
    emit_warning,
    is_valid_git_ref,
    load_env,
    load_json,
    manager_supports_susfs,
    read_kv,
    write_kv_env,
)

# ── resolve-source ───────────────────────────────────────────────────────────


def resolve_source(*, quiet: bool = False) -> dict[str, str]:
    if not DEFAULT_SOURCES_JSON.is_file():
        die(f"{DEFAULT_SOURCES_JSON} is missing")

    kernel_source = os.environ.get("KERNEL_SOURCE") or "melt"
    source_ref_override = os.environ.get("SOURCE_REF", "")
    env_file = Path(os.environ.get("KERNEL_SOURCE_ENV_FILE") or DEFAULT_KERNEL_SOURCE_ENV)

    presets = load_json(DEFAULT_SOURCES_JSON)
    if kernel_source not in presets:
        allowed = ", ".join(sorted(presets))
        emit_error(f"Unknown kernel_source preset: {kernel_source}")
        print(f"Allowed: {allowed}", file=sys.stderr)
        raise SystemExit(1)

    preset = presets[kernel_source]
    display = preset.get("display") or kernel_source
    author = preset.get("author") or display
    repo = preset.get("repo") or ""
    default_ref = preset.get("default_ref") or ""
    rom_label = preset.get("rom_label") or "HyperOS"
    rom_family = preset.get("rom_family") or ""
    rom_support = preset.get("rom_support") or ""
    defconfig_mode = preset.get("defconfig_mode") or ""
    defconfig = preset.get("defconfig") or ""
    base_defconfig = preset.get("base_defconfig") or ""
    fragments = preset.get("config_fragments") or []
    config_fragments = " ".join(str(x) for x in fragments)
    recommended_toolchain = preset.get("recommended_toolchain") or ""
    kernel_base = preset.get("kernel_base") or "android12-5.10"
    susfs_kernel_branch = derive_susfs_kernel_branch(kernel_base, preset.get("susfs_kernel_branch") or "")
    package_family = derive_package_family(rom_family)

    resolved_ref = source_ref_override or default_ref
    if not resolved_ref:
        die(f"kernel_source {kernel_source} has no default_ref and SOURCE_REF is empty")
    if not is_valid_git_ref(resolved_ref):
        die(f"SOURCE_REF contains invalid characters or git ref sequence: {resolved_ref!r}")

    if defconfig_mode == "single":
        if not defconfig:
            die(f"kernel_source {kernel_source} uses single defconfig_mode but has no defconfig")
    elif defconfig_mode == "gki_fragments":
        if not base_defconfig or not config_fragments:
            die(
                f"kernel_source {kernel_source} uses gki_fragments but base_defconfig/config_fragments are incomplete"
            )
    else:
        die(f"Unsupported defconfig_mode for {kernel_source}: {defconfig_mode}")

    if not repo or "/" not in repo:
        die(f"kernel_source {kernel_source} has invalid repo: {repo}")

    values = {
        "KERNEL_SOURCE": kernel_source,
        "KERNEL_SOURCE_DISPLAY": display,
        "KERNEL_SOURCE_AUTHOR": author,
        "SOURCE_REPO": repo,
        "SOURCE_REF": resolved_ref,
        "SUPPORTED_ROM_LABEL": rom_label,
        "ROM_FAMILY": rom_family,
        "ROM_SUPPORT": rom_support,
        "DEFCONFIG_MODE": defconfig_mode,
        "DEFCONFIG": defconfig,
        "BASE_DEFCONFIG": base_defconfig,
        "CONFIG_FRAGMENTS": config_fragments,
        "RECOMMENDED_TOOLCHAIN": recommended_toolchain,
        "KERNEL_BASE": kernel_base,
        "SUSFS_KERNEL_BRANCH": susfs_kernel_branch,
        "PACKAGE_FAMILY": package_family,
    }

    write_kv_env(env_file, values, quote=True)
    append_github_kv("GITHUB_ENV", values, require_exists=True)
    append_github_kv(
        "GITHUB_OUTPUT",
        {
            "source_repo": values["SOURCE_REPO"],
            "source_ref": values["SOURCE_REF"],
            "kernel_source": values["KERNEL_SOURCE"],
            "kernel_source_display": values["KERNEL_SOURCE_DISPLAY"],
        },
        require_exists=True,
    )

    if not quiet:
        print(f"Resolved kernel source preset '{kernel_source}' ({author})")
        print(f"  repo={repo}")
        print(f"  ref={resolved_ref}")
        print(f"  rom_label={rom_label}")
        print(f"  defconfig_mode={defconfig_mode}")
        if defconfig_mode == "single":
            print(f"  defconfig={defconfig}")
        else:
            print(f"  base_defconfig={base_defconfig}")
            print(f"  fragments={config_fragments}")
        if recommended_toolchain:
            print(f"  recommended_toolchain={recommended_toolchain}")
            selected_tc = os.environ.get("TOOLCHAIN", "")
            if selected_tc and selected_tc != recommended_toolchain:
                emit_warning(
                    f"kernel_source '{kernel_source}' recommends toolchain '{recommended_toolchain}' "
                    f"(selected: {selected_tc}). Older Android clang may fail on armv9 flags."
                )

    return values


def cmd_resolve_source(_args: argparse.Namespace) -> int:
    resolve_source(quiet=False)
    return 0


# ── resolve-toolchain ────────────────────────────────────────────────────────


def cmd_resolve_toolchain(_args: argparse.Namespace) -> int:
    env_file = Path(os.environ.get("KERNEL_SOURCE_ENV_FILE") or DEFAULT_KERNEL_SOURCE_ENV)
    req_source = os.environ.get("KERNEL_SOURCE", "")
    req_ref = os.environ.get("SOURCE_REF", "")
    ks_env: dict[str, str] = {}
    if env_file.is_file():
        existing = load_env(env_file)
        if existing and (not req_source or existing.get("KERNEL_SOURCE") == req_source) and (
            not req_ref or existing.get("SOURCE_REF") == req_ref
        ):
            ks_env = existing
    if not ks_env:
        ks_env = resolve_source(quiet=True)

    toolchain = os.environ.get("TOOLCHAIN", "")
    if not toolchain or toolchain == "auto":
        toolchain = ks_env.get("RECOMMENDED_TOOLCHAIN") or "android-r416183b"

    if toolchain not in ALLOWED_TOOLCHAINS:
        die(f"Unsupported TOOLCHAIN={toolchain}")

    print(f"TOOLCHAIN={toolchain}")
    append_github_kv("GITHUB_ENV", {"TOOLCHAIN": toolchain}, require_exists=False)
    return 0


# ── validate-inputs ──────────────────────────────────────────────────────────


def cmd_validate_inputs(_args: argparse.Namespace) -> int:
    if not DEFAULT_MANAGERS_JSON.is_file():
        die(f"{DEFAULT_MANAGERS_JSON} is missing")
    managers = load_json(DEFAULT_MANAGERS_JSON)

    manager = os.environ.get("MANAGER") or "none"
    enable_susfs = os.environ.get("ENABLE_SUSFS") or "false"
    build_scope = os.environ.get("BUILD_SCOPE") or "image-only"
    source_repo = os.environ.get("SOURCE_REPO", "")
    source_ref = os.environ.get("SOURCE_REF", "")
    kernel_source = os.environ.get("KERNEL_SOURCE", "")
    susfs_version = os.environ.get("SUSFS_VERSION") or "latest"
    susfs_kernel_branch = os.environ.get("SUSFS_KERNEL_BRANCH") or REQUIRED_SUSFS_KERNEL_BRANCH
    susfs_ref = os.environ.get("SUSFS_REF", "")
    susfs_expected_version = os.environ.get("SUSFS_EXPECTED_VERSION", "")
    manager_ref = os.environ.get("MANAGER_REF", "")
    lto = os.environ.get("LTO") or "thin"

    if manager not in managers:
        die(f"Unsupported manager: {manager}")

    expected_susfs_branch = ""
    if kernel_source:
        if not DEFAULT_SOURCES_JSON.is_file():
            die(f"{DEFAULT_SOURCES_JSON} is missing")
        sources = load_json(DEFAULT_SOURCES_JSON)
        if kernel_source not in sources:
            allowed = ", ".join(sorted(sources))
            emit_error(f"Unsupported kernel_source: {kernel_source}")
            print(f"Allowed: {allowed}", file=sys.stderr)
            return 1
        src_meta = sources[kernel_source]
        expected_susfs_branch = derive_susfs_kernel_branch(
            str(src_meta.get("kernel_base") or ""),
            str(src_meta.get("susfs_kernel_branch") or ""),
        )
        if bool(src_meta.get("in_tree_ksu")) and manager != "none":
            if os.environ.get("ALLOW_IN_TREE_KSU_CONFLICTS", "false") == "true":
                emit_warning(
                    f"{kernel_source} includes in-tree KernelSU; proceeding with external manager {manager} "
                    "because ALLOW_IN_TREE_KSU_CONFLICTS=true."
                )
            else:
                die(
                    f"{kernel_source} includes in-tree KernelSU and conflicts with external manager '{manager}'. "
                    "Choose manager 'none' or set ALLOW_IN_TREE_KSU_CONFLICTS=true to force."
                )

    if enable_susfs not in ("true", "false"):
        die(f"ENABLE_SUSFS must be true or false, got {enable_susfs}")

    if build_scope not in ALLOWED_BUILD_SCOPES:
        die(f"BUILD_SCOPE must be image-only or full, got {build_scope}")

    if lto not in ALLOWED_LTO_MODES:
        die(f"LTO must be none, thin, or full, got {lto}")

    if lto == "full":
        emit_warning(
            "LTO=full is memory-heavy on free GitHub-hosted runners (~7GiB). Prefer thin unless on high-RAM hosts."
        )
    if os.environ.get("MARBLE_DENY_FULL_LTO", "false") == "true" and lto == "full":
        die("LTO=full is denied by MARBLE_DENY_FULL_LTO=true")

    if not source_repo or not RE_REPO.match(source_repo):
        die(f"SOURCE_REPO must look like owner/repo, got {source_repo}")

    if not source_ref or not is_valid_git_ref(source_ref):
        die(f"SOURCE_REF contains invalid characters: {source_ref}")

    if enable_susfs == "true" and manager == "none":
        die("SUSFS requires a manager. Choose kernelsu-next, sukisu-nova, bakasu, or finasu.")

    if susfs_version not in ALLOWED_SUSFS_VERSIONS:
        die(f"SUSFS_VERSION must be latest, v2.4.0, v2.2.0, v2.1.0, or custom, got {susfs_version}")

    if enable_susfs == "true":
        meta = managers[manager]
        expected_ref = str(meta.get("susfs_ref") or "")
        display = str(meta.get("display") or manager)
        if not manager_supports_susfs(managers, manager):
            if manager == "kernelsu":
                die(
                    "Official tiann/KernelSU does not currently provide a SUSFS-integrated ref compatible with this builder. "
                    "Disable SUSFS or choose another official manager."
                )
            die(
                f"{display} does not support SUSFS in {DEFAULT_MANAGERS_JSON}. "
                "Disable SUSFS or choose a supported manager."
            )
        if manager_ref and manager_ref != expected_ref:
            die(f"{display} + SUSFS requires ref '{expected_ref}' (got '{manager_ref}')")
        if susfs_kernel_branch not in ALLOWED_SUSFS_KERNEL_BRANCHES:
            allowed_branches = ", ".join(ALLOWED_SUSFS_KERNEL_BRANCHES)
            die(
                f"Unsupported SUSFS_KERNEL_BRANCH={susfs_kernel_branch} (allowed: {allowed_branches})"
            )
        if expected_susfs_branch and susfs_kernel_branch != expected_susfs_branch:
            die(
                f"{kernel_source} requires SUSFS_KERNEL_BRANCH={expected_susfs_branch}, got {susfs_kernel_branch}"
            )
        if susfs_version == "custom" and not susfs_ref:
            die("custom SUSFS_VERSION requires SUSFS_REF as branch/tag/commit")
        if susfs_ref and not is_valid_git_ref(susfs_ref):
            die(f"SUSFS_REF contains invalid characters: {susfs_ref}")
        if susfs_version in ("v2.2.0", "v2.1.0") and manager in (
            "bakasu",
            "sukisu-nova",
            "kernelsu-next",
            "finasu",
        ):
            emit_warning(
                f"SUSFS_VERSION={susfs_version} predates KSU_SUSFS_PRIORITY_UID_FILTER; "
                f"latest upstream {manager} requires v2.4.0 or latest."
            )
        if susfs_expected_version and not RE_SUSFS_VER.match(susfs_expected_version):
            die(f"SUSFS_EXPECTED_VERSION must look like v2.4.0, got {susfs_expected_version}")

    print("Input validation passed")
    return 0


# ── matrix ───────────────────────────────────────────────────────────────────


def _expand_branch_selector(env_name: str, mapping: dict[str, list[str]], valid_label: str) -> list[str]:
    val = (os.environ.get(env_name, "none") or "none").strip() or "none"
    if val == "none":
        return []
    if val not in mapping:
        die(f"Invalid {env_name}='{val}' (expected {valid_label}).")
    return mapping[val]


SYNKAEON_6_6_REFS: dict[str, tuple[str, str]] = {
    # version_key -> (label_prefix, pinned_commit_sha_or_empty_for_default)
    "latest": ("synkaeon-6.6", ""),
    "6.6.164": ("synkaeon-6.6.164", "230ce68d6266d95254edbb172a9d2dc5a7e9f964"),
    "6.6.144": ("synkaeon-6.6.144", "c0f2be6804da8b26aa4fbabc32f6c4d5c06545c9"),
}


def _expand_synkaeon_selector(requested_source_ref: str) -> list[tuple[str, str, str]]:
    val = (os.environ.get("BUILD_SOURCE_SYNKAEON_6_6", "none") or "none").strip() or "none"
    if val == "none":
        return []
    if val == "all":
        if requested_source_ref:
            die(
                f"Cannot combine BUILD_SOURCE_SYNKAEON_6_6='all' with SOURCE_REF='{requested_source_ref}'. "
                "Select 'latest' or leave source_ref empty."
            )
        return [
            ("synkaeon-6.6", label, ref)
            for label, ref in SYNKAEON_6_6_REFS.values()
        ]
    if val not in SYNKAEON_6_6_REFS:
        die(
            f"Invalid BUILD_SOURCE_SYNKAEON_6_6='{val}' "
            "(expected none, latest, 6.6.164, 6.6.144, or all)."
        )
    label, pinned_ref = SYNKAEON_6_6_REFS[val]
    if pinned_ref and requested_source_ref:
        die(
            f"Cannot combine pinned BUILD_SOURCE_SYNKAEON_6_6='{val}' with SOURCE_REF='{requested_source_ref}'. "
            "Select 'latest' or leave source_ref empty."
        )
    return [("synkaeon-6.6", label, pinned_ref or requested_source_ref)]


def cmd_matrix(args: argparse.Namespace) -> int:
    if not DEFAULT_MANAGERS_JSON.is_file():
        die(f"{DEFAULT_MANAGERS_JSON} is missing")
    if not DEFAULT_SOURCES_JSON.is_file():
        die(f"{DEFAULT_SOURCES_JSON} is missing")

    managers = load_json(DEFAULT_MANAGERS_JSON)
    kernel_sources = load_json(DEFAULT_SOURCES_JSON)

    build_all_sources = os.environ.get("BUILD_SOURCE_ALL", "false") == "true"
    requested_source_ref = (os.environ.get("SOURCE_REF") or "").strip()

    selected_source_specs: list[tuple[str, str, str]] = []
    if build_all_sources:
        selected_source_specs = [(src, src, requested_source_ref) for src in kernel_sources.keys()]
    else:
        if os.environ.get("BUILD_SOURCE_MELT", "false") == "true":
            selected_source_specs.append(("melt", "melt", requested_source_ref))
        for src in _expand_branch_selector(
            "BUILD_SOURCE_LINEAGEOS_BRANCH",
            {
                "lineage-23.2": ["lineageos-23.2"],
                "lineage-24.0": ["lineageos-24.0"],
                "both": ["lineageos-23.2", "lineageos-24.0"],
            },
            "none, lineage-23.2, lineage-24.0, or both",
        ):
            selected_source_specs.append((src, src, requested_source_ref))
        if os.environ.get("BUILD_SOURCE_EVOLUTION_X", "false") == "true":
            selected_source_specs.append(("evolution-x", "evolution-x", requested_source_ref))
        selected_source_specs.extend(_expand_synkaeon_selector(requested_source_ref))
        for src in _expand_branch_selector(
            "BUILD_SOURCE_AOSP_PABLO_BRANCH",
            {
                "16": ["aosp-pablo-16"],
                "17": ["aosp-pablo-17"],
                "both": ["aosp-pablo-16", "aosp-pablo-17"],
            },
            "none, 16, 17, or both",
        ):
            selected_source_specs.append((src, src, requested_source_ref))

    if not selected_source_specs:
        die(
            "No kernel sources selected. Tick at least one src. checkbox or select a lineageos/synkaeon/aosp-pablo option."
        )

    selected_managers: list[str] = []
    for mgr_id in managers:
        env_key = "BUILD_" + mgr_id.upper().replace("-", "_")
        if os.environ.get(env_key, "false") == "true":
            selected_managers.append(mgr_id)

    if not selected_managers and os.environ.get("MANAGER"):
        fallback_mgr = os.environ["MANAGER"]
        if fallback_mgr in managers:
            selected_managers = [fallback_mgr]

    if not selected_managers:
        die("No managers selected. Enable at least one build_* manager checkbox.")

    enable_susfs = os.environ.get("ENABLE_SUSFS", "false") == "true"
    allow_in_tree_conflicts = os.environ.get("ALLOW_IN_TREE_KSU_CONFLICTS", "false") == "true"
    use_env_container = os.environ.get("USE_ENV_CONTAINER", "false").lower() == "true"
    requested_toolchain = (os.environ.get("TOOLCHAIN") or "auto").strip()
    repo_slug = ""
    if use_env_container:
        raw_repo = (os.environ.get("GITHUB_REPOSITORY") or "").strip()
        parts = raw_repo.split("/", 1)
        if len(parts) != 2 or not parts[0].strip() or not parts[1].strip():
            die("USE_ENV_CONTAINER=true requires GITHUB_REPOSITORY=owner/repo")
        repo_slug = f"{parts[0].strip().lower()}/{parts[1].strip().lower()}"

    include: list[dict[str, str]] = []
    grouped: dict[tuple[str, str], list[dict[str, str]]] = {}

    for source, label_prefix, source_ref in selected_source_specs:
        if source not in kernel_sources:
            die(f"Unknown kernel_source preset: {source}")
        source_has_in_tree_ksu = bool(kernel_sources[source].get("in_tree_ksu"))
        env_container_image = ""
        if use_env_container:
            eff_tc = (
                str(kernel_sources[source].get("recommended_toolchain") or "android-r416183b").strip()
                if requested_toolchain == "auto"
                else requested_toolchain
            )
            if eff_tc not in ("android-r416183b", "llvm-22.1.8"):
                die(f"Unsupported toolchain '{eff_tc}' for USE_ENV_CONTAINER=true")
            env_container_image = f"ghcr.io/{repo_slug}/marble-env-{eff_tc}:latest"
        for manager in selected_managers:
            if manager not in managers:
                die(f"Unknown manager preset: {manager}")
            if source_has_in_tree_ksu and manager != "none" and not allow_in_tree_conflicts:
                emit_warning(
                    f"{source} includes in-tree KernelSU; skipping external manager {manager}. "
                    "Set ALLOW_IN_TREE_KSU_CONFLICTS=true to force."
                )
                continue
            can_susfs = manager_supports_susfs(managers, manager)
            manager_susfs = enable_susfs and can_susfs
            if enable_susfs and not can_susfs:
                emit_warning(
                    f"{manager} does not support SUSFS in config/managers.json; building without SUSFS."
                )
            mgr_label = f"{manager}-susfs" if manager_susfs else manager
            source_susfs_branch = derive_susfs_kernel_branch(
                str(kernel_sources[source].get("kernel_base") or ""),
                str(kernel_sources[source].get("susfs_kernel_branch") or ""),
            )
            item = {
                "kernel_source": source,
                "source_ref": source_ref,
                "manager": manager,
                "enable_susfs": "true" if manager_susfs else "false",
                "susfs_kernel_branch": source_susfs_branch,
                "label": f"{label_prefix}-{mgr_label}",
                "cache_mode": "restore-only",
                "env_container_image": env_container_image,
            }
            include.append(item)
            grouped.setdefault((source, source_ref), []).append(item)

    if not include:
        die("No compatible (source, manager) pairs remain after skipping in-tree KernelSU conflicts.")

    seed_include: list[dict[str, str]] = []
    fanout_include: list[dict[str, str]] = []
    for items in grouped.values():
        # Prefer a SUSFS-enabled job as the per-source seed so the ~28 SUSFS-patched
        # files and susfs.c warm ccache/ThinLTO for all remaining SUSFS fanout jobs.
        seed_idx = next(
            (idx for idx, it in enumerate(items) if it["enable_susfs"] == "true"),
            next((idx for idx, it in enumerate(items) if it["manager"] == "none"), 0),
        )
        for idx, item in enumerate(items):
            if idx == seed_idx:
                item["cache_mode"] = "seed"
                seed_include.append(item)
            else:
                item["cache_mode"] = "restore-only"
                fanout_include.append(item)

    def _is_melt(item: dict[str, str]) -> bool:
        source = item["kernel_source"]
        rom_family = str(kernel_sources[source].get("rom_family") or "").strip().lower()
        if rom_family in ("melt", "hyperos"):
            return True
        if rom_family == "los":
            return False
        die(
            f"Unknown rom_family '{rom_family}' for kernel_source '{source}' "
            "(expected hyperos, melt, or los)"
        )
        return False

    seed_melt = [it for it in seed_include if _is_melt(it)]
    seed_los = [it for it in seed_include if not _is_melt(it)]
    fanout_melt = [it for it in fanout_include if _is_melt(it)]
    fanout_los = [it for it in fanout_include if not _is_melt(it)]

    matrix_json = json.dumps({"include": include}, separators=(",", ":"))
    seed_json = json.dumps({"include": seed_include}, separators=(",", ":"))
    fanout_json = json.dumps({"include": fanout_include}, separators=(",", ":"))
    seed_melt_json = json.dumps({"include": seed_melt}, separators=(",", ":"))
    fanout_melt_json = json.dumps({"include": fanout_melt}, separators=(",", ":"))
    seed_los_json = json.dumps({"include": seed_los}, separators=(",", ":"))
    fanout_los_json = json.dumps({"include": fanout_los}, separators=(",", ":"))

    has_fanout = "true" if fanout_include else "false"
    has_susfs = "true" if any(it["enable_susfs"] == "true" for it in include) else "false"
    susfs_kernel_branches = ",".join(
        sorted({it["susfs_kernel_branch"] for it in include if it["enable_susfs"] == "true"})
    )
    unique_managers = ",".join(sorted({it["manager"] for it in include if it["manager"] != "none"}))

    append_github_kv(
        "GITHUB_OUTPUT",
        {
            "matrix": matrix_json,
            "seed_matrix": seed_json,
            "fanout_matrix": fanout_json,
            "has_fanout": has_fanout,
            "seed_melt_matrix": seed_melt_json,
            "has_seed_melt": "true" if seed_melt else "false",
            "fanout_melt_matrix": fanout_melt_json,
            "has_fanout_melt": "true" if fanout_melt else "false",
            "seed_los_matrix": seed_los_json,
            "has_seed_los": "true" if seed_los else "false",
            "fanout_los_matrix": fanout_los_json,
            "has_fanout_los": "true" if fanout_los else "false",
            "has_susfs": has_susfs,
            "susfs_kernel_branches": susfs_kernel_branches,
            "unique_managers": unique_managers,
            "total_jobs": str(len(include)),
        },
        require_exists=False,
    )

    if args.print_seed:
        print(seed_json)
    elif args.print_fanout:
        print(fanout_json)
    else:
        print(matrix_json)
    return 0
