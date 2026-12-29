"""Grouped multi-source / multi-manager matrix summary generator."""

from __future__ import annotations

import argparse
import datetime as dt
import os
import sys
from pathlib import Path
from typing import Any

from .common import (
    DEFAULT_MARBLE_ENV,
    SUMMARY_CACHE_END,
    SUMMARY_CACHE_START,
    badge_encode,
    die,
    emit_cache_section,
    emit_warning,
    format_byte_size,
    format_ccache_hits,
    format_kernel_base,
    format_size,
    load_env,
    load_managers_optional,
    manager_app_url,
    manager_display_name,
    read_artifact_info,
    read_kv,
    sha256_file,
    short_commit,
    susfs_module_note,
)

# ── matrix-summary ───────────────────────────────────────────────────────────


def _mgr_version_only(info: dict[str, str]) -> str:
    if (info.get("manager") or "") == "none":
        return "—"
    version = info.get("manager_build_version_name") or info.get("manager_build_tag") or info.get("manager_tag") or ""
    if version.endswith("@HEAD"):
        version = version[:-5]
    if not version and info.get("manager_commit"):
        version = short_commit(info["manager_commit"])
    return version or "unknown"


def _mgr_code_only(info: dict[str, str]) -> str:
    return info.get("manager_build_version_code") or info.get("manager_version_code") or "—"


def _mgr_version_label(info: dict[str, str]) -> str:
    version = _mgr_version_only(info)
    code = info.get("manager_build_version_code") or info.get("manager_version_code") or ""
    return f"{version} · code {code}" if code else version


def _discover_matrix_dirs(root: Path, *, require_json: bool = False) -> list[Path]:
    def is_valid(directory: Path) -> bool:
        if not (directory / "zip-name.env").is_file():
            return False
        if require_json:
            return (directory / "build-info.txt").is_file() and (directory / "build-info.json").is_file()
        return (directory / "build-info.txt").is_file() or (directory / "build-info.json").is_file()

    candidates: list[Path] = []
    if is_valid(root):
        candidates.append(root)
    for child in sorted(root.iterdir(), key=lambda p: p.name):
        if child.is_dir() and is_valid(child):
            candidates.append(child)
    return candidates


def _config_group_key(info: dict[str, str]) -> tuple[str, str, str, str, str]:
    return (
        info.get("kernel_source") or "melt",
        info.get("source_commit", ""),
        info.get("toolchain", ""),
        info.get("lto") or "thin",
        info.get("susfs_commit", ""),
    )


def _source_config_key(info: dict[str, str]) -> tuple[str, str, str, str]:
    return (
        info.get("kernel_source") or "melt",
        info.get("source_commit", ""),
        info.get("toolchain", ""),
        info.get("lto") or "thin",
    )


def _format_group_susfs_summary(group_recs: list[dict[str, Any]]) -> str:
    counts: dict[tuple[bool, str, str, str, str], int] = {}
    for rec in group_recs:
        r_info = rec["info"]
        enabled = r_info.get("enable_susfs") == "true"
        disp = (r_info.get("susfs_reported_version") or r_info.get("susfs_version") or "") if enabled else ""
        if enabled and disp:
            key = (
                True,
                disp,
                r_info.get("susfs_kernel_branch", ""),
                r_info.get("susfs_commit", ""),
                r_info.get("susfs_url", ""),
            )
        else:
            key = (False, "Disabled", "", "", "")
        counts[key] = counts.get(key, 0) + 1

    if len(counts) == 1:
        (enabled, disp, branch, commit, url) = next(iter(counts))
        if not enabled:
            return "Disabled"
        return f"`{disp}` · `{branch}` · [`{short_commit(commit)}`]({url})"

    disp_counts: dict[str, int] = {}
    for enabled, disp, _branch, _commit, _url in counts:
        if enabled:
            disp_counts[disp] = disp_counts.get(disp, 0) + 1

    ordered = sorted(counts.items(), key=lambda kv: (not kv[0][0], kv[0][1], kv[0][3]))
    parts: list[str] = []
    for (enabled, disp, _branch, commit, _url), cnt in ordered:
        unit = "build" if cnt == 1 else "builds"
        if enabled:
            if disp_counts.get(disp, 0) > 1 and commit:
                parts.append(f"`{disp}` (`{short_commit(commit)}`, {cnt} {unit})")
            else:
                parts.append(f"`{disp}` ({cnt} {unit})")
        else:
            parts.append(f"Disabled ({cnt} {unit})")
    return " · ".join(parts)


def _format_telemetry_cells(info: dict[str, str]) -> tuple[str, str, str]:
    jobs_raw = (info.get("jobs_used") or "").strip()
    jobs_cell = f"`{jobs_raw}`" if jobs_raw else "—"
    rss_raw = (info.get("peak_rss_mb") or "").strip()
    rss_cell = f"{rss_raw} MB" if rss_raw.isdigit() else "—"
    thin_bytes_raw = (info.get("thinlto_cache_bytes") or "").strip()
    thin_size_cell = (
        format_byte_size(int(thin_bytes_raw))
        if thin_bytes_raw.isdigit() and int(thin_bytes_raw) > 0
        else "—"
    )
    return jobs_cell, rss_cell, thin_size_cell


def _format_source_display(info: dict[str, str]) -> str:
    return info.get("kernel_source_display") or info.get("kernel_source") or "Melt"


def _format_zip_size(zip_path: Path, info: dict[str, str], *, missing_label: str = "—") -> str:
    if zip_path.is_file():
        return format_size(zip_path)
    raw_bytes = (info.get("zip_size_bytes") or "").strip()
    if raw_bytes.isdigit():
        return format_byte_size(int(raw_bytes))
    return missing_label


