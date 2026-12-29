"""Unit tests for scripts/marble.py (pure stdlib unittest, pytest-compatible)."""

from __future__ import annotations

import hashlib
import json
import os
import shlex
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
MARBLE_PY = REPO_ROOT / "scripts" / "marble.py"

ALL_PRESETS = [
    ("melt", "MELT"),
    ("lineageos-23.2", "LOS"),
    ("lineageos-24.0", "LOS"),
    ("evolution-x", "LOS"),
    ("synkaeon-6.6", "LOS"),
    ("aosp-pablo-16", "LOS"),
    ("aosp-pablo-17", "LOS"),
]

_STRIP_ENV_PREFIXES = (
    "BUILD_",
    "GITHUB_",
    "KERNEL_",
    "MANAGER",
    "SUSFS_",
    "SOURCE_",
    "MARBLE_",
)
_STRIP_ENV_KEYS = {
    "ENABLE_SUSFS",
    "LTO",
    "TOOLCHAIN",
    "ROM_FAMILY",
    "PACKAGE_FAMILY",
    "RELEASE_DIR",
    "RESOLVED_REFS_FILE",
    "ALLOW_IN_TREE_KSU_CONFLICTS",
}


def _clean_env(**overrides: str) -> dict[str, str]:
    env = {
        k: v
        for k, v in os.environ.items()
        if k not in _STRIP_ENV_KEYS and not k.startswith(_STRIP_ENV_PREFIXES)
    }
    env.update(overrides)
    return env


def _run_marble(
    *args: str,
    env: dict[str, str] | None = None,
    cwd: Path | None = None,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(MARBLE_PY), *args],
        cwd=str(cwd or REPO_ROOT),
        env=_clean_env() if env is None else env,
        capture_output=True,
        text=True,
        check=False,
    )


def _parse_env_file(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line or line.lstrip().startswith("#") or "=" not in line:
            continue
        key, raw = line.split("=", 1)
        raw = raw.strip()
        if not raw:
            values[key.strip()] = ""
            continue
        parts = shlex.split(raw)
        values[key.strip()] = parts[0] if len(parts) == 1 else raw
    return values


def _parse_plain_kv(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line or line.lstrip().startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key.strip()] = value
    return values


def _build_zip_fixture(
    case_dir: Path,
    *,
    omit_entry: str | None = None,
    tamper_zip_image: bool = False,
    include_readme: bool = False,
    zip_name: str = "AK3_marble_MELT_melt_noroot_r1.zip",
) -> Path:
    release_dir = case_dir / "release"
    release_dir.mkdir(parents=True, exist_ok=True)

    image_bytes = b"ARM64" + (b"\x00" * 5_100_000)
    (release_dir / "Image").write_bytes(image_bytes)

    entries: dict[str, bytes] = {
        "Image": (b"TAMPER" + image_bytes[6:]) if tamper_zip_image else image_bytes,
        "anykernel.sh": b"#!/sbin/sh\n",
        "banner": b"Marble Kernel\n",
        "LICENSE": b"GPL\n",
        "META-INF/com/google/android/update-binary": b"#!/sbin/sh\n",
        "META-INF/com/google/android/updater-script": b"#AK3\n",
        "tools/ak3-core.sh": b"#core\n",
        "tools/busybox": b"busybox",
        "tools/magiskboot": b"magiskboot",
    }
    if include_readme:
        entries["README.md"] = b"# should not be packaged\n"

    zip_path = release_dir / zip_name
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_STORED) as zf:
        for name, data in entries.items():
            if name == omit_entry:
                continue
            zf.writestr(name, data)

    digest = hashlib.sha256(zip_path.read_bytes()).hexdigest()
    (release_dir / "zip-name.env").write_text(
        f"zip_name={zip_name}\nzip_sha256={digest}\n",
        encoding="utf-8",
        newline="\n",
    )
    return release_dir


def _make_summary_artifact(
    artifact_dir: Path,
    *,
    kernel_source: str,
    kernel_source_display: str,
    kernel_source_author: str,
    rom_support: str,
    package_family: str,
    source_repo: str,
    source_ref: str,
    source_commit: str,
    toolchain: str,
    compiler_version: str,
    compiler_commit: str,
    defconfig_mode: str,
    defconfig: str,
    base_defconfig: str,
    manager: str,
    manager_repo: str,
    manager_ref: str,
    manager_commit: str,
    build_code: str,
    build_name: str,
    zip_name: str,
    enable_susfs: str = "true",
    susfs_commit: str = "4003ecf2d01c6d13fa8edf6c4f2607365738dc3d",
) -> None:
    artifact_dir.mkdir(parents=True, exist_ok=True)
    zip_path = artifact_dir / zip_name
    zip_path.write_bytes(f"payload-{kernel_source}-{manager}\n".encode())
    digest = hashlib.sha256(zip_path.read_bytes()).hexdigest()
    (artifact_dir / f"{zip_name}.sha256").write_text(f"{digest}  {zip_name}\n", encoding="utf-8")
    (artifact_dir / "zip-name.env").write_text(f"zip_name={zip_name}\nzip_sha256={digest}\n", encoding="utf-8")
    (artifact_dir / "ccache-stats.txt").write_text("  Hits:             100 / 100 (100.00%)\n", encoding="utf-8")
    info_lines = [
        f"kernel_source={kernel_source}",
        f"kernel_source_display={kernel_source_display}",
        f"kernel_source_author={kernel_source_author}",
        f"rom_support={rom_support}",
        f"package_family={package_family}",
        f"source_repo={source_repo}",
        f"source_ref={source_ref}",
        f"source_commit={source_commit}",
        f"defconfig_mode={defconfig_mode}",
        f"defconfig={defconfig}",
        f"base_defconfig={base_defconfig}",
        "workflow_run=https://github.com/mohdakil2426/marble-kernel-builder/actions/runs/42",
        "runner_image_os=ubuntu24",
        "runner_image_version=20261229.1.0",
        f"android_clang_version={compiler_version}",
        f"android_clang_commit={compiler_commit}",
        f"toolchain={toolchain}",
        "lto=thin",
        "ccache_hit=true",
        "thinlto_cache_hit=false",
        f"manager={manager}",
        f"manager_repo={manager_repo}",
        f"manager_ref={manager_ref}",
        f"manager_commit={manager_commit}",
        "manager_tag=",
        "manager_version_code=",
        f"manager_build_version_code={build_code}",
        f"manager_build_version_name={build_name}",
        "manager_build_tag=",
        "manager_signature_size=",
        "manager_signature_hash=",
        "manager_supported_line=",
        f"enable_susfs={enable_susfs}",
        "susfs_version=v2.2.0",
        "susfs_kernel_branch=gki-android12-5.10",
        f"susfs_ref={susfs_commit}",
        f"susfs_commit={susfs_commit}",
        "susfs_reported_version=v2.2.0",
        f"susfs_url=https://gitlab.com/simonpunk/susfs4ksu/-/commit/{susfs_commit}",
    ]
    (artifact_dir / "build-info.txt").write_text("\n".join(info_lines) + "\n", encoding="utf-8")


