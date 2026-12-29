"""Single-build Markdown summary generator."""

from __future__ import annotations

import argparse
import datetime as dt
import os
import sys
from pathlib import Path

from .common import (
    DEFAULT_MARBLE_ENV,
    badge_encode,
    die,
    emit_cache_section,
    format_kernel_base,
    format_size,
    load_env,
    load_managers_optional,
    manager_app_url,
    manager_display_name,
    quality_label_for,
    read_artifact_info,
    read_kv,
    sha256_file,
    short_commit,
    susfs_module_note,
)

# ── build-summary ────────────────────────────────────────────────────────────


def cmd_build_summary(_args: argparse.Namespace) -> int:
    marble_env = load_env(DEFAULT_MARBLE_ENV)
    managers = load_managers_optional()
    release_dir_name = os.environ.get("RELEASE_DIR") or marble_env.get("RELEASE_DIR") or "release"
    release_dir = (
        Path(release_dir_name)
        if Path(release_dir_name).is_absolute()
        else Path(os.environ.get("KERNEL_DIR") or "kernel-source") / release_dir_name
    )
    zip_env_path = release_dir / "zip-name.env"
    if not zip_env_path.is_file() or (
        not (release_dir / "build-info.json").is_file()
        and not (release_dir / "build-info.txt").is_file()
    ):
        die("Missing build metadata for summary generation")

    info = read_artifact_info(release_dir)
    zip_env = read_kv(zip_env_path)
    zip_name = zip_env.get("zip_name", "")
    enable_susfs = os.environ.get("ENABLE_SUSFS") or info.get("enable_susfs") or "false"
    build_scope = os.environ.get("BUILD_SCOPE") or info.get("build_scope") or "image-only"

    source_repo = info.get("source_repo", "")
    source_ref = info.get("source_ref", "")
    source_commit = info.get("source_commit", "")
    workflow_run = info.get("workflow_run", "")
    kernel_source_id = info.get("kernel_source", "")
    kernel_source_author = info.get("kernel_source_author", "")
    rom_family = info.get("rom_family", "")
    supported_rom_label = info.get("supported_rom_label") or marble_env.get("SUPPORTED_ROM_LABEL") or "HyperOS"
    rom_support = info.get("rom_support") or f"Official Xiaomi stock {supported_rom_label} only"

    manager_name = info.get("manager") or os.environ.get("MANAGER") or "none"
    manager_repo = info.get("manager_repo", "")
    manager_ref = info.get("manager_ref", "")
    manager_commit = info.get("manager_commit", "")
    manager_tag = info.get("manager_tag", "")
    manager_version_code = info.get("manager_version_code", "")
    manager_build_version_code = info.get("manager_build_version_code", "")
    manager_build_version_name = info.get("manager_build_version_name", "")
    manager_build_tag = info.get("manager_build_tag", "")
    manager_signature_size = info.get("manager_signature_size", "")
    manager_signature_hash = info.get("manager_signature_hash", "")
    manager_supported_line = info.get("manager_supported_line", "")

    susfs_version = info.get("susfs_version", "")
    susfs_branch = info.get("susfs_kernel_branch", "")
    susfs_commit = info.get("susfs_commit", "")
    susfs_reported = info.get("susfs_reported_version", "")
    susfs_url = info.get("susfs_url", "")
    susfs_display = susfs_reported or susfs_version

    android_clang_version = info.get("android_clang_version", "")
    android_clang_commit = info.get("android_clang_commit", "")
    lto_mode = info.get("lto") or "thin"
    toolchain_id = info.get("toolchain", "")
    ccache_hit = info.get("ccache_hit", "")
    thinlto_cache_hit = info.get("thinlto_cache_hit", "")
    cache_backend = info.get("cache_backend", "")
    cache_restore_tier = info.get("cache_restore_tier", "")
    package_family = info.get("package_family", "")
    quality_label = info.get("quality_label") or quality_label_for(kernel_source_id or "melt", rom_family)

    zip_path = release_dir / zip_name
    image_path = release_dir / "Image"
    zip_sha = sha256_file(zip_path) if zip_path.is_file() else zip_env.get("zip_sha256", "missing")
    image_sha = sha256_file(image_path) if image_path.is_file() else "missing"
    zip_size = format_size(zip_path)
    build_date = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")
    build_id = os.environ.get("GITHUB_RUN_ID", "")
    run_number = os.environ.get("GITHUB_RUN_NUMBER", "")
    if not build_id and workflow_run:
        build_id = workflow_run.rsplit("/", 1)[-1]

    mgr_display = manager_display_name(managers, manager_name)
    app_url = manager_app_url(managers, manager_name)

    if manager_name == "none":
        manager_badge_url = (
            "https://img.shields.io/badge/Manager-No_Root-757575?style=for-the-badge&logo=linux&logoColor=white"
        )
        manager_badge_link = f"https://github.com/{source_repo}"
    else:
        label_enc = badge_encode(mgr_display)
        ver_str = manager_build_version_name or manager_build_tag or manager_tag or "unknown"
        ver_code = manager_build_version_code or manager_version_code
        if ver_code:
            ver_str = f"{ver_str} #{ver_code}"
        msg_enc = badge_encode(ver_str)
        manager_badge_url = (
            f"https://img.shields.io/badge/{label_enc}-{msg_enc}-4CAF50?style=for-the-badge&logo=linux&logoColor=white"
        )
        manager_badge_link = f"https://github.com/{manager_repo}"

    if enable_susfs == "true":
        susfs_badge_url = (
            f"https://img.shields.io/badge/SUSFS-{badge_encode(susfs_display)}-FF6D00"
            "?style=for-the-badge&logo=gitlab&logoColor=white"
        )
        susfs_badge_link = susfs_url
    else:
        susfs_badge_url = (
            "https://img.shields.io/badge/SUSFS-Disabled-757575?style=for-the-badge&logo=gitlab&logoColor=white"
        )
        susfs_badge_link = "https://gitlab.com/simonpunk/susfs4ksu"

    device_badge_url = (
        "https://img.shields.io/badge/Poco_F5_%2F_Note_12_Turbo-marble_%7C_marblein-EF5350?style=for-the-badge"
    )
    build_badge_url = (
        "https://img.shields.io/badge/Build-Passing-2088FF?style=for-the-badge&logo=githubactions&logoColor=white"
    )

    lines: list[str] = [
        '<div align="center">',
        "",
        "# 🪨 Marble Kernel",
        "",
        "### Poco F5 · Redmi Note 12 Turbo",
        "",
        f"[![Manager]({manager_badge_url})]({manager_badge_link})",
        f"[![SUSFS]({susfs_badge_url})]({susfs_badge_link})",
        f"[![Device]({device_badge_url})](https://github.com/{source_repo})",
        f"[![Build]({build_badge_url})]({workflow_run})",
        "",
        "<br>",
        "",
        f"🕐 **{build_date}** &nbsp;·&nbsp; 🔢 **Run #{run_number or build_id}** &nbsp;·&nbsp; 🔗 **[View Workflow]({workflow_run})**",
        "",
        "</div>",
        "",
        "---",
        "",
        "## ⚙️ Build Configuration",
        "",
        "| | |",
        "|:---|:---|",
        "| 📱 **Device** | Poco F5 (`marblein`) · Redmi Note 12 Turbo (`marble`) |",
        f"| 🟠 **ROM Support** | **{rom_support}** |",
    ]

    if kernel_source_author or kernel_source_id:
        ks_label = kernel_source_author or kernel_source_id
        ks_id = kernel_source_id or "unknown"
        if source_repo:
            lines.append(
                f"| 👤 **Kernel Source** | **{ks_label}** ([`{ks_id}`](https://github.com/{source_repo})) |"
            )
        else:
            lines.append(f"| 👤 **Kernel Source** | **{ks_label}** (`{ks_id}`) |")

    lines.append(f"| 🧬 **Kernel Base** | `{format_kernel_base(info)}` |")
    lines.append(f"| 🛠️ **Build Scope** | `{build_scope}` |")
    if package_family:
        lines.append(f"| 🏷️ **Package Family** | `{package_family}` |")
    lines.append(f"| 🧪 **Quality** | `{quality_label}` |")
    lines.append(f"| 🔗 **LTO** | `{lto_mode}` |")
    if toolchain_id:
        lines.append(f"| 🧰 **Toolchain** | `{toolchain_id}` |")
    lines.append(
        f"| 📦 **Source** | [`{source_ref} @ {short_commit(source_commit)}`](https://github.com/{source_repo}/commit/{source_commit}) |"
    )
    lines.append(f"| 🔨 **Compiler** | `{android_clang_version or 'clang-r416183b'}` |")
    if android_clang_commit:
        lines.append(f"| 🧷 **Compiler Commit** | `{short_commit(android_clang_commit)}` |")

    lines.extend(["", "---", ""])
    lines.extend(
        emit_cache_section(
            ccache_hit or "unknown",
            thinlto_cache_hit or "n/a",
            release_dir / "ccache-stats.txt",
            cache_backend=cache_backend,
            cache_restore_tier=cache_restore_tier,
        )
    )
    lines.extend(["---", ""])

    if manager_name == "none":
        lines.extend(
            [
                "## 🔑 Manager — Baseline (No Root)",
                "",
                "No root manager integrated. This is a vanilla kernel build for testing and baseline comparison.",
            ]
        )
    else:
        lines.extend(
            [
                f"## 🔑 Manager — {mgr_display}",
                "",
                "| | |",
                "|:---|:---|",
                f"| 📁 **Repository** | [`{manager_repo} @ {manager_ref}`](https://github.com/{manager_repo}) |",
            ]
        )
        if manager_build_version_name:
            lines.append(f"| 🏷️ **Version Name** | `{manager_build_version_name}` |")
        eff_tag = manager_build_tag or manager_tag
        eff_code = manager_build_version_code or manager_version_code
        if eff_tag and eff_code:
            lines.append(f"| 🔖 **Version** | `{eff_tag}` &nbsp;·&nbsp; code `{eff_code}` |")
        elif eff_tag:
            lines.append(f"| 🔖 **Version** | `{eff_tag}` |")
        elif eff_code:
            lines.append(f"| 🔢 **Version Code** | `{eff_code}` |")
        lines.append(
            f"| 🔗 **Commit** | [`{short_commit(manager_commit)}`](https://github.com/{manager_repo}/commit/{manager_commit}) |"
        )
        if manager_signature_size:
            lines.append(f"| ✍️ **Signature Size** | `{manager_signature_size}` |")
        if manager_signature_hash:
            lines.append(f"| 🧾 **Signature Hash** | `{manager_signature_hash}` |")
        if manager_supported_line:
            lines.append(f"| 🤝 **Supported Managers** | {manager_supported_line.replace(',', ', ')} |")
        if manager_name == "kernelsu-next" and enable_susfs == "true":
            lines.append(
                "| 📌 **Note** | Non-SUSFS builds use official `KernelSU-Next/KernelSU-Next@dev` · SUSFS builds use `pershoot/dev-susfs` |"
            )

    lines.extend(["", "---", "", "## 🛡️ SUSFS", ""])
    if enable_susfs == "true":
        lines.extend(
            [
                "| | |",
                "|:---|:---|",
                f"| 🏷️ **Version** | `{susfs_display}` |",
                f"| 🌿 **Kernel Branch** | `{susfs_branch}` |",
                f"| 🔗 **Commit** | [`{short_commit(susfs_commit)}`]({susfs_url}) |",
                "",
            ]
        )
        lines.extend(susfs_module_note())
    else:
        lines.append("SUSFS is not enabled for this build.")

    lines.extend(
        [
            "",
            "---",
            "",
            "## 📲 Installation",
            "",
            "<details>",
            "<summary><b>📋 Prerequisites</b> — expand before flashing</summary>",
            "<br>",
            "",
            "- 🔓 Unlocked bootloader",
            "- 📱 Poco F5 (`marblein`) or Redmi Note 12 Turbo (`marble`) **only**",
            f"- 🟠 **{rom_support}** — flash only on a matching ROM family",
            "- 💾 Stock `boot.img` from the **same ROM/firmware** stored safely outside the device",
        ]
    )
    if manager_name != "none" and app_url:
        lines.append(f"- 📦 [{mgr_display} manager app]({app_url})")
    if enable_susfs == "true":
        lines.append(
            f"- 🧩 [KSU SUSFS module](https://github.com/sidex15/susfs4ksu-module/releases) matching `{susfs_display}`"
        )

    lines.extend(
        [
            "",
            "</details>",
            "",
            "<details>",
            "<summary><b>⚡ Flash Steps</b></summary>",
            "<br>",
            "",
            f"1. Download `{zip_name}`",
            "2. Verify it against the SHA256 shown in this summary before flashing",
            "3. Flash the ZIP to the active slot via **[Kernel Flasher](https://github.com/fatalcoder524/KernelFlasher/releases)**",
            "4. The AnyKernel3 installer will verify your device codename and **automatically back up** your current boot image to `/sdcard/marble-kernel-backup/` before writing",
        ]
    )
    if manager_name != "none":
        lines.append(f"5. After boot — install / open the **{mgr_display}** manager app")
    if enable_susfs == "true":
        lines.append("6. Install the **KSU SUSFS module**, configure hiding rules, then reboot")

    lines.extend(
        [
            "",
            "</details>",
            "",
            "> [!WARNING]",
            "> **Bootloop?** Flash the stock `boot.img` back to the active slot using Kernel Flasher or fastboot. Keep it accessible before flashing.",
            "",
            "---",
            "",
            "## 📦 Artifacts & Checksums",
            "",
            "| File | Size | Notes |",
            "|:---|:---:|:---|",
            f"| `{zip_name}` | {zip_size} | Flashable AnyKernel3 zip |",
            f"| `{zip_name}.sha256` | — | SHA256 checksum |",
            "| `build-info.txt` | — | Exact resolved refs + workflow metadata |",
            "",
            "<details>",
            "<summary><b>🔐 SHA256 Checksums</b></summary>",
            "<br>",
            "",
            "| Artifact | SHA256 |",
            "|:---|:---|",
            f"| `Image` | `{image_sha}` |",
            f"| `.zip` | `{zip_sha}` |",
            "",
            "</details>",
            "",
            "---",
            "",
            "## 🙏 Credits",
            "",
            "| | |",
            "|:---|:---|",
        ]
    )
    credit_author = kernel_source_author or kernel_source_id or "kernel"
    if source_repo:
        lines.append(
            f"| 🧑‍💻 **Kernel source** | [{credit_author}](https://github.com/{source_repo}) (`{source_repo}`) |"
        )
    else:
        lines.append(f"| 🧑‍💻 **Kernel source** | {credit_author} |")
    lines.append("| 📦 **AnyKernel3** | [osm0sis/AnyKernel3](https://github.com/osm0sis/AnyKernel3) |")
    if manager_name != "none" and manager_repo:
        lines.append(f"| 🔑 **{mgr_display}** | [`{manager_repo}`](https://github.com/{manager_repo}) |")
    elif manager_name != "none":
        lines.append(f"| 🔑 **{mgr_display}** | {mgr_display} |")
    if enable_susfs == "true":
        lines.append("| 🛡️ **SUSFS** | [simonpunk/susfs4ksu](https://gitlab.com/simonpunk/susfs4ksu) |")

    lines.extend(
        [
            "",
            "---",
            "",
            '<div align="center">',
            "",
            "⚡ Built with ❤️ using **GitHub Actions**",
            "",
            "</div>",
            "",
        ]
    )

    content = "\n".join(lines)
    summary_path = release_dir / "summary.md"
    summary_path.write_text(content, encoding="utf-8", newline="\n")
    sys.stdout.write(content)
    return 0