def _emit_empty_matrix_summary(
    *,
    summary_path: Path,
    build_scope: str,
    run_number: str,
    expected_jobs: int,
    reason: str,
    quiet: bool,
) -> str:
    builder_repo = os.environ.get("GITHUB_REPOSITORY") or "mohdakil2426/marble-kernel-builder"
    banner_ref = os.environ.get("GITHUB_SHA") or "main"
    banner_url = f"https://raw.githubusercontent.com/{builder_repo}/{banner_ref}/docs/assets/marble-banner.svg"
    build_date = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")
    run_id = os.environ.get("GITHUB_RUN_ID", "")
    workflow_run = f"https://github.com/{builder_repo}/actions/runs/{run_id}" if run_id else f"https://github.com/{builder_repo}/actions"

    if expected_jobs > 0:
        badge_text = f"0_of_{expected_jobs}_passed"
        result_line = f"> **0 of {expected_jobs} matrix builds passed ({expected_jobs} failed/missing).** {reason}"
    else:
        badge_text = "0_builds_passed"
        result_line = f"> **0 matrix builds passed.** {reason}"

    lines = [
        '<div align="center">',
        "",
        f'<img src="{banner_url}" alt="Marble Kernel" width="720" />',
        "",
        "<br/>",
        "",
        "# Marble Kernel · Matrix Build",
        "",
        "**Failed matrix CI run — no flashable artifacts were produced**",
        "",
        f"`marble` · `marblein` · `{build_scope}`",
        "",
        "<br/>",
        "",
        f"[![Matrix](https://img.shields.io/badge/Matrix-{badge_text}-E53935?logo=githubactions&logoColor=white)]({workflow_run})",
        f"[![Scope](https://img.shields.io/badge/Scope-{badge_encode(build_scope)}-2088FF)]({workflow_run})",
        "",
        "<br/>",
        "",
        f"🕐 **{build_date}** &nbsp;·&nbsp; 🔢 **Run #{run_number or 'unknown'}** &nbsp;·&nbsp; 🔗 **[View workflow]({workflow_run})**",
        "",
        "</div>",
        "",
        "---",
        "",
        "## ❌ Result",
        "",
        "> [!CAUTION]",
        result_line,
        "",
        "No flashable ZIP artifacts are available for this run.",
        "",
    ]
    content = "\n".join(lines)
    if summary_path.parent and str(summary_path.parent) != ".":
        summary_path.parent.mkdir(parents=True, exist_ok=True)
    summary_path.write_text(content, encoding="utf-8", newline="\n")
    if not quiet:
        sys.stdout.write(content)
    return content