class TestResolveSource(unittest.TestCase):
    def test_all_six_presets_resolve_with_expected_package_family(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            for preset, expected_family in ALL_PRESETS:
                with self.subTest(preset=preset):
                    env_file = tmp_path / f"{preset}.env"
                    gh_env = tmp_path / f"{preset}.gh_env"
                    gh_out = tmp_path / f"{preset}.gh_out"
                    gh_env.write_text("", encoding="utf-8")
                    gh_out.write_text("", encoding="utf-8")

                    proc = _run_marble(
                        "resolve-source",
                        env=_clean_env(
                            KERNEL_SOURCE=preset,
                            KERNEL_SOURCE_ENV_FILE=str(env_file),
                            GITHUB_ENV=str(gh_env),
                            GITHUB_OUTPUT=str(gh_out),
                        ),
                    )
                    self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
                    parsed = _parse_env_file(env_file)
                    self.assertEqual(parsed["KERNEL_SOURCE"], preset)
                    self.assertEqual(parsed["PACKAGE_FAMILY"], expected_family)
                    self.assertIn("/", parsed["SOURCE_REPO"])
                    self.assertTrue(parsed["SOURCE_REF"])

                    out_kv = _parse_plain_kv(gh_out)
                    self.assertEqual(out_kv["kernel_source"], preset)
                    self.assertEqual(out_kv["source_repo"], parsed["SOURCE_REPO"])
                    self.assertEqual(out_kv["source_ref"], parsed["SOURCE_REF"])
                    self.assertEqual(out_kv["kernel_source_display"], parsed["KERNEL_SOURCE_DISPLAY"])

    def test_source_ref_override(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            env_file = Path(tmp) / "kernel-source.env"
            proc = _run_marble(
                "resolve-source",
                env=_clean_env(
                    KERNEL_SOURCE="lineageos-23.2",
                    SOURCE_REF="custom-test-branch",
                    KERNEL_SOURCE_ENV_FILE=str(env_file),
                ),
            )
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            parsed = _parse_env_file(env_file)
            self.assertEqual(parsed["SOURCE_REF"], "custom-test-branch")

    def test_unknown_preset_fails_nonzero(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            env_file = Path(tmp) / "kernel-source.env"
            proc = _run_marble(
                "resolve-source",
                env=_clean_env(
                    KERNEL_SOURCE="does-not-exist",
                    KERNEL_SOURCE_ENV_FILE=str(env_file),
                ),
            )
            self.assertNotEqual(proc.returncode, 0)


class TestResolveToolchain(unittest.TestCase):
    def test_auto_picks_recommended_toolchain(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            cases = [
                ("lineageos-23.2", "llvm-22.1.8"),
                ("melt", "android-r416183b"),
            ]
            for preset, expected_tc in cases:
                with self.subTest(preset=preset):
                    env_file = tmp_path / f"{preset}.env"
                    proc = _run_marble(
                        "resolve-toolchain",
                        env=_clean_env(
                            KERNEL_SOURCE=preset,
                            TOOLCHAIN="auto",
                            KERNEL_SOURCE_ENV_FILE=str(env_file),
                        ),
                    )
                    self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
                    self.assertIn(f"TOOLCHAIN={expected_tc}", proc.stdout.splitlines())

    def test_explicit_override_sticks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            cases = [
                ("lineageos-23.2", "android-r416183b"),
                ("melt", "llvm-22.1.8"),
            ]
            for preset, override in cases:
                with self.subTest(preset=preset, override=override):
                    env_file = tmp_path / f"{preset}-{override}.env"
                    proc = _run_marble(
                        "resolve-toolchain",
                        env=_clean_env(
                            KERNEL_SOURCE=preset,
                            TOOLCHAIN=override,
                            KERNEL_SOURCE_ENV_FILE=str(env_file),
                        ),
                    )
                    self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
                    self.assertIn(f"TOOLCHAIN={override}", proc.stdout.splitlines())


class TestValidateInputs(unittest.TestCase):
    def _base(self, **overrides: str) -> dict[str, str]:
        params = {
            "KERNEL_SOURCE": "melt",
            "SOURCE_REPO": "mohdakil2426/android_kernel_xiaomi_marble",
            "SOURCE_REF": "melt-rebase",
            "MANAGER": "none",
            "MANAGER_REF": "",
            "ENABLE_SUSFS": "false",
            "SUSFS_VERSION": "latest",
            "SUSFS_KERNEL_BRANCH": "gki-android12-5.10",
            "BUILD_SCOPE": "image-only",
            "LTO": "thin",
        }
        params.update(overrides)
        return _clean_env(**params)

    def test_rejects_none_and_kernelsu_with_susfs(self) -> None:
        for manager in ("none", "kernelsu"):
            with self.subTest(manager=manager):
                proc = _run_marble("validate-inputs", env=self._base(MANAGER=manager, ENABLE_SUSFS="true"))
                self.assertNotEqual(proc.returncode, 0, msg=f"Expected rejection for {manager} + SUSFS")

    def test_accepts_supported_managers_with_susfs(self) -> None:
        for manager, expected_ref in (
            ("kernelsu-next", "dev-susfs"),
            ("sukisu-nova", "builtin"),
            ("bakasu", "main"),
            ("finasu", "master"),
        ):
            with self.subTest(manager=manager):
                proc = _run_marble(
                    "validate-inputs",
                    env=self._base(MANAGER=manager, ENABLE_SUSFS="true", MANAGER_REF=""),
                )
                self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)

                proc_ok_ref = _run_marble(
                    "validate-inputs",
                    env=self._base(MANAGER=manager, ENABLE_SUSFS="true", MANAGER_REF=expected_ref),
                )
                self.assertEqual(proc_ok_ref.returncode, 0, msg=proc_ok_ref.stderr + proc_ok_ref.stdout)

                proc_bad_ref = _run_marble(
                    "validate-inputs",
                    env=self._base(MANAGER=manager, ENABLE_SUSFS="true", MANAGER_REF="wrong-ref"),
                )
                self.assertNotEqual(proc_bad_ref.returncode, 0, msg=f"Expected MANAGER_REF rejection for {manager}")

    def test_susfs_v240_accepted_and_v220_warns(self) -> None:
        for manager in ("kernelsu-next", "sukisu-nova", "bakasu", "finasu"):
            with self.subTest(manager=manager):
                proc_240 = _run_marble(
                    "validate-inputs",
                    env=self._base(MANAGER=manager, ENABLE_SUSFS="true", SUSFS_VERSION="v2.4.0"),
                )
                self.assertEqual(proc_240.returncode, 0, msg=proc_240.stderr + proc_240.stdout)

                proc_220 = _run_marble(
                    "validate-inputs",
                    env=self._base(MANAGER=manager, ENABLE_SUSFS="true", SUSFS_VERSION="v2.2.0"),
                )
                self.assertEqual(proc_220.returncode, 0, msg=proc_220.stderr + proc_220.stdout)
                self.assertIn("::warning::", proc_220.stderr + proc_220.stdout)

    def test_rejects_invalid_lto_and_deny_full_lto(self) -> None:
        proc_invalid = _run_marble("validate-inputs", env=self._base(LTO="bogus"))
        self.assertNotEqual(proc_invalid.returncode, 0)

        proc_denied = _run_marble(
            "validate-inputs",
            env=self._base(LTO="full", MARBLE_DENY_FULL_LTO="true"),
        )
        self.assertNotEqual(proc_denied.returncode, 0)


class TestMatrix(unittest.TestCase):
    def test_all_sources_all_managers_susfs_routing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            gh_out = Path(tmp) / "github_output"
            proc = _run_marble(
                "matrix",
                env=_clean_env(
                    BUILD_SOURCE_ALL="true",
                    BUILD_NONE="true",
                    BUILD_KERNELSU="true",
                    BUILD_KERNELSU_NEXT="true",
                    BUILD_SUKISU_NOVA="true",
                    BUILD_BAKASU="true",
                    BUILD_FINASU="true",
                    ENABLE_SUSFS="true",
                    GITHUB_OUTPUT=str(gh_out),
                ),
            )
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            self.assertIn("::warning::", proc.stderr)
            self.assertIn("none", proc.stderr)
            self.assertIn("kernelsu", proc.stderr)

            items = json.loads(proc.stdout)["include"]
            self.assertEqual(len(items), 37)
            synk_items = [item for item in items if item["kernel_source"] == "synkaeon-6.6"]
            self.assertEqual([item["manager"] for item in synk_items], ["none"])
            for item in items:
                if item["manager"] in ("none", "kernelsu"):
                    self.assertEqual(item["enable_susfs"], "false", msg=item)
                else:
                    self.assertEqual(item["enable_susfs"], "true", msg=item)

            outputs = _parse_plain_kv(gh_out)
            for key in (
                "matrix",
                "seed_matrix",
                "fanout_matrix",
                "has_fanout",
                "seed_melt_matrix",
                "has_seed_melt",
                "fanout_melt_matrix",
                "has_fanout_melt",
                "seed_los_matrix",
                "has_seed_los",
                "fanout_los_matrix",
                "has_fanout_los",
                "has_susfs",
                "unique_managers",
                "total_jobs",
            ):
                self.assertIn(key, outputs, msg=f"missing GITHUB_OUTPUT key: {key}")

            self.assertEqual(outputs["total_jobs"], "37")
            self.assertEqual(outputs["has_seed_melt"], "true")
            self.assertEqual(outputs["has_fanout_melt"], "true")
            self.assertEqual(outputs["has_seed_los"], "true")
            self.assertEqual(outputs["has_fanout_los"], "true")
            self.assertEqual(outputs["has_susfs"], "true")
            self.assertEqual(len(json.loads(outputs["seed_melt_matrix"])["include"]), 1)
            self.assertEqual(len(json.loads(outputs["fanout_melt_matrix"])["include"]), 5)
            self.assertEqual(len(json.loads(outputs["seed_los_matrix"])["include"]), 6)
            self.assertEqual(len(json.loads(outputs["fanout_los_matrix"])["include"]), 25)
            self.assertEqual(outputs["unique_managers"], "bakasu,finasu,kernelsu,kernelsu-next,sukisu-nova")

    def test_synthetic_in_tree_ksu_guard_and_override(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_root = Path(tmp) / "repo"
            (tmp_root / "config").mkdir(parents=True)
            (tmp_root / "config" / "managers.json").write_text(
                (REPO_ROOT / "config" / "managers.json").read_text(encoding="utf-8"),
                encoding="utf-8",
            )
            sources = json.loads((REPO_ROOT / "config" / "kernel-sources.json").read_text(encoding="utf-8"))
            sources["melt"]["in_tree_ksu"] = True
            (tmp_root / "config" / "kernel-sources.json").write_text(json.dumps(sources), encoding="utf-8")

            gh_out = Path(tmp) / "github_output"
            proc_skip = _run_marble(
                "matrix",
                cwd=tmp_root,
                env=_clean_env(
                    BUILD_SOURCE_ALL="true",
                    BUILD_NONE="true",
                    BUILD_KERNELSU="true",
                    BUILD_KERNELSU_NEXT="true",
                    BUILD_SUKISU_NOVA="true",
                    BUILD_BAKASU="true",
                    BUILD_FINASU="true",
                    ENABLE_SUSFS="true",
                    GITHUB_OUTPUT=str(gh_out),
                ),
            )
            self.assertEqual(proc_skip.returncode, 0, msg=proc_skip.stderr + proc_skip.stdout)
            self.assertIn("melt includes in-tree KernelSU", proc_skip.stderr)
            self.assertIn("synkaeon-6.6 includes in-tree KernelSU", proc_skip.stderr)
            items_skip = json.loads(proc_skip.stdout)["include"]
            self.assertEqual(len(items_skip), 32)
            melt_skip = [item for item in items_skip if item["kernel_source"] == "melt"]
            self.assertEqual([item["manager"] for item in melt_skip], ["none"])
            synk_skip = [item for item in items_skip if item["kernel_source"] == "synkaeon-6.6"]
            self.assertEqual([item["manager"] for item in synk_skip], ["none"])

            proc_override = _run_marble(
                "matrix",
                cwd=tmp_root,
                env=_clean_env(
                    BUILD_SOURCE_ALL="true",
                    BUILD_NONE="true",
                    BUILD_KERNELSU="true",
                    BUILD_KERNELSU_NEXT="true",
                    BUILD_SUKISU_NOVA="true",
                    BUILD_BAKASU="true",
                    BUILD_FINASU="true",
                    ENABLE_SUSFS="true",
                    ALLOW_IN_TREE_KSU_CONFLICTS="true",
                    GITHUB_OUTPUT=str(gh_out),
                ),
            )
            self.assertEqual(proc_override.returncode, 0, msg=proc_override.stderr + proc_override.stdout)
            items_override = json.loads(proc_override.stdout)["include"]
            self.assertEqual(len(items_override), 42)
            melt_override = [item for item in items_override if item["kernel_source"] == "melt"]
            self.assertEqual(len(melt_override), 6)
            synk_override = [item for item in items_override if item["kernel_source"] == "synkaeon-6.6"]
            self.assertEqual(len(synk_override), 6)
            outputs = _parse_plain_kv(gh_out)
            self.assertEqual(outputs["total_jobs"], "42")
            self.assertEqual(len(json.loads(outputs["fanout_melt_matrix"])["include"]), 5)
            self.assertEqual(len(json.loads(outputs["fanout_los_matrix"])["include"]), 30)

    def test_seed_and_fanout_with_none_across_two_sources(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            gh_out = Path(tmp) / "github_output"
            env = _clean_env(
                BUILD_SOURCE_MELT="true",
                BUILD_SOURCE_LINEAGEOS_BRANCH="lineage-23.2",
                BUILD_NONE="true",
                BUILD_KERNELSU_NEXT="true",
                BUILD_BAKASU="true",
                GITHUB_OUTPUT=str(gh_out),
            )
            proc = _run_marble("matrix", env=env)
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)

            outputs = _parse_plain_kv(gh_out)
            self.assertEqual(outputs["has_fanout"], "true")
            self.assertEqual(outputs["has_seed_melt"], "true")
            self.assertEqual(outputs["has_fanout_melt"], "true")
            self.assertEqual(outputs["has_seed_los"], "true")
            self.assertEqual(outputs["has_fanout_los"], "true")
            self.assertEqual(outputs["has_susfs"], "false")
            self.assertEqual(len(json.loads(outputs["seed_melt_matrix"])["include"]), 1)
            self.assertEqual(len(json.loads(outputs["fanout_melt_matrix"])["include"]), 2)
            self.assertEqual(len(json.loads(outputs["seed_los_matrix"])["include"]), 1)
            self.assertEqual(len(json.loads(outputs["fanout_los_matrix"])["include"]), 2)
            self.assertEqual(outputs["unique_managers"], "bakasu,kernelsu-next")
            seed_items = json.loads(outputs["seed_matrix"])["include"]
            fanout_items = json.loads(outputs["fanout_matrix"])["include"]

            self.assertEqual(len(seed_items), 2)
            self.assertTrue(all(item["manager"] == "none" for item in seed_items))
            self.assertTrue(all(item["cache_mode"] == "seed" for item in seed_items))

            self.assertEqual(len(fanout_items), 4)
            self.assertTrue(all(item["cache_mode"] == "restore-only" for item in fanout_items))

            seed_stdout = _run_marble("matrix", "--print-seed", env=_clean_env(
                BUILD_SOURCE_MELT="true",
                BUILD_SOURCE_LINEAGEOS_BRANCH="lineage-23.2",
                BUILD_NONE="true",
                BUILD_KERNELSU_NEXT="true",
                BUILD_BAKASU="true",
            ))
            self.assertEqual(seed_stdout.returncode, 0, msg=seed_stdout.stderr)
            self.assertEqual(json.loads(seed_stdout.stdout)["include"], seed_items)

            fanout_stdout = _run_marble("matrix", "--print-fanout", env=_clean_env(
                BUILD_SOURCE_MELT="true",
                BUILD_SOURCE_LINEAGEOS_BRANCH="lineage-23.2",
                BUILD_NONE="true",
                BUILD_KERNELSU_NEXT="true",
                BUILD_BAKASU="true",
            ))
            self.assertEqual(fanout_stdout.returncode, 0, msg=fanout_stdout.stderr)
            self.assertEqual(json.loads(fanout_stdout.stdout)["include"], fanout_items)

    def test_seed_and_fanout_without_none_single_source(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            gh_out = Path(tmp) / "github_output"
            proc = _run_marble(
                "matrix",
                env=_clean_env(
                    BUILD_SOURCE_MELT="true",
                    BUILD_NONE="false",
                    BUILD_KERNELSU_NEXT="true",
                    BUILD_BAKASU="true",
                    GITHUB_OUTPUT=str(gh_out),
                ),
            )
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            outputs = _parse_plain_kv(gh_out)
            self.assertEqual(outputs["has_fanout"], "true")

            seed_items = json.loads(outputs["seed_matrix"])["include"]
            fanout_items = json.loads(outputs["fanout_matrix"])["include"]
            self.assertEqual(len(seed_items), 1)
            self.assertEqual(seed_items[0]["manager"], "kernelsu-next")
            self.assertEqual(seed_items[0]["cache_mode"], "seed")
            self.assertEqual(len(fanout_items), 1)
            self.assertEqual(fanout_items[0]["manager"], "bakasu")
            self.assertEqual(fanout_items[0]["cache_mode"], "restore-only")

    def test_susfs_first_seed_prefers_susfs_over_none_and_plain(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            gh_out = Path(tmp) / "github_output"
            proc = _run_marble(
                "matrix",
                env=_clean_env(
                    BUILD_SOURCE_SYNKAEON_6_6="latest",
                    BUILD_NONE="true",
                    BUILD_KERNELSU="true",
                    BUILD_KERNELSU_NEXT="true",
                    BUILD_BAKASU="true",
                    ENABLE_SUSFS="true",
                    ALLOW_IN_TREE_KSU_CONFLICTS="true",
                    GITHUB_OUTPUT=str(gh_out),
                ),
            )
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            outputs = _parse_plain_kv(gh_out)
            seed_items = json.loads(outputs["seed_matrix"])["include"]
            fanout_items = json.loads(outputs["fanout_matrix"])["include"]
            self.assertEqual(len(seed_items), 1)
            self.assertEqual(seed_items[0]["manager"], "kernelsu-next")
            self.assertEqual(seed_items[0]["enable_susfs"], "true")
            self.assertEqual(seed_items[0]["susfs_kernel_branch"], "gki-android15-6.6")
            self.assertEqual(seed_items[0]["cache_mode"], "seed")
            self.assertEqual(len(fanout_items), 3)
            self.assertTrue(all(item["cache_mode"] == "restore-only" for item in fanout_items))

    def test_synkaeon_version_selector_all_seeds_per_version(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            gh_out = Path(tmp) / "github_output"
            proc = _run_marble(
                "matrix",
                env=_clean_env(
                    BUILD_SOURCE_SYNKAEON_6_6="all",
                    BUILD_NONE="true",
                    BUILD_KERNELSU_NEXT="true",
                    ALLOW_IN_TREE_KSU_CONFLICTS="true",
                    GITHUB_OUTPUT=str(gh_out),
                ),
            )
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            outputs = _parse_plain_kv(gh_out)
            seed_items = json.loads(outputs["seed_los_matrix"])["include"]
            fanout_items = json.loads(outputs["fanout_los_matrix"])["include"]
            self.assertEqual(len(seed_items), 3)
            self.assertEqual(len(fanout_items), 3)
            self.assertEqual(
                [item["label"] for item in seed_items],
                [
                    "synkaeon-6.6-none",
                    "synkaeon-6.6.164-none",
                    "synkaeon-6.6.144-none",
                ],
            )
            self.assertEqual(
                [item["source_ref"] for item in seed_items],
                [
                    "",
                    "230ce68d6266d95254edbb172a9d2dc5a7e9f964",
                    "c0f2be6804da8b26aa4fbabc32f6c4d5c06545c9",
                ],
            )

    def test_single_source_single_manager_no_fanout(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            gh_out = Path(tmp) / "github_output"
            proc = _run_marble(
                "matrix",
                env=_clean_env(
                    BUILD_SOURCE_MELT="true",
                    BUILD_KERNELSU_NEXT="true",
                    GITHUB_OUTPUT=str(gh_out),
                ),
            )
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            outputs = _parse_plain_kv(gh_out)
            self.assertEqual(outputs["has_fanout"], "false")

            seed_items = json.loads(outputs["seed_matrix"])["include"]
            fanout_items = json.loads(outputs["fanout_matrix"])["include"]
            self.assertEqual(len(seed_items), 1)
            self.assertEqual(seed_items[0]["cache_mode"], "seed")
            self.assertEqual(fanout_items, [])


class TestParseManagerLog(unittest.TestCase):
    def _run_case(self, tmp_path: Path, name: str, log_text: str, refs_initial: str = "") -> dict[str, str]:
        case_dir = tmp_path / name
        release_dir = case_dir / "release"
        release_dir.mkdir(parents=True, exist_ok=True)
        (release_dir / "build.log").write_text(log_text, encoding="utf-8")
        refs_file = case_dir / "resolved-refs.env"
        refs_file.write_text(refs_initial, encoding="utf-8")

        proc = _run_marble(
            "parse-manager-log",
            env=_clean_env(
                MANAGER="bakasu",
                KERNEL_DIR=str(case_dir),
                RELEASE_DIR="release",
                RESOLVED_REFS_FILE=str(refs_file),
            ),
        )
        self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
        return _parse_env_file(refs_file)

    def test_manager_none_is_silent_and_writes_nothing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            case_dir = Path(tmp) / "none"
            (case_dir / "release").mkdir(parents=True)
            refs_file = case_dir / "resolved-refs.env"
            proc = _run_marble(
                "parse-manager-log",
                env=_clean_env(
                    MANAGER="none",
                    KERNEL_DIR=str(case_dir),
                    RELEASE_DIR="release",
                    RESOLVED_REFS_FILE=str(refs_file),
                ),
            )
            self.assertEqual(proc.returncode, 0)
            self.assertEqual(proc.stdout, "")
            self.assertEqual(proc.stderr, "")
            self.assertFalse(refs_file.exists())

    def test_seeded_code_preserved(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            parsed = self._run_case(
                Path(tmp),
                "seeded_code_preserved",
                "CC drivers/example.o\n",
                refs_initial="source_commit=abc123\nmanager_build_version_code=33203\n",
            )
            self.assertEqual(parsed["source_commit"], "abc123")
            self.assertEqual(parsed["manager_build_version_code"], "33203")

    def test_quoting_safety(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            marker = tmp_path / "pwned"
            tricky = f"v4.1.0 (test) $(touch {marker}) it's"
            parsed = self._run_case(
                tmp_path,
                "quoting_safety",
                f"-- BakaSU version name: {tricky}\n",
            )
            self.assertFalse(marker.exists())
            self.assertEqual(parsed["manager_build_version_name"], tricky)

    def test_sukisu_plain_ultra_and_resukisu(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            plain = self._run_case(
                tmp_path,
                "sukisu_plain",
                "-- SukiSU version: 40820 [v4.1.4-deadbeef@HEAD]\n",
            )
            self.assertEqual(plain["manager_build_version_code"], "40820")
            self.assertEqual(plain["manager_build_version_name"], "v4.1.4-deadbeef@HEAD")

            ultra = self._run_case(
                tmp_path,
                "sukisu_ultra",
                "-- SukiSU-Ultra version: 40813 [v4.1.3-b88403d2@HEAD]\n",
            )
            self.assertEqual(ultra["manager_build_version_code"], "40813")
            self.assertEqual(ultra["manager_build_version_name"], "v4.1.3-b88403d2@HEAD")

            resukisu = self._run_case(
                tmp_path,
                "resukisu",
                "-- ReSukiSU version code: 34989\n"
                "-- ReSukiSU version name: v4.1.0-d0f59d06@ReSukiSU\n"
                "-- Supported Unofficial Manager: MKSU, RKSU, KOWSU, SukiSU-Ultra, ReSukiSU\n",
            )
            self.assertEqual(resukisu["manager_build_version_code"], "34989")
            self.assertEqual(resukisu["manager_build_version_name"], "v4.1.0-d0f59d06@ReSukiSU")
            self.assertEqual(resukisu["manager_supported_line"], "MKSU,RKSU,KOWSU,SukiSU-Ultra,ReSukiSU")

    def test_sukisu_nova_and_bakasu(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            nova = self._run_case(
                tmp_path,
                "sukisu_nova",
                "-- SukiSU-Nova version: 30201 [v3.0.0-4bec532d@builtin]\n",
            )
            self.assertEqual(nova["manager_build_version_code"], "30201")
            self.assertEqual(nova["manager_build_version_name"], "v3.0.0-4bec532d@builtin")

            bakasu = self._run_case(
                tmp_path,
                "bakasu",
                "-- BakaSU version code: 35354\n"
                "-- BakaSU version name: v1.0.0-177b0144@main\n"
                "-- Supported Managers: KernelSU Official, KOWSU, BakaSU \n"
                "-- Custom KernelSU Manager signature size: 0x377\n"
                "-- Custom KernelSU Manager signature hash: "
                "d3469712b6214462764a1d8d3e5cbe1d6819a0b629791b9f4101867821f1df64\n",
            )
            self.assertEqual(bakasu["manager_build_version_code"], "35354")
            self.assertEqual(bakasu["manager_build_version_name"], "v1.0.0-177b0144@main")
            ksun_plural = self._run_case(
                tmp_path,
                "ksun_plural_sigs",
                "-- KernelSU-Next version: 33500\n"
                "-- KernelSU-Next tag: v3.4.2\n"
                "-- KernelSU-Next Manager signatures: "
                "0x3e6:79e590113c4c4c0c222978e413a5faa801666957b1212a328e46c00c69821bf7,"
                "0x338:f26471a28031130362bce7eebffb9a0b8afc3095f163ce0c75a309f03b644a1f\n",
            )
            self.assertEqual(ksun_plural["manager_build_version_code"], "33500")
            self.assertEqual(ksun_plural["manager_build_tag"], "v3.4.2")
            self.assertEqual(ksun_plural["manager_signature_size"], "0x3e6")
            self.assertEqual(
                ksun_plural["manager_signature_hash"],
                "79e590113c4c4c0c222978e413a5faa801666957b1212a328e46c00c69821bf7",
            )
            self.assertEqual(bakasu["manager_supported_line"], "KernelSU Official,KOWSU,BakaSU")
            self.assertEqual(bakasu["manager_signature_size"], "0x377")
            self.assertEqual(
                bakasu["manager_signature_hash"],
                "d3469712b6214462764a1d8d3e5cbe1d6819a0b629791b9f4101867821f1df64",
            )

            finasu = self._run_case(
                tmp_path,
                "finasu",
                "-- KernelSU version: 33467\n"
                "-- KernelSU version full: v2.2.2-28f435b1@master\n"
                "-- KernelSU Manager signature size: 0x033b\n"
                "-- KernelSU Manager signature hash: "
                "c371061b19d8c7d7d6133c6a9bafe198fa944e50c1b31c9d8daa8d7f1fc2d2d6\n",
            )
            self.assertEqual(finasu["manager_build_version_code"], "33467")
            self.assertEqual(finasu["manager_build_version_name"], "v2.2.2-28f435b1@master")
            self.assertEqual(finasu["manager_signature_size"], "0x033b")
            self.assertEqual(
                finasu["manager_signature_hash"],
                "c371061b19d8c7d7d6133c6a9bafe198fa944e50c1b31c9d8daa8d7f1fc2d2d6",
            )

    def test_strips_trailing_dirty_from_version_name(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            stripped = self._run_case(
                tmp_path,
                "bakasu_dirty_suffix",
                "-- BakaSU version code: 35354\n"
                "-- BakaSU version name: v1.0.0-177b0144-dirty\n",
            )
            self.assertEqual(stripped["manager_build_version_name"], "v1.0.0-177b0144")

            kept = self._run_case(
                tmp_path,
                "bakasu_non_trailing_dirty",
                "-- BakaSU version name: v1.0.0-dirty@main\n",
            )
            self.assertEqual(kept["manager_build_version_name"], "v1.0.0-dirty@main")


class TestPackageNameAndBanner(unittest.TestCase):
    def test_locked_format_with_kver_from_makefile(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            kernel_dir = tmp_path / "kernel"
            kernel_dir.mkdir()
            (kernel_dir / "Makefile").write_text(
                "VERSION = 5\nPATCHLEVEL = 10\nSUBLEVEL = 269\nEXTRAVERSION =\n",
                encoding="utf-8",
            )
            refs_file = tmp_path / "resolved-refs.env"
            refs_file.write_text(
                "manager_build_version_name='v3.2.0@KernelSU-Next'\n"
                "manager_build_version_code=33203\n"
                "susfs_reported_version=v2.2.0\n",
                encoding="utf-8",
            )
            env = _clean_env(
                KERNEL_SOURCE="lineageos-23.2",
                ROM_FAMILY="los",
                KERNEL_DIR=str(kernel_dir),
                KERNEL_SOURCE_ENV_FILE=str(tmp_path / "missing-ks.env"),
                RESOLVED_REFS_FILE=str(refs_file),
                MANAGER="kernelsu-next",
                ENABLE_SUSFS="true",
                GITHUB_RUN_NUMBER="9",
            )
            proc = _run_marble("package-name", env=env)
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            self.assertEqual(
                proc.stdout.strip(),
                "AK3_marble_LOS_lineageos-23.2_android12-5.10-269_ksunext-v3.2.0-code33203_susfs-v2.2.0_r9.zip",
            )

    def test_explicit_package_family_beats_stale_env_file(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            release_dir = tmp_path / "release"
            release_dir.mkdir()
            stale_env = release_dir / "kernel-source.env"
            stale_env.write_text(
                "KERNEL_SOURCE=melt\nROM_FAMILY=hyperos\nPACKAGE_FAMILY=MELT\n",
                encoding="utf-8",
            )
            env = _clean_env(
                KERNEL_SOURCE="lineageos-23.2",
                ROM_FAMILY="los",
                PACKAGE_FAMILY="LOS",
                KERNEL_VERSION="5.10.269",
                KERNEL_SOURCE_ENV_FILE=str(stale_env),
                RESOLVED_REFS_FILE=str(tmp_path / "missing.env"),
                MANAGER="none",
                ENABLE_SUSFS="false",
                GITHUB_RUN_NUMBER="12",
            )
            proc = _run_marble("package-name", env=env)
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            self.assertEqual(
                proc.stdout.strip(),
                "AK3_marble_LOS_lineageos-23.2_android12-5.10-269_noroot_r12.zip",
            )

    def test_banner_includes_kernel_version_without_ascii_art(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            refs_file = tmp_path / "resolved-refs.env"
            refs_file.write_text(
                "manager_build_version_name=v3.2.0\n"
                "manager_build_version_code=33203\n"
                "susfs_reported_version=v2.2.0\n",
                encoding="utf-8",
            )
            env = _clean_env(
                KERNEL_SOURCE="lineageos-23.2",
                ROM_FAMILY="los",
                KERNEL_VERSION="5.10.269",
                LTO="thin",
                KERNEL_SOURCE_ENV_FILE=str(tmp_path / "missing-ks.env"),
                RESOLVED_REFS_FILE=str(refs_file),
                MANAGER="kernelsu-next",
                ENABLE_SUSFS="true",
                GITHUB_RUN_NUMBER="9",
            )
            proc = _run_marble("banner", env=env)
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            self.assertIn("Marble Kernel", proc.stdout)
            self.assertIn("Family   : LOS", proc.stdout)
            self.assertIn("Source   : lineageos-23.2", proc.stdout)
            self.assertIn("Kernel   : android12-5.10-269", proc.stdout)
            self.assertIn("SUSFS    : v2.2.0", proc.stdout)
            self.assertIn("LTO      : thin", proc.stdout)
            self.assertNotIn("██", proc.stdout)


class TestAuditZip(unittest.TestCase):
    def test_valid_zip_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            case_dir = Path(tmp) / "valid"
            release_dir = _build_zip_fixture(case_dir)
            proc = _run_marble("audit-zip", env=_clean_env(KERNEL_DIR=str(case_dir), RELEASE_DIR="release"))
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)

            expected_sha = hashlib.sha256(
                (release_dir / "AK3_marble_MELT_melt_noroot_r1.zip").read_bytes()
            ).hexdigest()
            audit = _parse_plain_kv(release_dir / "zip-audit.txt")
            self.assertEqual(audit["zip_sha256"], expected_sha)
            self.assertEqual(audit["image_match"], "true")
            for key in ("zip_path", "zip_size", "zip_entries", "image_file_type"):
                self.assertIn(key, audit)

    def test_corrupt_zip_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            case_dir = Path(tmp) / "corrupt"
            release_dir = _build_zip_fixture(case_dir)
            (release_dir / "AK3_marble_MELT_melt_noroot_r1.zip").write_bytes(b"not a valid zip")
            proc = _run_marble("audit-zip", env=_clean_env(KERNEL_DIR=str(case_dir), RELEASE_DIR="release"))
            self.assertNotEqual(proc.returncode, 0)

    def test_bad_zip_sha256_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            case_dir = Path(tmp) / "badsha"
            release_dir = _build_zip_fixture(case_dir)
            (release_dir / "zip-name.env").write_text(
                f"zip_name=AK3_marble_MELT_melt_noroot_r1.zip\nzip_sha256={'0' * 64}\n",
                encoding="utf-8",
            )
            proc = _run_marble("audit-zip", env=_clean_env(KERNEL_DIR=str(case_dir), RELEASE_DIR="release"))
            self.assertNotEqual(proc.returncode, 0)

    def test_mismatched_image_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            case_dir = Path(tmp) / "mismatch"
            _build_zip_fixture(case_dir, tamper_zip_image=True)
            proc = _run_marble("audit-zip", env=_clean_env(KERNEL_DIR=str(case_dir), RELEASE_DIR="release"))
            self.assertNotEqual(proc.returncode, 0)

    def test_missing_required_entry_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            case_dir = Path(tmp) / "missing"
            _build_zip_fixture(case_dir, omit_entry="tools/magiskboot")
            proc = _run_marble("audit-zip", env=_clean_env(KERNEL_DIR=str(case_dir), RELEASE_DIR="release"))
            self.assertNotEqual(proc.returncode, 0)

    def test_readme_entry_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            case_dir = Path(tmp) / "readme"
            _build_zip_fixture(case_dir, include_readme=True)
            proc = _run_marble("audit-zip", env=_clean_env(KERNEL_DIR=str(case_dir), RELEASE_DIR="release"))
            self.assertNotEqual(proc.returncode, 0)


class TestWriteBuildInfo(unittest.TestCase):
    def test_writes_existing_and_extended_fields(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            case_dir = Path(tmp) / "kernel"
            release_dir = case_dir / "release"
            release_dir.mkdir(parents=True)
            (release_dir / "build-info.txt").write_text(
                "\n".join([
                    "kernel_source=lineageos-23.2",
                    "kernel_source_display=LineageOS (23.2)",
                    "kernel_source_author=LineageOS",
                    "rom_family=los",
                    "rom_support=LineageOS and LOS-based custom ROMs only",
                    "supported_rom_label=LineageOS",
                    "defconfig_mode=gki_fragments",
                    "defconfig=",
                    "base_defconfig=gki_defconfig",
                    "config_fragments=vendor/waipio_GKI.config vendor/xiaomi_GKI.config vendor/marble_GKI.config",
                    "source_repo=LineageOS/android_kernel_xiaomi_sm8450",
                    "source_ref=lineage-23.2",
                    "source_commit=490755fcc6ccddb2fe73e66d3d76af0eda226372",
                    "workflow_run=https://github.com/mohdakil2426/marble-kernel-builder/actions/runs/77",
                    "runner_image_os=ubuntu24",
                    "runner_image_version=20261229.1.0",
                    "android_clang_version=LLVM 22.1.8",
                    "android_clang_commit=",
                    "toolchain=llvm-22.1.8",
                    "toolchain_digest=8d5d1e52a06e1c10e457fd36489047053ac451ddad9c88017b0d0fc6b8e5d4c0",
                    "lto=thin",
                    "package_family=LOS",
                    "quality_channel=experimental",
                    "quality_label=los-experimental",
                    "build_scope=image-only",
                    "ccache_key=marble-builder-ccache-v5-test",
                    "ccache_hit=true",
                    "cache_backend=ghcr-oras",
                    "cache_restore_tier=exact",
                    "thinlto_cache_key=marble-builder-thinlto-v2-test",
                    "thinlto_cache_hit=false",
                    "thinlto_cache_files=128",
                    "thinlto_cache_bytes=52428800",
                    "runner_nproc=4",
                    "runner_mem_total_gib=15.6",
                    "runner_swap_gib=16.0",
                    "disk_available_before_build_gib=84",
                    "jobs_used=4",
                    "peak_rss_mb=4096",
                    "anykernel3_commit=dca9dc370838d919d56c1f59ec78b27a14a72c68",
                    "manager=bakasu",
                    "manager_repo=Baka-SU/BakaSU",
                    "manager_ref=main",
                    "manager_commit=177b01443840436b982276ec35bf2876cfec2713",
                    "manager_tag=v1.0.0",
                    "manager_version_code=35354",
                    "manager_version_method=wild-rev-list",
                    "manager_setup_path=kernel/setup.sh",
                    "manager_build_version_code=35354",
                    "manager_build_version_name=v1.0.0-177b0144@main",
                    "manager_build_tag=v1.0.0",
                    "manager_signature_size=0x377",
                    "manager_signature_hash=d3469712b6214462764a1d8d3e5cbe1d6819a0b629791b9f4101867821f1df64",
                    "manager_supported_line=KernelSU Official,KOWSU,BakaSU",
                    "enable_susfs=true",
                    "susfs_version=v2.2.0",
                    "susfs_kernel_branch=gki-android12-5.10",
                    "susfs_ref=4003ecf2d01c6d13fa8edf6c4f2607365738dc3d",
                    "susfs_commit=4003ecf2d01c6d13fa8edf6c4f2607365738dc3d",
                    "susfs_reported_version=v2.2.0",
                    "susfs_url="
                    "https://gitlab.com/simonpunk/susfs4ksu/-/commit/4003ecf2d01c6d13fa8edf6c4f2607365738dc3d",
                ]) + "\n",
                encoding="utf-8",
            )
            (release_dir / "zip-name.env").write_text(
                "zip_name=AK3_marble_LOS_lineageos-23.2_bakasu-v1.0.0-code35354_susfs-v2.2.0_r77.zip\n"
                "zip_sha256=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855\n"
                "zip_size_bytes=18432000\n",
                encoding="utf-8",
            )

            proc = _run_marble("write-build-info", env=_clean_env(KERNEL_DIR=str(case_dir), RELEASE_DIR="release"))
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)

            data = json.loads((release_dir / "build-info.json").read_text(encoding="utf-8"))

            # Existing keys
            self.assertEqual(data["source"]["repo"], "LineageOS/android_kernel_xiaomi_sm8450")
            self.assertEqual(data["source"]["ref"], "lineage-23.2")
            self.assertEqual(data["source"]["commit"], "490755fcc6ccddb2fe73e66d3d76af0eda226372")
            self.assertEqual(data["workflow"]["runner_image_os"], "ubuntu24")
            self.assertEqual(data["workflow"]["runner_image_version"], "20261229.1.0")
            self.assertEqual(data["compiler"]["android_clang_version"], "LLVM 22.1.8")
            self.assertEqual(data["compiler"]["android_clang_commit"], "")
            self.assertEqual(data["cache"]["ccache_key"], "marble-builder-ccache-v5-test")
            self.assertEqual(data["cache"]["ccache_hit"], "true")
            self.assertEqual(data["cache"]["backend"], "ghcr-oras")
            self.assertEqual(data["cache"]["restore_tier"], "exact")
            self.assertEqual(data["cache"]["thinlto_cache_key"], "marble-builder-thinlto-v2-test")
            self.assertEqual(data["cache"]["thinlto_cache_hit"], "false")
            self.assertEqual(data["build"]["lto"], "thin")
            self.assertEqual(data["build"]["toolchain"], "llvm-22.1.8")
            self.assertEqual(data["build"]["package_family"], "LOS")
            self.assertEqual(data["build"]["quality_channel"], "experimental")
            self.assertEqual(data["build"]["quality_label"], "los-experimental")
            self.assertEqual(data["build"]["scope"], "image-only")
            self.assertEqual(data["manager"]["name"], "bakasu")
            self.assertEqual(data["manager"]["repo"], "Baka-SU/BakaSU")
            self.assertEqual(data["manager"]["build"]["version_code"], "35354")
            self.assertEqual(data["manager"]["build"]["version_name"], "v1.0.0-177b0144@main")
            self.assertEqual(
                data["manager"]["build"]["supported"],
                ["KernelSU Official", "KOWSU", "BakaSU"],
            )
            self.assertIs(data["susfs"]["enabled"], True)
            self.assertEqual(data["susfs"]["reported_version"], "v2.2.0")
            self.assertEqual(data["artifact"]["zip_sha256"], "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
            self.assertEqual(str(data["artifact"]["zip_size_bytes"]), "18432000")

            # Extended Phase 3 keys
            self.assertEqual(data["source"]["preset"], "lineageos-23.2")
            self.assertEqual(data["source"]["display"], "LineageOS (23.2)")
            self.assertEqual(data["source"]["author"], "LineageOS")
            self.assertEqual(data["source"]["rom_family"], "los")
            self.assertEqual(data["source"]["rom_support"], "LineageOS and LOS-based custom ROMs only")
            self.assertEqual(data["source"]["supported_rom_label"], "LineageOS")
            self.assertEqual(data["source"]["defconfig_mode"], "gki_fragments")
            self.assertEqual(data["source"]["defconfig"], "")
            self.assertEqual(data["source"]["base_defconfig"], "gki_defconfig")
            self.assertEqual(
                data["source"]["config_fragments"],
                ["vendor/waipio_GKI.config", "vendor/xiaomi_GKI.config", "vendor/marble_GKI.config"],
            )
            self.assertEqual(
                data["compiler"]["toolchain_digest"],
                "8d5d1e52a06e1c10e457fd36489047053ac451ddad9c88017b0d0fc6b8e5d4c0",
            )
            self.assertEqual(data["runner"]["nproc"], "4")
            self.assertEqual(data["runner"]["mem_total_gib"], "15.6")
            self.assertEqual(data["runner"]["swap_gib"], "16.0")
            self.assertEqual(data["runner"]["disk_available_before_build_gib"], "84")
            self.assertEqual(data["runner"]["jobs_used"], "4")
            self.assertEqual(data["runner"]["peak_rss_mb"], "4096")
            self.assertEqual(data["cache"]["thinlto_cache_files"], "128")
            self.assertEqual(data["cache"]["thinlto_cache_bytes"], "52428800")
            self.assertEqual(data["artifact"]["anykernel3_commit"], "dca9dc370838d919d56c1f59ec78b27a14a72c68")
            self.assertEqual(data["manager"]["version_method"], "wild-rev-list")


class TestMatrixSummary(unittest.TestCase):
    def test_multi_source_summary_preserves_both_sources(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            artifacts_dir = Path(tmp) / "artifacts"
            summary_path = Path(tmp) / "matrix-summary.md"

            _make_summary_artifact(
                artifacts_dir / "marble-flash-melt-kernelsu-next-susfs-image-only-r9",
                kernel_source="melt",
                kernel_source_display="Melt",
                kernel_source_author="Melt",
                rom_support="Official Xiaomi stock HyperOS only",
                package_family="MELT",
                source_repo="mohdakil2426/android_kernel_xiaomi_marble",
                source_ref="melt-rebase",
                source_commit="fb35f6d7056c12ea62094aee45ea10bf903dec37",
                toolchain="android-r416183b",
                compiler_version="clang-r416183b",
                compiler_commit="6e3223f76384455acde43affde3df0ea9df66c0d",
                defconfig_mode="single",
                defconfig="marble_defconfig",
                base_defconfig="",
                manager="kernelsu-next",
                manager_repo="pershoot/KernelSU-Next",
                manager_ref="dev-susfs",
                manager_commit="5a8a604a9078c2fbfb50e2b0cba87b3a6f4da1c2",
                build_code="33201",
                build_name="v3.2.0",
                zip_name="AK3_marble_MELT_melt_ksunext-v3.2.0-code33201_susfs-v2.2.0_r9.zip",
            )
            _make_summary_artifact(
                artifacts_dir / "marble-flash-lineageos-23.2-bakasu-susfs-image-only-r9",
                kernel_source="lineageos-23.2",
                kernel_source_display="LineageOS (23.2)",
                kernel_source_author="LineageOS",
                rom_support="LineageOS and LOS-based custom ROMs only",
                package_family="LOS",
                source_repo="LineageOS/android_kernel_xiaomi_sm8450",
                source_ref="lineage-23.2",
                source_commit="490755fcc6ccddb2fe73e66d3d76af0eda226372",
                toolchain="llvm-22.1.8",
                compiler_version="LLVM 22.1.8",
                compiler_commit="",
                defconfig_mode="gki_fragments",
                defconfig="marble_defconfig",
                base_defconfig="gki_defconfig",
                manager="bakasu",
                manager_repo="Baka-SU/BakaSU",
                manager_ref="main",
                manager_commit="177b01443840436b982276ec35bf2876cfec2713",
                build_code="35354",
                build_name="v1.0.0-177b0144@main",
                zip_name="AK3_marble_LOS_lineageos-23.2_bakasu-v1.0.0-177b0144-code35354_susfs-v2.2.0_r9.zip",
            )

            proc = _run_marble(
                "matrix-summary",
                env=_clean_env(
                    MATRIX_ARTIFACTS_DIR=str(artifacts_dir),
                    MATRIX_SUMMARY=str(summary_path),
                    BUILD_SCOPE="image-only",
                    SOURCE_RUN_NUMBER="9",
                    GITHUB_RUN_NUMBER="9",
                ),
            )
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            text = summary_path.read_text(encoding="utf-8")

            for expected in (
                "Melt",
                "LineageOS (23.2)",
                "Official Xiaomi stock HyperOS only",
                "LineageOS and LOS-based custom ROMs only",
                "mohdakil2426/android_kernel_xiaomi_marble",
                "LineageOS/android_kernel_xiaomi_sm8450",
                "fb35f6d7",
                "490755fc",
                "android-r416183b",
                "llvm-22.1.8",
                "AK3_marble_MELT_melt_ksunext-v3.2.0-code33201_susfs-v2.2.0_r9.zip",
                "AK3_marble_LOS_lineageos-23.2_bakasu-v1.0.0-177b0144-code35354_susfs-v2.2.0_r9.zip",
                "100 / 100 (100.00%)",
                "<details>\n<summary><b>ccache -s details (2 builds)</b></summary>",
            ):
                self.assertIn(expected, text, msg=f"Missing {expected!r} in multi-source matrix-summary.md")

    def test_deduplicated_source_cards_none_dash_and_telemetry_columns(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            artifacts_dir = Path(tmp) / "artifacts"
            summary_path = Path(tmp) / "matrix-summary.md"

            shared = dict(
                kernel_source="lineageos-23.2",
                kernel_source_display="LineageOS (23.2)",
                kernel_source_author="LineageOS",
                rom_support="LineageOS and LOS-based custom ROMs only",
                package_family="LOS",
                source_repo="LineageOS/android_kernel_xiaomi_sm8450",
                source_ref="lineage-23.2",
                source_commit="490755fcc6ccddb2fe73e66d3d76af0eda226372",
                toolchain="llvm-22.1.8",
                compiler_version="LLVM 22.1.8",
                compiler_commit="",
                defconfig_mode="gki_fragments",
                defconfig="marble_defconfig",
                base_defconfig="gki_defconfig",
            )
            susfs_v240 = "6f9968f20f0afa11a21f40ed159262c3b3881c73"
            specs = [
                ("none", "", "", "", "", "", "false", "", "AK3_marble_LOS_lineageos-23.2_noroot_r10.zip"),
                ("kernelsu", "tiann/KernelSU", "main", "a3958a6a", "33200", "v3.3.2", "false", "", "AK3_marble_LOS_lineageos-23.2_ksu_r10.zip"),
                ("kernelsu-next", "pershoot/KernelSU-Next", "dev-susfs", "63da0cb8", "33500", "v3.4.2", "true", susfs_v240, "AK3_marble_LOS_lineageos-23.2_ksunext_r10.zip"),
                ("sukisu-nova", "SukiSU-Nova/SukiSU-Nova", "builtin", "4bec532d", "30201", "v3.0.0-4bec532d@HEAD", "true", susfs_v240, "AK3_marble_LOS_lineageos-23.2_nova_r10.zip"),
                ("bakasu", "Baka-SU/BakaSU", "main", "177b0144", "35354", "v1.0.0", "true", susfs_v240, "AK3_marble_LOS_lineageos-23.2_bakasu_r10.zip"),
            ]
            for idx, (mgr, mrepo, mref, mcommit, code, name, en_susfs, scommit, zname) in enumerate(specs):
                adir = artifacts_dir / f"marble-flash-los-{mgr}-image-only-r10"
                _make_summary_artifact(
                    adir,
                    **shared,
                    manager=mgr,
                    manager_repo=mrepo,
                    manager_ref=mref,
                    manager_commit=mcommit,
                    build_code=code,
                    build_name=name,
                    zip_name=zname,
                    enable_susfs=en_susfs,
                    susfs_commit=scommit,
                )
                info_txt = adir / "build-info.txt"
                content = info_txt.read_text(encoding="utf-8")
                if en_susfs == "true":
                    content = content.replace("susfs_version=v2.2.0", "susfs_version=v2.4.0").replace(
                        "susfs_reported_version=v2.2.0", "susfs_reported_version=v2.4.0"
                    )
                if idx == 0:
                    # Populated telemetry on first row
                    content += "jobs_used=4\npeak_rss_mb=4096\nthinlto_cache_bytes=52428800\n"
                info_txt.write_text(content, encoding="utf-8")

            proc = _run_marble(
                "matrix-summary",
                env=_clean_env(
                    MATRIX_ARTIFACTS_DIR=str(artifacts_dir),
                    MATRIX_SUMMARY=str(summary_path),
                    BUILD_SCOPE="image-only",
                    GITHUB_RUN_NUMBER="10",
                ),
            )
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            text = summary_path.read_text(encoding="utf-8")

            # Deduplicated 4-tuple source card heading appears exactly once despite mixed SUSFS commits
            self.assertEqual(text.count("### LineageOS (23.2) (`lineageos-23.2` · `llvm-22.1.8` · LTO `thin`)"), 1)
            self.assertIn("`v2.4.0` (3 builds) · Disabled (2 builds)", text)
            # Manager 'none' renders em-dash version
            self.assertIn("| **LineageOS (23.2)** | **No Manager** | `—` | `—` | — | ✅ passed |", text)
            # Folded ccache -s section
            self.assertIn("<details>\n<summary><b>ccache -s details (5 builds)</b></summary>", text)
            # Telemetry columns: header + populated row + '—' fallback row
            self.assertIn(
                "| Source | Manager | Backend | Restore tier | ccache | ThinLTO | Hit rate | Jobs | Peak RSS | ThinLTO size |",
                text,
            )
            self.assertIn("| `4` | 4096 MB | 50M |", text)
            # gki_fragments takes precedence over leaked marble_defconfig default
            self.assertIn("`gki_defconfig` + vendor fragments · mode `gki_fragments`", text)
            self.assertNotIn("`marble_defconfig` · mode `gki_fragments`", text)
            # Trailing @HEAD stripped from top display tables and source_groups count used
            self.assertIn("| **SukiSU-Nova** | `v3.0.0-4bec532d` |", text)
            top_tables = text.split("<!-- marble-ci-cache-start -->", 1)[0]
            self.assertNotIn("`v3.0.0-4bec532d@HEAD`", top_tables)
            self.assertIn("**1** source(s) · **1** source configuration(s)", text)
            self.assertIn("| — | — | — |", text)


class TestCommonHelpers(unittest.TestCase):
    def test_format_kernel_base_and_synkaeon_summaries(self) -> None:
        sys.path.insert(0, str(REPO_ROOT / "scripts"))
        from marble_lib.common import format_kernel_base

        self.assertEqual(format_kernel_base({"kernel_base": "android15-6.6"}), "android15-6.6")
        self.assertEqual(format_kernel_base({"kernel_source": "synkaeon-6.6"}), "android15-6.6")
        self.assertEqual(format_kernel_base({"kernel_version": "6.6.166"}), "android15-6.6")
        self.assertEqual(format_kernel_base({"kernel_source": "melt", "kernel_version": "5.10.266"}), "android12-5.10")
        self.assertEqual(format_kernel_base({}), "android12-5.10")

        with tempfile.TemporaryDirectory() as tmp:
            case_dir = Path(tmp) / "kernel"
            release_dir = case_dir / "release"
            release_dir.mkdir(parents=True)
            (release_dir / "zip-name.env").write_text(
                "zip_name=AK3_marble_LOS_synkaeon-6.6_android15-6.6-166_noroot_r11.zip\nzip_sha256=deadbeef\n",
                encoding="utf-8",
            )
            (release_dir / "build-info.txt").write_text(
                "\n".join([
                    "kernel_source=synkaeon-6.6",
                    "kernel_source_display=Synkaeon (6.6)",
                    "kernel_source_author=Synkaeon",
                    "kernel_base=android15-6.6",
                    "source_repo=Synkaeon-Devices/kernel_xiaomi_sm8450",
                    "source_ref=cnb-6.6",
                    "source_commit=964348b15c07c1619c63179d498f146d6d443429",
                    "manager=none",
                    "enable_susfs=false",
                ]) + "\n",
                encoding="utf-8",
            )
            proc_bs = _run_marble(
                "build-summary",
                env=_clean_env(KERNEL_DIR=str(case_dir), RELEASE_DIR="release", GITHUB_RUN_NUMBER="11"),
            )
            self.assertEqual(proc_bs.returncode, 0, msg=proc_bs.stderr + proc_bs.stdout)
            self.assertIn("`android15-6.6`", (release_dir / "summary.md").read_text(encoding="utf-8"))

            artifacts_dir = Path(tmp) / "artifacts"
            adir = artifacts_dir / "marble-flash-synkaeon-6.6-none-image-only-r11"
            _make_summary_artifact(
                adir,
                kernel_source="synkaeon-6.6",
                kernel_source_display="Synkaeon (6.6)",
                kernel_source_author="Synkaeon",
                rom_support="Synkaeon / Evolution X (6.6) and compatible custom ROMs only",
                package_family="LOS",
                source_repo="Synkaeon-Devices/kernel_xiaomi_sm8450",
                source_ref="cnb-6.6",
                source_commit="964348b15c07c1619c63179d498f146d6d443429",
                toolchain="llvm-22.1.8",
                compiler_version="LLVM 22.1.8",
                compiler_commit="",
                defconfig_mode="gki_fragments",
                defconfig="marble_defconfig",
                base_defconfig="gki_defconfig",
                manager="none",
                manager_repo="",
                manager_ref="",
                manager_commit="",
                build_code="",
                build_name="",
                zip_name="AK3_marble_LOS_synkaeon-6.6_android15-6.6-166_noroot_r11.zip",
                enable_susfs="false",
                susfs_commit="",
            )
            summary_path = Path(tmp) / "matrix-synk.md"
            proc_ms = _run_marble(
                "matrix-summary",
                env=_clean_env(
                    MATRIX_ARTIFACTS_DIR=str(artifacts_dir),
                    MATRIX_SUMMARY=str(summary_path),
                    BUILD_SCOPE="image-only",
                    GITHUB_RUN_NUMBER="11",
                ),
            )
            self.assertEqual(proc_ms.returncode, 0, msg=proc_ms.stderr + proc_ms.stdout)
            self.assertIn("`android15-6.6`", summary_path.read_text(encoding="utf-8"))

    def test_is_valid_git_ref(self) -> None:
        sys.path.insert(0, str(REPO_ROOT / "scripts"))
        from marble_lib.common import is_valid_git_ref

        for good in ("main", "lineage-23.2", "v1.2.3", "feat/x_y-1", "a" * 40):
            with self.subTest(good=good):
                self.assertTrue(is_valid_git_ref(good))
        for bad in ("", "-bad", "--opt", "a..b", "a//b", "a@{b}", "/lead", "trail/", "foo.lock", "bad ref", "a\nb"):
            with self.subTest(bad=bad):
                self.assertFalse(is_valid_git_ref(bad))

    def test_read_artifact_info_round_trip(self) -> None:
        sys.path.insert(0, str(REPO_ROOT / "scripts"))
        from marble_lib.common import read_artifact_info

        with tempfile.TemporaryDirectory() as tmp:
            case_dir = Path(tmp) / "kernel"
            release_dir = case_dir / "release"
            release_dir.mkdir(parents=True)
            (release_dir / "build-info.txt").write_text(
                "\n".join([
                    "source_repo=mohdakil2426/android_kernel_xiaomi_marble",
                    "source_commit=3673961d444b5e2b879be97a161241243d543bd2",
                    "cache_backend=gha",
                    "cache_restore_tier=miss",
                    "zip_size_bytes=123",
                ]) + "\n",
                encoding="utf-8",
            )
            (release_dir / "zip-name.env").write_text(
                "zip_name=test.zip\nzip_sha256=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855\nzip_size_bytes=18432000\n",
                encoding="utf-8",
            )
            proc = _run_marble("write-build-info", env=_clean_env(KERNEL_DIR=str(case_dir), RELEASE_DIR="release"))
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)

            # Mutate build-info.json to prove JSON overlays txt.
            json_path = release_dir / "build-info.json"
            payload = json.loads(json_path.read_text(encoding="utf-8"))
            payload["cache"]["backend"] = "ghcr-oras"
            payload["cache"]["restore_tier"] = "exact"
            json_path.write_text(json.dumps(payload), encoding="utf-8")

            info = read_artifact_info(release_dir)
            self.assertEqual(info["cache_backend"], "ghcr-oras")
            self.assertEqual(info["cache_restore_tier"], "exact")
            self.assertEqual(info["zip_size_bytes"], "18432000")


class TestExtraGuardsAndSummaries(unittest.TestCase):
    def test_resolve_source_invalid_ref_does_not_write_github_output(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            gh_env = Path(tmp) / "gh_env"
            gh_out = Path(tmp) / "gh_out"
            env_file = Path(tmp) / "kernel-source.env"
            gh_env.write_text("", encoding="utf-8")
            gh_out.write_text("", encoding="utf-8")
            for bad_ref in ("-bad", "a..b", "bad ref"):
                with self.subTest(bad_ref=bad_ref):
                    proc = _run_marble(
                        "resolve-source",
                        env=_clean_env(
                            KERNEL_SOURCE="melt",
                            SOURCE_REF=bad_ref,
                            KERNEL_SOURCE_ENV_FILE=str(env_file),
                            GITHUB_ENV=str(gh_env),
                            GITHUB_OUTPUT=str(gh_out),
                        ),
                    )
                    self.assertNotEqual(proc.returncode, 0)
                    self.assertEqual(gh_env.read_text(encoding="utf-8"), "")
                    self.assertEqual(gh_out.read_text(encoding="utf-8"), "")

    def test_resolve_toolchain_reuses_matching_env_without_duplicate_github_output(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            env_file = Path(tmp) / "kernel-source.env"
            gh_out = Path(tmp) / "gh_out"
            gh_out.write_text("", encoding="utf-8")
            env_file.write_text(
                "KERNEL_SOURCE=lineageos-23.2\n"
                "SOURCE_REF=lineage-23.2\n"
                "RECOMMENDED_TOOLCHAIN=llvm-22.1.8\n",
                encoding="utf-8",
            )
            proc = _run_marble(
                "resolve-toolchain",
                env=_clean_env(
                    KERNEL_SOURCE="lineageos-23.2",
                    SOURCE_REF="lineage-23.2",
                    TOOLCHAIN="auto",
                    KERNEL_SOURCE_ENV_FILE=str(env_file),
                    GITHUB_OUTPUT=str(gh_out),
                ),
            )
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            self.assertIn("TOOLCHAIN=llvm-22.1.8", proc.stdout.splitlines())
            self.assertEqual(gh_out.read_text(encoding="utf-8"), "")

    def test_validate_inputs_in_tree_ksu_guard_and_override(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_root = Path(tmp) / "repo"
            (tmp_root / "config").mkdir(parents=True)
            (tmp_root / "config" / "managers.json").write_text(
                (REPO_ROOT / "config" / "managers.json").read_text(encoding="utf-8"),
                encoding="utf-8",
            )
            sources = json.loads((REPO_ROOT / "config" / "kernel-sources.json").read_text(encoding="utf-8"))
            sources["synth-ksu"] = {
                **sources["lineageos-23.2"],
                "display": "Synthetic KSU",
                "in_tree_ksu": True,
            }
            (tmp_root / "config" / "kernel-sources.json").write_text(json.dumps(sources), encoding="utf-8")

            base = {
                "KERNEL_SOURCE": "synth-ksu",
                "SOURCE_REPO": "LineageOS/android_kernel_xiaomi_sm8450",
                "SOURCE_REF": "lineage-23.2",
                "ENABLE_SUSFS": "false",
                "BUILD_SCOPE": "image-only",
                "LTO": "thin",
            }
            proc_fail = _run_marble(
                "validate-inputs",
                cwd=tmp_root,
                env=_clean_env(**base, MANAGER="kernelsu-next"),
            )
            self.assertNotEqual(proc_fail.returncode, 0)
            self.assertIn("in-tree KernelSU", proc_fail.stderr)

            proc_override = _run_marble(
                "validate-inputs",
                cwd=tmp_root,
                env=_clean_env(**base, MANAGER="kernelsu-next", ALLOW_IN_TREE_KSU_CONFLICTS="true"),
            )
            self.assertEqual(proc_override.returncode, 0, msg=proc_override.stderr + proc_override.stdout)
            self.assertIn("::warning::", proc_override.stderr)

            proc_none = _run_marble(
                "validate-inputs",
                cwd=tmp_root,
                env=_clean_env(**base, MANAGER="none"),
            )
            self.assertEqual(proc_none.returncode, 0, msg=proc_none.stderr + proc_none.stdout)

    def test_matrix_total_jobs_and_unknown_rom_family(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            gh_out = Path(tmp) / "gh_out"
            proc = _run_marble(
                "matrix",
                env=_clean_env(
                    BUILD_SOURCE_MELT="true",
                    BUILD_NONE="true",
                    BUILD_KERNELSU_NEXT="true",
                    GITHUB_OUTPUT=str(gh_out),
                ),
            )
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            self.assertEqual(_parse_plain_kv(gh_out)["total_jobs"], "2")

            # Temp workspace with unknown rom_family must fail cleanly.
            tmp_root = Path(tmp) / "repo"
            (tmp_root / "config").mkdir(parents=True)
            (tmp_root / "config" / "managers.json").write_text(
                (REPO_ROOT / "config" / "managers.json").read_text(encoding="utf-8"),
                encoding="utf-8",
            )
            sources = json.loads((REPO_ROOT / "config" / "kernel-sources.json").read_text(encoding="utf-8"))
            sources["melt"]["rom_family"] = "unknown-family"
            (tmp_root / "config" / "kernel-sources.json").write_text(json.dumps(sources), encoding="utf-8")
            proc_bad = _run_marble(
                "matrix",
                cwd=tmp_root,
                env=_clean_env(BUILD_SOURCE_MELT="true", BUILD_NONE="true", GITHUB_OUTPUT="/dev/null"),
            )
            self.assertNotEqual(proc_bad.returncode, 0)
            self.assertIn("Unknown rom_family", proc_bad.stderr)

    def test_packaging_empty_caller_fallback_and_marble_env_setdefault(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            env = _clean_env(
                _caller_source="",
                _caller_rom="",
                _caller_pkg="",
                _caller_kver="",
                KERNEL_SOURCE="lineageos-23.2",
                ROM_FAMILY="los",
                PACKAGE_FAMILY="LOS",
                KERNEL_VERSION="5.10.269",
                KERNEL_SOURCE_ENV_FILE=str(tmp_path / "missing-ks.env"),
                RESOLVED_REFS_FILE=str(tmp_path / "missing-refs.env"),
                MANAGER="none",
                ENABLE_SUSFS="false",
                GITHUB_RUN_NUMBER="15",
            )
            proc = _run_marble("package-name", env=env)
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            self.assertEqual(
                proc.stdout.strip(),
                "AK3_marble_LOS_lineageos-23.2_android12-5.10-269_noroot_r15.zip",
            )

            # Verify RELEASE_DIR env overrides config/marble.env default via setdefault in packaging.py.
            case_dir = tmp_path / "audit-abs"
            rel_dir = _build_zip_fixture(case_dir)
            abs_rel = tmp_path / "moved-release"
            rel_dir.rename(abs_rel)
            proc_audit = _run_marble(
                "audit-zip",
                env=_clean_env(KERNEL_DIR=str(case_dir), RELEASE_DIR=str(abs_rel)),
            )
            self.assertEqual(proc_audit.returncode, 0, msg=proc_audit.stderr + proc_audit.stdout)
            self.assertTrue((abs_rel / "zip-audit.txt").is_file())

    def test_matrix_summary_partial_empty_columns_and_zip_size_fallback(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            artifacts_dir = Path(tmp) / "artifacts"
            adir = artifacts_dir / "marble-flash-melt-kernelsu-next-susfs-image-only-r9"
            _make_summary_artifact(
                adir,
                kernel_source="melt",
                kernel_source_display="Melt",
                kernel_source_author="Melt",
                rom_support="Official Xiaomi stock HyperOS only",
                package_family="MELT",
                source_repo="mohdakil2426/android_kernel_xiaomi_marble",
                source_ref="melt-rebase",
                source_commit="fb35f6d7056c12ea62094aee45ea10bf903dec37",
                toolchain="android-r416183b",
                compiler_version="clang-r416183b",
                compiler_commit="6e3223f76384455acde43affde3df0ea9df66c0d",
                defconfig_mode="single",
                defconfig="marble_defconfig",
                base_defconfig="",
                manager="kernelsu-next",
                manager_repo="pershoot/KernelSU-Next",
                manager_ref="dev-susfs",
                manager_commit="5a8a604a9078c2fbfb50e2b0cba87b3a6f4da1c2",
                build_code="33201",
                build_name="v3.2.0",
                zip_name="AK3_marble_MELT_melt_ksunext-v3.2.0-code33201_susfs-v2.2.0_r9.zip",
            )
            # Add backend/tier + zip_size_bytes, then delete the zip to verify fallback size formatting.
            info_txt = adir / "build-info.txt"
            info_txt.write_text(
                info_txt.read_text(encoding="utf-8")
                + "cache_backend=ghcr-oras\ncache_restore_tier=exact\nzip_size_bytes=18432000\n",
                encoding="utf-8",
            )
            (adir / "AK3_marble_MELT_melt_ksunext-v3.2.0-code33201_susfs-v2.2.0_r9.zip").unlink()

            summary_path = Path(tmp) / "partial.md"
            proc = _run_marble(
                "matrix-summary",
                env=_clean_env(
                    MATRIX_ARTIFACTS_DIR=str(artifacts_dir),
                    MATRIX_SUMMARY=str(summary_path),
                    EXPECTED_JOBS="3",
                    BUILD_SCOPE="image-only",
                    GITHUB_RUN_NUMBER="9",
                ),
            )
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            text = summary_path.read_text(encoding="utf-8")
            for expected in (
                "Partial summary",
                "1 of 3 manager builds passed (2 failed/missing)",
                "| Manager | Backend | Restore tier | ccache | ThinLTO | Hit rate | Jobs | Peak RSS | ThinLTO size |",
                "`ghcr-oras`",
                "`exact`",
                "| — | — | — |",
                "<details>\n<summary><b>ccache -s details (1 build)</b></summary>",
                "18M",
            ):
                self.assertIn(expected, text)

            # Empty directory with ALLOW_EMPTY=true succeeds with diagnostic caution summary.
            empty_dir = Path(tmp) / "empty-artifacts"
            empty_summary = Path(tmp) / "empty.md"
            proc_empty = _run_marble(
                "matrix-summary",
                env=_clean_env(
                    MATRIX_ARTIFACTS_DIR=str(empty_dir),
                    MATRIX_SUMMARY=str(empty_summary),
                    EXPECTED_JOBS="2",
                    ALLOW_EMPTY="true",
                    BUILD_SCOPE="image-only",
                    GITHUB_RUN_NUMBER="9",
                ),
            )
            self.assertEqual(proc_empty.returncode, 0, msg=proc_empty.stderr + proc_empty.stdout)
            empty_text = empty_summary.read_text(encoding="utf-8")
            self.assertIn("0 of 2 matrix builds passed (2 failed/missing)", empty_text)
            self.assertIn("[!CAUTION]", empty_text)

    def test_build_summary_renders_cache_backend_and_restore_tier(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            case_dir = Path(tmp) / "kernel"
            release_dir = case_dir / "release"
            release_dir.mkdir(parents=True)
            (release_dir / "zip-name.env").write_text("zip_name=test.zip\nzip_sha256=deadbeef\n", encoding="utf-8")
            (release_dir / "build-info.txt").write_text(
                "\n".join([
                    "source_repo=mohdakil2426/android_kernel_xiaomi_marble",
                    "source_ref=melt-rebase",
                    "source_commit=fb35f6d7056c12ea62094aee45ea10bf903dec37",
                    "manager=none",
                    "enable_susfs=false",
                    "cache_backend=ghcr-oras",
                    "cache_restore_tier=fallback",
                    "ccache_hit=false",
                    "thinlto_cache_hit=false",
                ]) + "\n",
                encoding="utf-8",
            )
            proc = _run_marble(
                "build-summary",
                env=_clean_env(KERNEL_DIR=str(case_dir), RELEASE_DIR="release", GITHUB_RUN_NUMBER="7"),
            )
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            summary_text = (release_dir / "summary.md").read_text(encoding="utf-8")
            for expected in ("Cache backend", "`ghcr-oras`", "Restore tier", "`fallback`", "ccache hit", "ThinLTO hit"):
                self.assertIn(expected, summary_text)

    def test_matrix_env_container_image_resolution(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            gh_out = Path(tmp) / "gh_out"
            # Disabled by default -> empty env_container_image
            gh_out.write_text("", encoding="utf-8")
            proc_off = _run_marble(
                "matrix",
                env=_clean_env(
                    BUILD_SOURCE_MELT="true",
                    BUILD_NONE="true",
                    USE_ENV_CONTAINER="false",
                    TOOLCHAIN="auto",
                    GITHUB_REPOSITORY="MohdAkil2426/marble-kernel-builder",
                    GITHUB_OUTPUT=str(gh_out),
                ),
            )
            self.assertEqual(proc_off.returncode, 0, msg=proc_off.stderr + proc_off.stdout)
            entries_off = json.loads(proc_off.stdout.strip())["include"]
            self.assertEqual(entries_off[0]["env_container_image"], "")

            # Enabled -> lowercased owner + per-source recommended toolchain
            gh_out.write_text("", encoding="utf-8")
            proc_on = _run_marble(
                "matrix",
                env=_clean_env(
                    BUILD_SOURCE_MELT="true",
                    BUILD_SOURCE_LINEAGEOS_BRANCH="lineage-23.2",
                    BUILD_NONE="true",
                    USE_ENV_CONTAINER="true",
                    TOOLCHAIN="auto",
                    GITHUB_REPOSITORY="MohdAkil2426/marble-kernel-builder",
                    GITHUB_OUTPUT=str(gh_out),
                ),
            )
            self.assertEqual(proc_on.returncode, 0, msg=proc_on.stderr + proc_on.stdout)
            by_src = {e["kernel_source"]: e["env_container_image"] for e in json.loads(proc_on.stdout.strip())["include"]}
            self.assertEqual(by_src["melt"], "ghcr.io/mohdakil2426/marble-kernel-builder/marble-env-android-r416183b:latest")
            self.assertEqual(by_src["lineageos-23.2"], "ghcr.io/mohdakil2426/marble-kernel-builder/marble-env-llvm-22.1.8:latest")

            # Missing GITHUB_REPOSITORY fails fast
            proc_bad = _run_marble(
                "matrix",
                env=_clean_env(
                    BUILD_SOURCE_MELT="true",
                    BUILD_NONE="true",
                    USE_ENV_CONTAINER="true",
                    TOOLCHAIN="auto",
                    GITHUB_OUTPUT=str(gh_out),
                ),
            )
            self.assertNotEqual(proc_bad.returncode, 0)


class TestCheckDocs(unittest.TestCase):
    def test_check_docs_passes(self) -> None:
        proc = _run_marble("check-docs")
        self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)


class TestCompanionsAndSusfsCompat(unittest.TestCase):
    def test_format_zip_kernel_segment_and_finasu_regexes(self) -> None:
        if str(REPO_ROOT / "scripts") not in sys.path:
            sys.path.insert(0, str(REPO_ROOT / "scripts"))
        from marble_lib.common import (
            RE_MGR_SIG_HASH,
            RE_MGR_SIG_SIZE,
            RE_MGR_TAG,
            RE_MGR_VERSION,
            format_zip_kernel_segment,
        )

        self.assertEqual(format_zip_kernel_segment("android12-5.10", "5.10.269"), "android12-5.10-269")
        self.assertEqual(format_zip_kernel_segment("android15-6.6", "6.6.166"), "android15-6.6-166")
        self.assertEqual(format_zip_kernel_segment("", "5.10.276"), "android12-5.10-276")
        self.assertEqual(format_zip_kernel_segment("", "6.6.166"), "android15-6.6-166")
        self.assertEqual(format_zip_kernel_segment("android13-5.10", "5.10.276"), "android13-5.10-276")
        self.assertEqual(format_zip_kernel_segment("android12-5.10", ""), "")

        self.assertIsNotNone(RE_MGR_VERSION.search("-- FinaSU version: 33467 [v2.2.2]"))
        self.assertIsNotNone(RE_MGR_TAG.search("-- FinaSU tag: v2.2.2"))
        self.assertIsNotNone(RE_MGR_SIG_SIZE.search("-- FinaSU Manager signature size: 0x039a"))
        self.assertIsNotNone(RE_MGR_SIG_HASH.search(f"-- FinaSU Manager signature hash: {'a' * 64}"))

    def test_pin_finasu_cert_idempotent_and_rejects_drift(self) -> None:
        if str(REPO_ROOT / "scripts") not in sys.path:
            sys.path.insert(0, str(REPO_ROOT / "scripts"))
        from marble_lib.companions import pin_finasu_cert

        digest = "b" * 64
        with tempfile.TemporaryDirectory() as tmp:
            kbuild = Path(tmp) / "Kbuild"
            kbuild.write_text(
                "ifndef KSU_EXPECTED_SIZE\n"
                "KSU_EXPECTED_SIZE := 0x033b\n"
                "endif\n"
                "ifndef KSU_EXPECTED_HASH\n"
                "KSU_EXPECTED_HASH := c371061b19d8c7d7d6133c6a9bafe198fa944e50c1b31c9d8daa8d7f1fc2d2d6\n"
                "endif\n"
                "ifndef KSU_PRESET_MANAGER_MASK\n"
                "KSU_PRESET_MANAGER_MASK := 0xff\n"
                "endif\n",
                encoding="utf-8",
            )
            pin_finasu_cert(kbuild, "0x03aa", digest)
            text = kbuild.read_text(encoding="utf-8")
            self.assertIn("KSU_EXPECTED_SIZE := 0x03aa", text)
            self.assertIn(f"KSU_EXPECTED_HASH := {digest}", text)
            self.assertIn("KSU_PRESET_MANAGER_MASK := 0x00", text)
            self.assertNotIn("0x033b", text)
            # Idempotent re-run with identical values succeeds
            pin_finasu_cert(kbuild, "0x03aa", digest)
            # Mismatched re-run fails loudly
            with self.assertRaises(ValueError):
                pin_finasu_cert(kbuild, "0x03bb", digest)

    def test_adapt_stat_vfs_statx_arbitrary_label(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            stat_c = tmp_path / "stat.c"
            patch_in = tmp_path / "in.patch"
            patch_out = tmp_path / "out.patch"
            stat_c.write_text(
                "\terror = vfs_getattr(&path, stat, request_mask, flags);\n"
                "\tif (error)\n"
                "\t\tgoto out_follow;\n"
                "\n"
                "\tstat->mnt_id = real_mount(path.mnt)->mnt_id;\n",
                encoding="utf-8",
            )
            patch_in.write_text(
                "diff --git a/fs/stat.c b/fs/stat.c\n"
                "--- a/fs/stat.c\n"
                "+++ b/fs/stat.c\n"
                "@@ -200,4 +200,6 @@\n"
                " \terror = vfs_getattr(&path, stat, request_mask, flags);\n"
                "+#ifdef CONFIG_KSU_SUSFS_SUS_KSTAT\n"
                "+/* hook */\n"
                " \tstat->mnt_id = real_mount(path.mnt)->mnt_id;\n",
                encoding="utf-8",
            )
            proc = _run_marble("adapt-stat-vfs-statx", str(stat_c), str(patch_in), str(patch_out))
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            self.assertEqual(proc.stdout.strip(), "adapted")
            out_text = patch_out.read_text(encoding="utf-8")
            self.assertIn("@@ -200,7 +200,9 @@", out_text)
            self.assertIn(" \t\tgoto out_follow;\n", out_text)

    def test_probe_image_susfs_and_verify_fragment(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            img_ok = tmp_path / "Image-ok"
            img_ok.write_bytes(b"\x00" * 32 + b"SUSFS_v2.4.0" + b"\x00" * 32)
            proc_ok = _run_marble("probe-image-susfs", str(img_ok))
            self.assertEqual(proc_ok.returncode, 0, msg=proc_ok.stderr + proc_ok.stdout)

            img_bad = tmp_path / "Image-bad"
            img_bad.write_bytes(b"\x00" * 64)
            proc_bad = _run_marble("probe-image-susfs", str(img_bad))
            self.assertNotEqual(proc_bad.returncode, 0)

            kdir = tmp_path / "kernel"
            frag_dir = kdir / "arch" / "arm64" / "configs"
            frag_dir.mkdir(parents=True)
            (frag_dir / "test.config").write_text(
                "CONFIG_FOO=y\n"
                "CONFIG_BAR=y # nocheck\n"
                "# CONFIG_BAZ is not set\n",
                encoding="utf-8",
            )
            cfg = tmp_path / ".config"
            cfg.write_text("CONFIG_FOO=y\nCONFIG_BAR=n\n", encoding="utf-8")
            report = tmp_path / "fragment-check.txt"
            proc_vf = _run_marble(
                "verify-fragment",
                "--config", str(cfg),
                "--fragments", "test.config",
                "--kernel-dir", str(kdir),
                "--out", str(report),
            )
            self.assertEqual(proc_vf.returncode, 0, msg=proc_vf.stderr + proc_vf.stdout)
            self.assertTrue(report.is_file())

    def test_prepare_release_skips_non_flash_and_collects_companions(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            matrix_dir = tmp_path / "matrix"
            case_dir = tmp_path / "kernel"
            rel_src = _build_zip_fixture(case_dir)
            flash_dir = matrix_dir / "marble-flash-melt-none-image-only-r7"
            flash_dir.mkdir(parents=True)
            (flash_dir / "zip-name.env").write_bytes((rel_src / "zip-name.env").read_bytes())
            for zp in rel_src.glob("*.zip*"):
                (flash_dir / zp.name).write_bytes(zp.read_bytes())
            zip_env = dict(
                line.split("=", 1)
                for line in (flash_dir / "zip-name.env").read_text(encoding="utf-8").splitlines()
                if "=" in line
            )
            (flash_dir / f"{zip_env['zip_name']}.sha256").write_text(
                f"{zip_env['zip_sha256']}  {zip_env['zip_name']}\n",
                encoding="utf-8",
            )
            (flash_dir / "build-info.txt").write_text(
                "source_repo=mohdakil2426/android_kernel_xiaomi_marble\n"
                "source_commit=3673961d444b5e2b879be97a161241243d543bd2\n"
                "kernel_source=melt\n"
                "manager=none\n"
                "enable_susfs=false\n"
                "build_scope=image-only\n",
                encoding="utf-8",
            )
            (flash_dir / "build-info.json").write_text(
                json.dumps(
                    {
                        "source": {
                            "repo": "mohdakil2426/android_kernel_xiaomi_marble",
                            "commit": "3673961d444b5e2b879be97a161241243d543bd2",
                            "config_fragments": [],
                        },
                        "workflow": {},
                        "compiler": {},
                        "runner": {},
                        "cache": {},
                        "build": {"scope": "image-only"},
                        "manager": {"name": "none", "build": {"supported": []}},
                        "susfs": {"enabled": False},
                        "artifact": {
                            "zip_name": zip_env["zip_name"],
                            "zip_sha256": zip_env["zip_sha256"],
                        },
                    }
                ),
                encoding="utf-8",
            )
            # Companion folder inside matrix dir must be ignored cleanly
            (matrix_dir / "marble-companion-apks-r7").mkdir()

            comp_dir = tmp_path / "companions"
            apk_dir = comp_dir / "marble-companion-apks-r7"
            susfs_dir = comp_dir / "marble-companion-susfs-r7"
            apk_dir.mkdir(parents=True)
            susfs_dir.mkdir(parents=True)
            apk_path = apk_dir / "KernelSU_Next_v3.2.0.apk"
            with zipfile.ZipFile(apk_path, "w") as zf:
                zf.writestr("AndroidManifest.xml", "<manifest/>")
            mod_path = susfs_dir / "susfs-module-v1.5.2.zip"
            with zipfile.ZipFile(mod_path, "w") as zf:
                zf.writestr("module.prop", "id=susfs4ksu\nversion=v1.5.2\n")
            (apk_dir / "manifest.json").write_text(
                json.dumps(
                    {
                        "apks": [
                            {
                                "manager": "kernelsu-next",
                                "display": "KernelSU-Next",
                                "tag": "v3.2.0",
                                "filename": apk_path.name,
                                "size_bytes": apk_path.stat().st_size,
                                "sha256": hashlib.sha256(apk_path.read_bytes()).hexdigest(),
                                "url": "https://example.invalid/ksun.apk",
                            }
                        ],
                        "susfs_module": {
                            "tag": "v1.5.2",
                            "filename": mod_path.name,
                            "size_bytes": mod_path.stat().st_size,
                            "sha256": hashlib.sha256(mod_path.read_bytes()).hexdigest(),
                            "url": "https://example.invalid/susfs.zip",
                        },
                    }
                ),
                encoding="utf-8",
            )
            summary_path = tmp_path / "matrix-summary.md"
            summary_path.write_text("# Summary\n", encoding="utf-8")
            release_assets = tmp_path / "release-assets.txt"
            companion_assets = tmp_path / "companion-assets.txt"
            proc = _run_marble(
                "prepare-release",
                env=_clean_env(
                    MATRIX_ARTIFACTS_DIR=str(matrix_dir),
                    MATRIX_SUMMARY=str(summary_path),
                    RELEASE_ASSETS_FILE=str(release_assets),
                    COMPANION_ARTIFACTS_DIR=str(comp_dir),
                    COMPANION_ASSETS_FILE=str(companion_assets),
                    BUILD_SCOPE="image-only",
                    SOURCE_RUN_NUMBER="7",
                ),
            )
            self.assertEqual(proc.returncode, 0, msg=proc.stderr + proc.stdout)
            comp_lines = [ln.strip() for ln in companion_assets.read_text(encoding="utf-8").splitlines() if ln.strip()]
            self.assertEqual(len(comp_lines), 2)
            rel_notes = (tmp_path / "matrix-summary-release.md").read_text(encoding="utf-8")
            self.assertIn("Companion Manager APKs & SUSFS Module", rel_notes)
            self.assertIn(apk_path.name, rel_notes)
            self.assertIn(mod_path.name, rel_notes)

    def test_validate_build_info_rejects_bad_sha(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            bad = Path(tmp) / "build-info.json"
            bad.write_text(
                json.dumps(
                    {
                        "source": {"repo": "a/b", "commit": "abc", "config_fragments": []},
                        "workflow": {},
                        "compiler": {},
                        "runner": {},
                        "cache": {},
                        "build": {},
                        "manager": {"build": {"supported": []}},
                        "susfs": {"enabled": False},
                        "artifact": {"zip_name": "test.zip", "zip_sha256": "not-a-sha"},
                    }
                ),
                encoding="utf-8",
            )
            proc = _run_marble("validate-build-info", str(bad))
            self.assertNotEqual(proc.returncode, 0)


if __name__ == "__main__":
    unittest.main()