def generate_matrix_summary(
    *,
    artifacts_dir: Path,
    summary_path: Path,
    build_scope: str,
    run_number: str,
    expected_jobs: int = 0,
    allow_empty: bool = False,
    quiet: bool = False,
) -> str:
    if not artifacts_dir.is_dir():
        if allow_empty:
            return _emit_empty_matrix_summary(
                summary_path=summary_path,
                build_scope=build_scope,
                run_number=run_number,
                expected_jobs=expected_jobs,
                reason=f"Artifacts directory not found: `{artifacts_dir}`.",
                quiet=quiet,
            )
        die(f"Matrix artifacts directory not found: {artifacts_dir}")

    artifact_dirs = _discover_matrix_dirs(artifacts_dir, require_json=False)
    if not artifact_dirs:
        if allow_empty:
            return _emit_empty_matrix_summary(
                summary_path=summary_path,
                build_scope=build_scope,
                run_number=run_number,
                expected_jobs=expected_jobs,
                reason=f"No matrix flash artifact metadata found in `{artifacts_dir}`.",
                quiet=quiet,
            )
        die(f"No matrix flash artifact metadata found in {artifacts_dir}")

    marble_env = load_env(DEFAULT_MARBLE_ENV)
    managers = load_managers_optional()
    anykernel_ref = marble_env.get("ANYKERNEL3_REF", "")

    records: list[dict[str, Any]] = []
    groups: dict[tuple[str, str, str, str, str], list[dict[str, Any]]] = {}
    source_groups: dict[tuple[str, str, str, str], list[dict[str, Any]]] = {}
    unique_source_ids: dict[str, dict[str, str]] = {}
    unique_rom_supports: list[str] = []

    for adir in artifact_dirs:
        info = read_artifact_info(adir)
        zip_env = read_kv(adir / "zip-name.env")
        rec = {
            "dir": adir,
            "info": info,
            "zip_name": zip_env.get("zip_name", ""),
        }
        records.append(rec)
        gkey = _config_group_key(info)
        groups.setdefault(gkey, []).append(rec)
        source_groups.setdefault(_source_config_key(info), []).append(rec)
        ks_id = info.get("kernel_source") or "melt"
        unique_source_ids.setdefault(ks_id, info)
        r_sup = info.get("rom_support", "")
        if r_sup and r_sup not in unique_rom_supports:
            unique_rom_supports.append(r_sup)

    multi_group = len(groups) > 1
    build_count = len(records)
    source_count = len(unique_source_ids)
    is_partial = expected_jobs > build_count
    missing_count = (expected_jobs - build_count) if is_partial else 0
    total_expected = expected_jobs if is_partial else build_count

    first = records[0]["info"]
    workflow_run = first.get("workflow_run", "")
    builder_repo = os.environ.get("GITHUB_REPOSITORY") or "mohdakil2426/marble-kernel-builder"
    banner_ref = os.environ.get("GITHUB_SHA") or "main"
    banner_url = f"https://raw.githubusercontent.com/{builder_repo}/{banner_ref}/docs/assets/marble-banner.svg"
    build_date = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")

    lto_values = sorted({r["info"].get("lto") or "thin" for r in records})
    lto_badge_val = lto_values[0] if len(lto_values) == 1 else "mixed"

    susfs_records = [r["info"] for r in records if r["info"].get("enable_susfs") == "true"]
    any_susfs = bool(susfs_records)
    susfs_displays = sorted(
        {(i.get("susfs_reported_version") or i.get("susfs_version") or "") for i in susfs_records if (i.get("susfs_reported_version") or i.get("susfs_version"))}
    )
    if not any_susfs:
        susfs_badge_url = "https://img.shields.io/badge/SUSFS-Disabled-757575?logo=gitlab&logoColor=white"
        susfs_badge_link = "https://gitlab.com/simonpunk/susfs4ksu"
    elif len(susfs_displays) == 1:
        susfs_badge_url = (
            f"https://img.shields.io/badge/SUSFS-{badge_encode(susfs_displays[0])}-FF6D00?logo=gitlab&logoColor=white"
        )
        susfs_badge_link = susfs_records[0].get("susfs_url") or "https://gitlab.com/simonpunk/susfs4ksu"
    else:
        susfs_badge_url = "https://img.shields.io/badge/SUSFS-mixed-FF6D00?logo=gitlab&logoColor=white"
        susfs_badge_link = susfs_records[0].get("susfs_url") or "https://gitlab.com/simonpunk/susfs4ksu"

    if is_partial:
        manager_badge_url = (
            f"https://img.shields.io/badge/Matrix-{build_count}_of_{total_expected}_passed-FF9800"
            "?logo=githubactions&logoColor=white"
        )
    else:
        manager_badge_url = (
            f"https://img.shields.io/badge/Matrix-{build_count}_builds_passed-4CAF50"
            "?logo=githubactions&logoColor=white"
        )
    device_badge_url = "https://img.shields.io/badge/Device-Poco_F5_%2F_RN12_Turbo-EF5350"
    scope_badge_url = f"https://img.shields.io/badge/Scope-{badge_encode(build_scope)}-2088FF"
    lto_badge_url = f"https://img.shields.io/badge/LTO-{badge_encode(lto_badge_val)}-9C27B0"
    device_link = (
        f"https://github.com/{first.get('source_repo', '')}"
        if not multi_group and first.get("source_repo")
        else f"https://github.com/{builder_repo}"
    )

    lines: list[str] = [
        '<div align="center">',
        "",
        f'<img src="{banner_url}" alt="Marble Kernel" width="720" />',
        "",
        "<br/>",
        "",
        "# Marble Kernel · Matrix Build",
        "",
        (
            "**Partial summary for a multi-manager CI run**"
            if is_partial
            else "**Combined summary for a successful multi-manager CI run**"
        ),
        "",
        f"`marble` · `marblein` · `{build_scope}`",
        "",
        "<br/>",
        "",
        f"[![Matrix]({manager_badge_url})]({workflow_run})",
        f"[![LTO]({lto_badge_url})]({workflow_run})",
        f"[![SUSFS]({susfs_badge_url})]({susfs_badge_link})",
        f"[![Device]({device_badge_url})]({device_link})",
        f"[![Scope]({scope_badge_url})]({workflow_run})",
        "",
        "<br/>",
        "",
        f"🕐 **{build_date}** &nbsp;·&nbsp; 🔢 **Run #{run_number or 'unknown'}** &nbsp;·&nbsp; 🔗 **[View workflow]({workflow_run})**",
        "",
        "</div>",
        "",
        "---",
        "",
        "## ⚠️ Result" if is_partial else "## ✅ Result",
        "",
        "> [!WARNING]" if is_partial else "> [!NOTE]",
    ]

    if multi_group:
        if is_partial:
            if source_count > 1:
                lines.append(
                    f"> **{build_count} of {total_expected} matrix builds passed ({missing_count} failed/missing) across {source_count} kernel sources ({len(groups)} build configurations).**"
                )
            else:
                lines.append(
                    f"> **{build_count} of {total_expected} matrix builds passed ({missing_count} failed/missing) across {len(groups)} build configurations.**"
                )
        elif source_count > 1:
            lines.append(
                f"> **{build_count} of {build_count} matrix builds passed across {source_count} kernel sources ({len(groups)} build configurations).**"
            )
        else:
            lines.append(
                f"> **{build_count} of {build_count} matrix builds passed across {len(groups)} build configurations.**"
            )
        lines.extend(
            [
                "",
                "| Source | Manager | Version | Code | SUSFS | Build | Size |",
                "|:---|:---|:---|:---:|:---:|:---:|:---:|",
            ]
        )
    else:
        if is_partial:
            result_msg = (
                f"> **{build_count} of {total_expected} manager builds passed ({missing_count} failed/missing).** "
                "Every ZIP below was compiled from the **same** kernel commit, the **same** toolchain and the **same** SUSFS commit — they differ *only* by root manager."
            )
        else:
            result_msg = (
                f"> **{build_count} of {build_count} manager builds passed.** "
                "Every ZIP below was compiled from the **same** kernel commit, the **same** toolchain and the **same** SUSFS commit — they differ *only* by root manager."
            )
        lines.extend(
            [
                result_msg,
                "",
                "| Manager | Version | Code | SUSFS | Build | Size |",
                "|:---|:---|:---:|:---:|:---:|:---:|",
            ]
        )

    for rec in records:
        info = rec["info"]
        mgr_name = info.get("manager", "")
        display = manager_display_name(managers, mgr_name)
        ver_cell = _mgr_version_only(info)
        code_cell = _mgr_code_only(info)
        susfs_cell = "🛡️ on" if info.get("enable_susfs") == "true" else "—"
        size_cell = _format_zip_size(rec["dir"] / rec["zip_name"], info)
        if multi_group:
            src_name = _format_source_display(info)
            lines.append(
                f"| **{src_name}** | **{display}** | `{ver_cell}` | `{code_cell}` | {susfs_cell} | ✅ passed | {size_cell} |"
            )
        else:
            lines.append(f"| **{display}** | `{ver_cell}` | `{code_cell}` | {susfs_cell} | ✅ passed | {size_cell} |")

    lines.extend(
        [
            "",
            "---",
            "",
            "## 🎯 Which ZIP do I flash?",
            "",
            "> [!IMPORTANT]",
            "> **Pick exactly one.** These are alternative kernels, not components of a set. Flashing a second one simply replaces the first.",
            "",
        ]
    )
    if multi_group:
        lines.extend(
            [
                "| Target ROM | Kernel Source | Manager | Flash this ZIP | Then install |",
                "|:---|:---|:---|:---|:---|",
            ]
        )
    else:
        lines.extend(
            [
                "| If you want | Flash this ZIP | Then install |",
                "|:---|:---|:---|",
            ]
        )

    for rec in records:
        info = rec["info"]
        mgr_name = info.get("manager", "")
        display = manager_display_name(managers, mgr_name)
        ver_cell = _mgr_version_only(info)
        app_url = manager_app_url(managers, mgr_name)
        zip_name = rec["zip_name"]
        if multi_group:
            src_name = _format_source_display(info)
            r_support = info.get("rom_support") or "Universal"
            if mgr_name == "none":
                lines.append(
                    f"| {r_support} | **{src_name}** | **No root** | `{zip_name}` | nothing — this build has no manager |"
                )
            elif app_url:
                lines.append(
                    f"| {r_support} | **{src_name}** | **{display}** `{ver_cell}` | `{zip_name}` | [{display} app]({app_url}) |"
                )
            else:
                lines.append(
                    f"| {r_support} | **{src_name}** | **{display}** `{ver_cell}` | `{zip_name}` | the {display} manager app |"
                )
        else:
            if mgr_name == "none":
                lines.append(
                    f"| **No root** — clean baseline kernel | `{zip_name}` | nothing — this build has no manager |"
                )
            elif app_url:
                lines.append(f"| **{display}** `{ver_cell}` | `{zip_name}` | [{display} app]({app_url}) |")
            else:
                lines.append(f"| **{display}** `{ver_cell}` | `{zip_name}` | the {display} manager app |")

    lines.extend(
        [
            "",
            "---",
            "",
            "## ⚠️ Before you flash",
            "",
            "> [!CAUTION]",
            "> Custom kernels can bootloop or cause data loss. Artifacts are provided **as-is**.",
            "",
            "| | Check |",
            "|:---:|:---|",
        ]
    )
    if unique_rom_supports:
        if len(unique_rom_supports) == 1:
            lines.append(
                f"| 🟠 | **{unique_rom_supports[0]}** — flashing across ROM families is the most common way to bootloop this device |"
            )
        else:
            joined = " · ".join(f"**{r}**" for r in unique_rom_supports)
            lines.append(
                f"| 🟠 | Match ROM family ({joined}) — flashing across ROM families is the most common way to bootloop this device |"
            )
    lines.extend(
        [
            "| 📱 | **Poco F5** (`marblein`) or **Redmi Note 12 Turbo** (`marble`) only |",
            "| 🔓 | Unlocked bootloader required |",
            "| 💾 | Back up `boot.img` from the **same** ROM / firmware, stored **off-device** |",
            "| 🧩 | Match **device + ROM** to the build you flash |",
            "| ✅ | Verify **SHA-256** before flashing |",
            "",
            "---",
            "",
            "## ⚙️ Matrix configuration",
            "",
        ]
    )

    if not multi_group:
        lines.extend(
            [
                "| | |",
                "|:---|:---|",
                "| 📱 **Device** | Poco F5 (`marblein`) · Redmi Note 12 Turbo (`marble`) |",
            ]
        )
        _append_group_config_rows(
            lines,
            first,
            build_scope,
            build_count,
            expected_count=total_expected if is_partial else None,
        )
    else:
        result_cell = (
            f"⚠️ **{build_count} / {total_expected}** matrix builds passed ({missing_count} failed/missing)"
            if is_partial
            else f"**{build_count} / {build_count}** matrix builds passed"
        )
        lines.extend(
            [
                "| | |",
                "|:---|:---|",
                "| 📱 **Device** | Poco F5 (`marblein`) · Redmi Note 12 Turbo (`marble`) |",
                f"| 🛠️ **Build scope** | `{build_scope}` |",
                f"| 🧬 **Sources / configs** | **{source_count}** source(s) · **{len(source_groups)}** source configuration(s) |",
                f"| {'⚠️' if is_partial else '✅'} **Result** | {result_cell} |",
                "",
            ]
        )
        for group_recs in source_groups.values():
            g_info = group_recs[0]["info"]
            g_title = _format_source_display(g_info)
            g_id = g_info.get("kernel_source") or "melt"
            g_tc = g_info.get("toolchain") or "unknown"
            g_lto = g_info.get("lto") or "thin"
            lines.extend(
                [
                    f"### {g_title} (`{g_id}` · `{g_tc}` · LTO `{g_lto}`)",
                    "",
                    "| | |",
                    "|:---|:---|",
                ]
            )
            _append_group_config_rows(
                lines,
                g_info,
                build_scope,
                len(group_recs),
                row_label="builds",
                susfs_summary=_format_group_susfs_summary(group_recs),
            )
            lines.append("")

    lines.extend(["", "---", "", SUMMARY_CACHE_START, "## 💾 Cache", ""])
    lines.append("> CI diagnostics only — this section is **not** included in GitHub Release notes.")
    lines.append("")
    if multi_group:
        lines.extend(
            [
                "| Source | Manager | Backend | Restore tier | ccache | ThinLTO | Hit rate | Jobs | Peak RSS | ThinLTO size |",
                "|:---|:---|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|",
            ]
        )
    else:
        lines.extend(
            [
                "| Manager | Backend | Restore tier | ccache | ThinLTO | Hit rate | Jobs | Peak RSS | ThinLTO size |",
                "|:---|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|",
            ]
        )
    for rec in records:
        info = rec["info"]
        display = manager_display_name(managers, info.get("manager", ""))
        backend = info.get("cache_backend") or "unknown"
        tier = info.get("cache_restore_tier") or "unknown"
        ccache = info.get("ccache_hit") or "unknown"
        thin = info.get("thinlto_cache_hit") or "n/a"
        rate = format_ccache_hits(rec["dir"] / "ccache-stats.txt")
        jobs_cell, rss_cell, thin_size_cell = _format_telemetry_cells(info)
        if multi_group:
            src_name = _format_source_display(info)
            lines.append(
                f"| **{src_name}** | **{display}** | `{backend}` | `{tier}` | `{ccache}` | `{thin}` | {rate} | {jobs_cell} | {rss_cell} | {thin_size_cell} |"
            )
        else:
            lines.append(
                f"| **{display}** | `{backend}` | `{tier}` | `{ccache}` | `{thin}` | {rate} | {jobs_cell} | {rss_cell} | {thin_size_cell} |"
            )
    lines.append("")
    build_word = "build" if len(records) == 1 else "builds"
    lines.extend(
        [
            "<details>",
            f"<summary><b>ccache -s details ({len(records)} {build_word})</b></summary>",
            "",
        ]
    )
    for rec in records:
        info = rec["info"]
        display = manager_display_name(managers, info.get("manager", ""))
        heading = f"{_format_source_display(info)} / {display}" if multi_group else display
        stats_file = rec["dir"] / "ccache-stats.txt"
        stats_text = (
            stats_file.read_text(encoding="utf-8", errors="replace").rstrip("\n")
            if stats_file.is_file()
            else "(ccache-stats.txt not available)"
        )
        lines.extend([f"### ccache -s — {heading}", "", "```text", stats_text, "```", ""])
    lines.extend(["</details>", ""])
    lines.extend([SUMMARY_CACHE_END, "---", "", "## 🔑 Managers", ""])

    if multi_group:
        lines.extend(
            [
                "| Source | Manager | Version | Code | SUSFS | Status |",
                "|:---|:---|:---|:---:|:---:|:---:|",
            ]
        )
    else:
        lines.extend(
            [
                "| Manager | Version | Code | SUSFS | Status |",
                "|:---|:---|:---:|:---:|:---:|",
            ]
        )
    for rec in records:
        info = rec["info"]
        display = manager_display_name(managers, info.get("manager", ""))
        ver_cell = _mgr_version_only(info)
        code_cell = _mgr_code_only(info)
        susfs_cell = "✅" if info.get("enable_susfs") == "true" else "—"
        if multi_group:
            lines.append(
                f"| **{_format_source_display(info)}** | **{display}** | `{ver_cell}` | `{code_cell}` | {susfs_cell} | ✅ Passed |"
            )
        else:
            lines.append(f"| **{display}** | `{ver_cell}` | `{code_cell}` | {susfs_cell} | ✅ Passed |")
    lines.append("")

    for rec in records:
        info = rec["info"]
        mgr_name = info.get("manager", "")
        display = manager_display_name(managers, mgr_name)
        ver_label = _mgr_version_label(info)
        src_prefix = f"{_format_source_display(info)} · " if multi_group else ""
        mgr_repo = info.get("manager_repo", "")
        mgr_ref = info.get("manager_ref", "")
        mgr_commit = info.get("manager_commit", "")
        build_name = info.get("manager_build_version_name", "")
        build_tag = info.get("manager_build_tag") or info.get("manager_tag", "")
        build_code = info.get("manager_build_version_code") or info.get("manager_version_code", "")
        sig_size = info.get("manager_signature_size", "")
        sig_hash = info.get("manager_signature_hash", "")
        supported_line = info.get("manager_supported_line", "")
        app_url = manager_app_url(managers, mgr_name)

        lines.extend(
            [
                "<details>",
                f"<summary><b>{src_prefix}{display}</b> — {ver_label} · ✅ Passed</summary>",
                "",
                "<br/>",
                "",
                "| | |",
                "|:---|:---|",
            ]
        )
        if multi_group:
            lines.append(
                f"| 👤 **Source** | {_format_source_display(info)} (`{info.get('kernel_source') or 'melt'}`) |"
            )
        if mgr_repo:
            lines.append(f"| 📁 **Repository** | [`{mgr_repo} @ {mgr_ref}`](https://github.com/{mgr_repo}) |")
        if build_name:
            lines.append(f"| 🏷️ **Version name** | `{build_name}` |")
        if build_tag:
            lines.append(f"| 🔖 **Version** | `{build_tag}` |")
        if build_code:
            lines.append(f"| 🔢 **Version code** | `{build_code}` |")
        if mgr_repo and mgr_commit:
            lines.append(
                f"| 🔗 **Commit** | [`{short_commit(mgr_commit)}`](https://github.com/{mgr_repo}/commit/{mgr_commit}) |"
            )
        lines.append(f"| 📦 **Flashable ZIP** | `{rec['zip_name']}` |")
        if sig_size:
            lines.append(f"| ✍️ **Signature size** | `{sig_size}` |")
        if sig_hash:
            lines.append(f"| 🧾 **Signature hash** | `{sig_hash}` |")
        if supported_line:
            lines.append(f"| 🤝 **Supported managers** | {supported_line.replace(',', ', ')} |")
        if mgr_name == "kernelsu-next" and info.get("enable_susfs") == "true":
            lines.append(
                "| 📌 **Ref policy** | Non-SUSFS builds use official `KernelSU-Next/KernelSU-Next@dev` · SUSFS builds use `pershoot/dev-susfs` |"
            )
        if app_url:
            lines.append(f"| 📦 **App** | [Manager releases]({app_url}) |")
        lines.extend(["", "</details>", ""])

    lines.extend(["---", "", "## 🛡️ SUSFS", ""])
    if any_susfs:
        unique_susfs: dict[tuple[str, str, str, str], None] = {}
        for s_info in susfs_records:
            disp = s_info.get("susfs_reported_version") or s_info.get("susfs_version") or ""
            unique_susfs[(disp, s_info.get("susfs_kernel_branch", ""), s_info.get("susfs_commit", ""), s_info.get("susfs_url", ""))] = None
        if len(unique_susfs) == 1:
            disp, branch, commit, url = next(iter(unique_susfs))
            lines.extend(
                [
                    "| | |",
                    "|:---|:---|",
                    f"| 🏷️ **Version** | `{disp}` |",
                    f"| 🌿 **Kernel branch** | `{branch}` |",
                ]
            )
            if commit:
                lines.append(f"| 🔗 **Commit** | [`{short_commit(commit)}`]({url}) |")
            lines.extend(
                [
                    "| ✅ **Kconfig verified** | `CONFIG_KSU=y` · `CONFIG_KSU_SUSFS=y` |",
                    "| 📦 **Userspace module** | [sidex15/susfs4ksu-module](https://github.com/sidex15/susfs4ksu-module/releases) |",
                    "",
                ]
            )
        else:
            lines.extend(
                [
                    "| Version | Kernel branch | Commit |",
                    "|:---|:---|:---|",
                ]
            )
            for disp, branch, commit, url in unique_susfs:
                commit_cell = f"[`{short_commit(commit)}`]({url})" if commit else "—"
                lines.append(f"| `{disp}` | `{branch}` | {commit_cell} |")
            lines.extend(
                [
                    "",
                    "| ✅ **Kconfig verified** | `CONFIG_KSU=y` · `CONFIG_KSU_SUSFS=y` |",
                    "| 📦 **Userspace module** | [sidex15/susfs4ksu-module](https://github.com/sidex15/susfs4ksu-module/releases) |",
                    "",
                ]
            )
        lines.extend(susfs_module_note())
    else:
        lines.append("SUSFS is not enabled for this matrix.")

    lines.extend(["", "---", "", "## 📦 Artifacts & checksums", ""])
    if multi_group:
        lines.extend(
            [
                "| Source | Manager | File | Size | SHA-256 |",
                "|:---|:---|:---|:---:|:---|",
            ]
        )
    else:
        lines.extend(
            [
                "| Manager | File | Size | SHA-256 |",
                "|:---|:---|:---:|:---|",
            ]
        )
    for rec in records:
        info = rec["info"]
        display = manager_display_name(managers, info.get("manager", ""))
        zip_path = rec["dir"] / rec["zip_name"]
        if zip_path.is_file():
            zip_size = format_size(zip_path)
            zip_sha = sha256_file(zip_path)
        else:
            zip_size = _format_zip_size(zip_path, info, missing_label="missing")
            zip_sha = "missing"
        if multi_group:
            lines.append(
                f"| {_format_source_display(info)} | {display} | `{rec['zip_name']}` | {zip_size} | `{zip_sha}` |"
            )
        else:
            lines.append(f"| {display} | `{rec['zip_name']}` | {zip_size} | `{zip_sha}` |")

    lines.extend(
        [
            "",
            "Each artifact also carries `build-info.txt`, `build-info.json`, `summary.md`, `zip-audit.txt` and `ccache-stats.txt`.",
            "",
            "---",
            "",
            "## 🔁 Reproduce this build",
            "",
            "Every resolved input, in one block. Same values in → byte-identical `Image` out.",
            "",
            "```yaml",
        ]
    )

    if not multi_group:
        _append_repro_yaml(lines, first, records, build_scope, anykernel_ref, indent="")
    else:
        lines.append("groups:")
        for group_recs in groups.values():
            lines.append("  -")
            _append_repro_yaml(lines, group_recs[0]["info"], group_recs, build_scope, anykernel_ref, indent="    ")

    lines.extend(
        [
            "```",
            "",
            f"🔏 **Provenance** — every ZIP carries an OIDC-backed [artifact attestation](https://github.com/{builder_repo}/attestations). Verify a download with:",
            "",
            "```bash",
            f"gh attestation verify <zip> --repo {builder_repo}",
            "```",
            "",
            "---",
            "",
            "## 📲 Installation",
            "",
            "<details>",
            "<summary><b>Prerequisites</b></summary>",
            "",
            "<br/>",
            "",
            "- 🔓 Unlocked bootloader",
            "- 📱 Poco F5 (`marblein`) or Redmi Note 12 Turbo (`marble`) only",
            "- 🧩 Kernel build that matches your **device + ROM**",
            "- 💾 Original `boot.img` from the same ROM/firmware stored **off-device**",
            "- 🧵 Free runners: avoid many parallel LOS+LLVM jobs; prefer `lto=thin`",
        ]
    )
    seen_app_mgrs: set[str] = set()
    for rec in records:
        mgr_name = rec["info"].get("manager", "")
        if mgr_name in seen_app_mgrs:
            continue
        seen_app_mgrs.add(mgr_name)
        display = manager_display_name(managers, mgr_name)
        app_url = manager_app_url(managers, mgr_name)
        if mgr_name != "none" and app_url:
            lines.append(f"- 📦 [{display} manager app]({app_url}) for the {display} ZIP")
    if any_susfs:
        ver_note = f"`{susfs_displays[0]}`" if len(susfs_displays) == 1 else "your build's SUSFS version"
        lines.append(
            f"- 🛡️ [KSU SUSFS module](https://github.com/sidex15/susfs4ksu-module/releases) matching {ver_note}"
        )

    lines.extend(
        [
            "",
            "</details>",
            "",
            "<details>",
            "<summary><b>Flash steps</b> (Kernel Flasher recommended)</summary>",
            "",
            "<br/>",
            "",
            "1. Download the ZIP for **one** manager",
            "2. Verify **SHA-256** against the table above",
            "3. Flash to the **active slot** with [Kernel Flasher](https://github.com/fatalcoder524/KernelFlasher/releases)",
            "4. AnyKernel3 will verify codename (`marble` / `marblein`) and **auto-back up** boot to `/sdcard/marble-kernel-backup/`",
            "5. Reboot · install / open the matching manager app",
        ]
    )
    if any_susfs:
        lines.append("6. Install the SUSFS userspace module, configure rules, reboot")

    lines.extend(
        [
            "",
            "</details>",
            "",
            "> [!CAUTION]",
            "> **Bootloop?** Flash the original `boot.img` from the same ROM/firmware back to the active slot (Kernel Flasher or fastboot). On A/B devices confirm you are targeting the correct slot. Keep that backup accessible **before** you flash.",
            "",
            "---",
            "",
            "## 🙏 Credits",
            "",
            "| | |",
            "|:---|:---|",
        ]
    )

    seen_sources: set[tuple[str, str]] = set()
    for rec in records:
        info = rec["info"]
        s_repo = info.get("source_repo", "")
        s_author = info.get("kernel_source_author") or info.get("kernel_source") or "kernel"
        key = (s_author, s_repo)
        if key in seen_sources:
            continue
        seen_sources.add(key)
        if s_repo:
            lines.append(f"| 🧑‍💻 **Kernel source** | [{s_author}](https://github.com/{s_repo}) (`{s_repo}`) |")
        else:
            lines.append(f"| 🧑‍💻 **Kernel source** | {s_author} |")

    lines.append("| 📦 **AnyKernel3** | [osm0sis/AnyKernel3](https://github.com/osm0sis/AnyKernel3) |")

    seen_managers: set[str] = set()
    for rec in records:
        info = rec["info"]
        mgr_name = info.get("manager", "")
        if mgr_name == "none" or mgr_name in seen_managers:
            continue
        seen_managers.add(mgr_name)
        display = manager_display_name(managers, mgr_name)
        m_repo = info.get("manager_repo", "")
        if m_repo:
            lines.append(f"| 🔑 **{display}** | [`{m_repo}`](https://github.com/{m_repo}) |")
        else:
            lines.append(f"| 🔑 **{display}** | {display} |")

    if any_susfs:
        lines.append("| 🛡️ **SUSFS** | [simonpunk/susfs4ksu](https://gitlab.com/simonpunk/susfs4ksu) |")

    lines.extend(
        [
            "",
            "---",
            "",
            '<div align="center">',
            "",
            "**⚡ Built with GitHub Actions · for Marble**",
            "",
            "<br/>",
            "",
            "`marble` · `marblein`",
            "",
            "</div>",
            "",
        ]
    )

    content = "\n".join(lines)
    if summary_path.parent and str(summary_path.parent) != ".":
        summary_path.parent.mkdir(parents=True, exist_ok=True)
    summary_path.write_text(content, encoding="utf-8", newline="\n")
    if not quiet:
        sys.stdout.write(content)
    return content


def _append_group_config_rows(
    lines: list[str],
    info: dict[str, str],
    build_scope: str,
    build_count: int,
    *,
    row_label: str = "manager builds",
    expected_count: int | None = None,
    susfs_summary: str | None = None,
) -> None:
    source_repo = info.get("source_repo", "")
    source_ref = info.get("source_ref", "")
    source_commit = info.get("source_commit", "")
    ks_id = info.get("kernel_source", "")
    ks_author = info.get("kernel_source_author", "")
    rom_support = info.get("rom_support", "")
    defconfig = info.get("defconfig", "")
    defconfig_mode = info.get("defconfig_mode", "")
    base_defconfig = info.get("base_defconfig", "")
    package_family = info.get("package_family", "")
    lto_mode = info.get("lto") or "thin"
    toolchain_id = info.get("toolchain", "")
    clang_ver = info.get("android_clang_version") or "clang-r416183b"
    clang_commit = info.get("android_clang_commit", "")
    enable_susfs = info.get("enable_susfs") == "true"
    susfs_display = info.get("susfs_reported_version") or info.get("susfs_version") or ""
    susfs_branch = info.get("susfs_kernel_branch", "")
    susfs_commit = info.get("susfs_commit", "")
    susfs_url = info.get("susfs_url", "")
    quality_label = info.get("quality_label", "")
    runner_os = info.get("runner_image_os", "")
    runner_ver = info.get("runner_image_version", "")
    disk_before = info.get("disk_available_before_build_gib", "")

    if rom_support:
        lines.append(f"| 🟠 **ROM support** | **{rom_support}** |")
    if ks_author or ks_id:
        ks_label = ks_author or ks_id
        kid = ks_id or "unknown"
        if source_repo:
            lines.append(
                f"| 👤 **Kernel source** | **{ks_label}** ([`{kid}`](https://github.com/{source_repo})) |"
            )
        else:
            lines.append(f"| 👤 **Kernel source** | **{ks_label}** (`{kid}`) |")
    lines.append(
        f"| 📦 **Source** | [`{source_ref} @ {short_commit(source_commit)}`](https://github.com/{source_repo}/commit/{source_commit}) |"
    )
    lines.append(f"| 🧬 **Kernel base** | `{format_kernel_base(info)}` |")
    if defconfig_mode == "gki_fragments" and base_defconfig:
        lines.append(
            f"| 🧾 **Defconfig** | `{base_defconfig}` + vendor fragments · mode `{defconfig_mode}` |"
        )
    elif defconfig:
        if defconfig_mode:
            lines.append(f"| 🧾 **Defconfig** | `{defconfig}` · mode `{defconfig_mode}` |")
        else:
            lines.append(f"| 🧾 **Defconfig** | `{defconfig}` |")
    elif base_defconfig:
        lines.append(
            f"| 🧾 **Defconfig** | `{base_defconfig}` + vendor fragments · mode `{defconfig_mode or 'gki_fragments'}` |"
        )
    lines.append(f"| 🛠️ **Build scope** | `{build_scope}` |")
    if package_family:
        lines.append(f"| 🏷️ **Package family** | `{package_family}` |")
    lines.append(f"| 🔗 **LTO** | `{lto_mode}` |")
    if toolchain_id:
        lines.append(f"| 🧰 **Toolchain** | `{toolchain_id}` |")
    lines.append(f"| 🔨 **Compiler** | `{clang_ver}` |")
    if clang_commit:
        lines.append(f"| 🧷 **Compiler commit** | `{short_commit(clang_commit)}` |")
    if susfs_summary is not None:
        lines.append(f"| 🛡️ **SUSFS** | {susfs_summary} |")
    elif enable_susfs and susfs_display:
        lines.append(
            f"| 🛡️ **SUSFS** | `{susfs_display}` · `{susfs_branch}` · [`{short_commit(susfs_commit)}`]({susfs_url}) |"
        )
    else:
        lines.append("| 🛡️ **SUSFS** | Disabled |")
    if quality_label:
        lines.append(f"| 🧪 **Quality** | `{quality_label}` |")
    if runner_os:
        runner_text = f"`{runner_os}`"
        if runner_ver:
            runner_text += f" · image `{runner_ver}`"
        if disk_before:
            runner_text += f" · `{disk_before} GiB` free before build"
        lines.append(f"| 🖥️ **Runner** | {runner_text} |")
    if expected_count is not None and expected_count > build_count:
        missing = expected_count - build_count
        lines.append(
            f"| ⚠️ **Result** | **{build_count} / {expected_count}** {row_label} passed ({missing} failed/missing) |"
        )
    else:
        lines.append(f"| ✅ **Result** | **{build_count} / {build_count}** {row_label} passed |")


def _append_repro_yaml(
    lines: list[str],
    info: dict[str, str],
    records: list[dict[str, Any]],
    build_scope: str,
    anykernel_ref: str,
    *,
    indent: str,
) -> None:
    lines.append(f"{indent}kernel_source:   {info.get('kernel_source') or 'unknown'}")
    lines.append(f"{indent}source_repo:     {info.get('source_repo', '')}")
    lines.append(f"{indent}source_ref:      {info.get('source_ref', '')}")
    lines.append(f"{indent}source_commit:   {info.get('source_commit', '')}")
    lines.append(f"{indent}toolchain:       {info.get('toolchain') or 'unknown'}")
    if info.get("android_clang_commit"):
        lines.append(f"{indent}clang_commit:    {info['android_clang_commit']}")
    lines.append(f"{indent}lto:             {info.get('lto') or 'thin'}")
    lines.append(f"{indent}build_scope:     {build_scope}")
    enable_susfs = info.get("enable_susfs") == "true"
    lines.append(f"{indent}enable_susfs:    {'true' if enable_susfs else 'false'}")
    if enable_susfs:
        susfs_display = info.get("susfs_reported_version") or info.get("susfs_version") or ""
        lines.append(f"{indent}susfs_version:   {susfs_display}")
        lines.append(f"{indent}susfs_branch:    {info.get('susfs_kernel_branch', '')}")
        lines.append(f"{indent}susfs_commit:    {info.get('susfs_commit', '')}")
    if anykernel_ref:
        lines.append(f"{indent}anykernel3:      {anykernel_ref}")
    lines.append(f"{indent}managers:")
    for rec in records:
        r_info = rec["info"]
        mgr_name = r_info.get("manager", "")
        if mgr_name == "none":
            continue
        lines.append(
            f"{indent}  {mgr_name}: {r_info.get('manager_repo', '')}@{r_info.get('manager_ref', '')} {r_info.get('manager_commit', '')}"
        )


def cmd_matrix_summary(_args: argparse.Namespace) -> int:
    artifacts_dir = Path(os.environ.get("MATRIX_ARTIFACTS_DIR") or "matrix-artifacts")
    summary_path = Path(os.environ.get("MATRIX_SUMMARY") or "matrix-summary.md")
    build_scope = os.environ.get("BUILD_SCOPE") or "image-only"
    run_number = os.environ.get("SOURCE_RUN_NUMBER") or os.environ.get("GITHUB_RUN_NUMBER") or ""
    raw_expected = (os.environ.get("EXPECTED_JOBS") or "").strip()
    expected_jobs = 0
    if raw_expected:
        if raw_expected.isdigit():
            expected_jobs = int(raw_expected)
        else:
            emit_warning(f"Ignoring invalid EXPECTED_JOBS={raw_expected!r}")
    allow_empty = os.environ.get("ALLOW_EMPTY", "false").lower() == "true"
    generate_matrix_summary(
        artifacts_dir=artifacts_dir,
        summary_path=summary_path,
        build_scope=build_scope,
        run_number=run_number,
        expected_jobs=expected_jobs,
        allow_empty=allow_empty,
        quiet=False,
    )
    return 0
