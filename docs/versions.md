# Verified Defaults

Last updated: **2026-12-29** (branch `feature/kernel-sources-refresh` — upstream kernel versions re-verified for all 7 active presets, adding `synkaeon-6.6` `android15-6.6`; `SukiSU-Ultra` → `SukiSU-Nova`, `ReSukiSU` → `BakaSU`, SUSFS `v2.4.0`, optimization batch with `ORAS v1.5.0` / `GHCR + ORAS` cache backend, generic `in_tree_ksu` guard, `ccache` `4G`/`6G` + `ccache -c`, ThinLTO cache policy, batched `finalize` attest, `maintenance.yml`, and Run #59 hardening: resilient `timeout 300 git fetch` checkout, `Telemetry:` log line, `BakaSU` trailing `-dirty` strip, deduplicated matrix source cards, folded `ccache -s`, `—` for `none` version, and Cache telemetry columns).

| Component | Repo | Default Ref | Version / Commit |
|---|---|---|---|
| Kernel source (`melt`) | `mohdakil2426/android_kernel_xiaomi_marble` | `melt-rebase` | 5.10.266 @ `fb35f6d7056c12ea62094aee45ea10bf903dec37`; HyperOS / Melt marble source (`marble_defconfig`) |
| Kernel source (`lineageos-23.2`) | `LineageOS/android_kernel_xiaomi_sm8450` | `lineage-23.2` | 5.10.269 @ `490755fcc6ccddb2fe73e66d3d76af0eda226372`; LOS GKI fragments (`gki_defconfig` + marble vendor configs) |
| Kernel source (`lineageos-24.0`) | `LineageOS/android_kernel_xiaomi_sm8450` | `lineage-24.0` | 5.10.276 @ `c8a438af4960ec4e41c6d5f6eb442f5d2d0cd1f0`; LOS GKI fragments (`gki_defconfig` + marble vendor configs); `scripts/apply-susfs.sh` includes a temporary auto-skipping `fs/stat.c` `vfs_statx` adapter for upstream `if (error) goto out_path;` until `susfs4ksu` updates |
| Kernel source (`evolution-x`) | `Evolution-X-Devices/kernel_xiaomi_sm8450` | `cnb` | 5.10.269 @ `658b84f13496fa94659905e5f29b31cfde41d0ce`; LOS-family GKI fragments for Evolution X / custom LOS (still maintained alongside `synkaeon-6.6`) |
| Kernel source (`synkaeon-6.6`) | `Synkaeon-Devices/kernel_xiaomi_sm8450` | `cnb-6.6` | 6.6.166 @ `964348b15c07c1619c63179d498f146d6d443429`; Evolution-X rebrand/fork (shares `cnb-6.6` with `Evolution-X-Devices/kernel_xiaomi_sm8450`); `android15-6.6`, `CLANG_VERSION=r510928`, `recommended_toolchain=llvm-22.1.8`; fragments `vendor/waipio_perf.config`, `vendor/xiaomi_GKI.config`, `vendor/marble_GKI.config`; built-in KernelSU-Next (`KSU_MULTI_MANAGER=y`, no built-in SUSFS), `"in_tree_ksu": true` (external override with `allow_in_tree_ksu_conflicts=true` moves `drivers/kernelsu` aside to `drivers/kernelsu.intree` and asserts a valid symlink; `enable_susfs=true` auto-selects `gki-android15-6.6` `v2.4.0`/`latest`) |
| Kernel source (`aosp-pablo-16`) | `aosp-pablo/android_kernel_xiaomi_sm8450` | `16` | 5.10.260 @ `4e354f24a224a4c272910a7ae62b624eed2cf1d0`; LOS-family GKI fragments (GitHub org aosp-pablo) |
| Kernel source (`aosp-pablo-17`) | `aosp-pablo/android_kernel_xiaomi_sm8450` | `17` | 5.10.269 @ `eff4b40407a1b6f1b1ab84554cbb540bcb495175`; upstream default branch; LOS-family GKI fragments (fingerprint configs moved to `xiaomi_GKI.config`, using `CONFIG_FINGERPRINT_GOODIX_TEE=m`); no in-tree KernelSU |
| Android kernel Clang | `https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86` | `master-kernel-build-2021` | commit `6e3223f76384455acde43affde3df0ea9df66c0d`; sparse path `clang-r416183b`, matching `build.config.common` |
| LLVM experimental | `https://mirrors.edge.kernel.org/pub/tools/llvm/files/llvm-22.1.8-x86_64.tar.xz` | `22.1.8` (slim PGO, `77.5 MiB`) | SHA-256 `8d5d1e52a06e1c10e457fd36489047053ac451ddad9c88017b0d0fc6b8e5d4c0`; `81,241,160` bytes; selectable with `toolchain=llvm-22.1.8` (default for LOS presets via `auto`) |
| AnyKernel3 | `osm0sis/AnyKernel3` | commit `dca9dc370838d919d56c1f59ec78b27a14a72c68` | Immutable packaging template; cached via `actions/cache@v6.1.0` & baked in `docker/Dockerfile.marble-env` (`ANYKERNEL3_REF`, `safe.directory /opt/marble-anykernel3`) |
| ORAS | `oras-project/oras` | `v1.5.0` | SHA-256 `a3f9600ede822fa0eacc1160cb27243c1253f62cf2ddada7bebe203c551e6bb6`; default `ghcr-oras` cache backend (`marble-cache`), installed via `scripts/install-oras.sh` & baked in `docker/Dockerfile.marble-env` (`ORAS_VERSION`, `ORAS_URL`, `ORAS_SHA256`) |
| SUSFS (`v2.4.0`, 5.10 recommended) | `https://gitlab.com/simonpunk/susfs4ksu.git` | commit `6f9968f20f0afa11a21f40ed159262c3b3881c73` | `SUSFS_VERSION v2.4.0`; `gki-android12-5.10`, verified from `Baka-SU/BakaSU` `v1.0.0` release notes & `susfs.h` (`latest` = `22cb310d506c77c81df6901724abf9fb28302690`, also `v2.4.0`, adds `READ_ONCE`/`WRITE_ONCE` `fake_status` hardening in `selinuxfs.c`) |
| SUSFS (`v2.4.0`, 6.6 `synkaeon-6.6`) | `https://gitlab.com/simonpunk/susfs4ksu.git` | commit `94986ea8c162e4ca55ca4be5f4853446cf66e257` | `SUSFS_VERSION v2.4.0`; `gki-android15-6.6` (2026-12-29), dry-run verified clean (28/28 files) on `Synkaeon-Devices/kernel_xiaomi_sm8450@cnb-6.6` |
| SUSFS legacy preset (`v2.2.0`) | `https://gitlab.com/simonpunk/susfs4ksu.git` | commit `4003ecf2d01c6d13fa8edf6c4f2607365738dc3d` | `SUSFS_VERSION v2.2.0`; legacy pin (CI-proven 2026-06-22; incompatible with latest upstream refs enabling `KSU_SUSFS_PRIORITY_UID_FILTER`) |
| SUSFS legacy preset (`v2.1.0`) | `https://gitlab.com/simonpunk/susfs4ksu.git` | commit `86114db0c49f20fa7857b8b559f3ab87cbc2d00d` | `SUSFS_VERSION v2.1.0`; WildKernels GKI r4 `gki-android12-5.10` pin (legacy; incompatible with latest upstream refs) |
| KernelSU (`kernelsu`) | `tiann/KernelSU` | `main` | `a3958a6a5f0349feda5ee86e65cc95ad62e55f20` (tag `v3.3.2` @ `fdd2012b...`, 2026-12-29); official source, non-SUSFS builds only (zero SUSFS hits upstream; `v3.0+` officially LKM-only, though in-tree `CONFIG_KSU=y` still builds on arm64 5.10 with `KPROBES && EXT4_FS`) |
| KernelSU-Next (`kernelsu-next`) | `KernelSU-Next/KernelSU-Next` | `dev` | `5f62366c8d74fafea80c6911068fdc37b1cc7312` (tag `v3.4.2`, 2026-12-29); official non-SUSFS ref (ships standalone `susfs_guard_lkm.ko`, no built-in `CONFIG_KSU_SUSFS`) |
| KernelSU-Next + SUSFS (`kernelsu-next`) | `pershoot/KernelSU-Next` | `dev-susfs` | `63da0cb80ed5da28cdaa6c6c13dd0f79c832c2a3` (2026-12-29); fork branch rebased on official `dev` with SUSFS integration (`KSU_SUSFS_PRIORITY_UID_FILTER` `default y`); blacklists `susfs_guard_lkm`; logs plural `-- KernelSU-Next Manager signatures: 0x3e6:...,0x338:...` (parsed by `marble.py`) |
| Manager version code | (computed in `read-manager-version.sh`) | Wild-style | `git rev-list --count HEAD + BASE` (KSUN/SukiSU-Nova: BASE 10200 if commits&lt;2684 else 30000; KernelSU BASE 30000; `BakaSU` formula moved to `kernel/Kbuild`: `30000 + commits + 700`), inject `DKSU_VERSION`/`KSU_VERSION`; fallback to Makefile literal |
| SukiSU-Nova (`sukisu-nova`) | `SukiSU-Nova/SukiSU-Nova` | `main` | `4d2be92086794b33afad813e7e032dab99a97623` (tag `v3.0.0`, 2026-12-29); non-SUSFS ref; formerly `SukiSU-Ultra/SukiSU-Ultra` (301 redirect); APK `com.sukisu.nova`; `patch-manager.sh` bypasses diverged Forgejo `setup.sh` (`git.nya.shirkneko.top:20003/shirkneko/SukiSU`) |
| SukiSU-Nova + SUSFS (`sukisu-nova`) | `SukiSU-Nova/SukiSU-Nova` | `builtin` | `4bec532dd447e2852aa8932afa768255350c103a` (tag `v3.0.0`, 2026-12-29); SUSFS branch (`KSU_SUSFS_PRIORITY_UID_FILTER` `default y`); logs `-- SukiSU-Nova version: <num> [v<tag>-<sha8>@<branch>]`; do **not** use `builtin-new` |
| BakaSU (`bakasu`) | `Baka-SU/BakaSU` | `main` | `177b01445693d697d8d0bfb03b9a07debbdd9053` (tag `v1.0.0` @ `5a0e8dd6cbfe62690d8060a3c3e98d35fe686eac`, 2026-12-29); formerly `ReSukiSU/ReSukiSU` (301 redirect); both non-SUSFS & SUSFS (`KSU_SUSFS` in mutually exclusive `choice` block, `KSU_SUSFS_PRIORITY_UID_FILTER` `default y`); built-in SUSFS UI + `ksud`; APK stays `com.resukisu.resukisu`; logs `-- BakaSU version code/name`, `-- Supported Managers: KernelSU Official, KOWSU, BakaSU `, `-- Custom KernelSU Manager signature size/hash:` (no `-- BakaSU tag:`) |
| FinaSU (`finasu`) | `LyraVoid/FinaSU` | `master` | `28f435b1557d367438de92de08548660332f9ad0` (tag `v2.2.2`, 2026-12-28; `dev` HEAD `d844aed8ad74a76ea17bcbb9cf06e13dde54f063`); built-in FolkZygisk, Sui, and SUSFS (`KSU_SUSFS` + `KSU_SUSFS_PRIORITY_UID_FILTER` `default y`, `KSU_HOOK_TRACEPOINT` / `KSU_HOOK_SUSFS_INLINE` `choice` block, requires `CONFIG_KALLSYMS_ALL=y`); `KSU_VERSION = 30000 + commits` (`33467` at `v2.2.2`); APK `me.yuki.fina` (`Kbuild` defaults `KSU_EXPECTED_SIZE/HASH` to KernelSU's placeholder — override or opt in via `KSU_DYNAMIC_MANAGER=y`); logs `-- KernelSU version:`, `-- KernelSU version full: v<tag>-<sha8>@<branch>`, `-- KernelSU Manager signature size/hash:` |

Kernel-source versions above were read from each branch HEAD's top-level `Makefile` (`VERSION.PATCHLEVEL.SUBLEVEL`; `EXTRAVERSION` is empty) and verified against upstream on **2026-12-29**. Branch tips are mutable and may advance; the workflow resolves branch, tag, and commit inputs to exact commits at run time and records them in `release/build-info.txt`. For SUSFS, the user chooses `susfs_version=latest` (default, tracks upstream branch HEAD — `22cb310d506c77c81df6901724abf9fb28302690` / `v2.4.0` as of 2026-12-29), `susfs_version=v2.4.0` (recommended pinned stable), `susfs_version=v2.2.0` / `susfs_version=v2.1.0` (legacy pins; emit warnings and are incompatible with latest upstream manager refs because all three SUSFS managers enable `KSU_SUSFS_PRIORITY_UID_FILTER`), or `susfs_version=custom`. Custom mode uses `susfs_ref` and verifies `susfs_expected_version` when provided.

Device targets remain Poco F5 (`marblein`) and Redmi Note 12 Turbo (`marble`). ROM support depends on the selected kernel preset: `melt` is stock HyperOS; `lineageos-23.2`, `lineageos-24.0`, `evolution-x`, `aosp-pablo-16`, and `aosp-pablo-17` are for LOS-based custom ROMs only; `synkaeon-6.6` is for Synkaeon / Evolution X (6.6) and compatible custom ROMs only (`android15-6.6`, `"in_tree_ksu": true`). In `build-matrix.yml`, users can select any combination of kernel source presets (LineageOS and aosp-pablo via their branch dropdowns) or `build_source_all` and root managers to build a full multi-source multi-manager matrix in a single workflow run.

**ZIP naming (2026-12-29+ `<androidBase>-<sublevel>` format):**

```text
AK3_marble_<FAMILY>_<source>[_<androidBase>-<sublevel>]_<manager>[-version][-codeN][_susfs-vX.Y.Z]_rN.zip
```

`FAMILY` is `MELT` or `LOS`. `<androidBase>-<sublevel>` is derived dynamically from `kernel_base` + `${KERNEL_DIR}/Makefile` (e.g. `android12-5.10-269`, `android15-6.6-166`; omitted when unavailable). Manager version/code stay in the name when available; SUSFS off omits the segment; LTO is not in the filename. Enabling `create_draft_release` creates a draft tag `marble-<source(s)>-r<run>` (`marble-all-r<run>` for all 7 presets, `marble-multi-Nsrc-r<run>` for >2 sources) with the verified flashable ZIPs plus fetched companion manager APK(s) and `sidex15/susfs4ksu-module` zip (also recoverable from any past run via `release-from-run.yml`) without rebuilding.

**Toolchain:** workflow default is `auto` (preset `recommended_toolchain`, else `android-r416183b`).

## Static check tools (`preflight.yml`)

| Tool | Pinned Version | SHA-256 |
|---|---|---|
| `shellcheck` | `v0.12.0` | `28827970d4166f58329182a0593f506ea54b40e34f18414ff43392baff9dc754` |
| `actionlint` | `v1.7.12` | `8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8` |

## Pin refresh

Review `config/susfs-refs.json` and manager SUSFS forks **every 2–4 weeks** or after upstream breaks CI.

## JOBS / ThinLTO overrides

Default: `JOBS=$(nproc)` (all **4 vCPUs** on live `ubuntu-24.04` runners), `THINLTO_JOBS=${JOBS}` (passed via make-line `LD=` wrapper so Linux 5.10 does not override it under `LLVM=1`). Optional cap/override:

```bash
JOBS_CAP=2 THINLTO_JOBS=2
```

Manager repositories are allowlisted for normal builds. KernelSU-Next is official `KernelSU-Next/KernelSU-Next@dev` when SUSFS is disabled; when SUSFS is enabled, the workflow intentionally switches only that manager to `pershoot/KernelSU-Next@dev-susfs` because current official KernelSU-Next SUSFS paths are not Marble-compatible. Supported SUSFS paths apply only the kernel-side SUSFS patch/files and verify final Kconfig values. Official KernelSU + SUSFS remains rejected until a compatible integration exists.

The default Android compiler is retrieved with Git partial clone and sparse checkout, not a generated archive. The workflow verifies the remote branch resolves to the pinned commit before checking out `clang-r416183b`. This is intentional because repeated downloads of the official generated Gitiles archive produced different whole-archive SHA-256 values even though the underlying Git commit was unchanged.

LLVM 22.1.8 is **required for LOS-family** kernels (armv9). For **Melt / HyperOS**, keep default `android-r416183b` for release-safe builds; use LLVM on Melt only for experiments.

## Clang LTO and free runners

Workflow input `lto` selects Clang LTO mode for all presets (`none` / `thin` / `full`). Default is **`thin`**.

| Mode | Guidance |
|------|----------|
| `none` | Fastest link; use for debug/smoke builds when LTO is not required |
| `thin` | **Default.** Runner-safe with the build-core 16 GiB `/swapfile`, `JOBS=$(nproc)`, and ThinLTO job limits |
| `full` | Highest optimization; memory-heavy — prefer high-RAM hosts; may OOM on free GitHub-hosted runners (~7 GiB) |

Notes:

- **Melt / HyperOS** keeps LTO enabled (default `thin`) with Android `clang-r416183b`.
- **LOS-family** presets (`lineageos-23.2`, `lineageos-24.0`, `evolution-x`, `synkaeon-6.6`, `aosp-pablo-16`, `aosp-pablo-17`) should use `toolchain=llvm-22.1.8` and `lto=thin` on free runners; the workflow enables swap and caps parallelism to reduce OOM risk. `lto=full` is experimental on free runners (OOM risk).
- Ccache: **4 GiB** (Android clang) / **6 GiB** (LLVM 22) + `ccache -c` cleanup, content-based compiler checks, `ENABLE_CCACHE_COMPRESS="${ENABLE_CCACHE_COMPRESS:-false}"` default (opt-in via `ccache_compress`, `CCACHE_COMPRESS` unset for `ccache >=4`), scoped `v5` keys (`marble-builder-ccache-v5-…`), multi-level restore-keys (manager → source → repo+defconfig → base).
- Cache backend: default **`GHCR + ORAS v1.5.0`** (`marble-cache`; push isolated to `jobs.save-cache` with `packages: write`; one-time GitHub UI step: switch package visibility to **Public** after first push), with **`gha`** fallback option.
- ThinLTO: separate cache (`marble-builder-thinlto-v2-…`) for `~/.cache/thinlto` when `lto=thin`, wired via make-line `LD=` wrapper with `--thinlto-cache-policy=cache_size_bytes=2g:cache_size_files=100000` so Linux 5.10 does not override it under `LLVM=1`.
- LLVM 22.1.8: slim `77.5 MiB` `kernel.org` PGO toolchain fetched directly inside `Prepare build environment` without cold cache save race.
- **Seed-and-fan-out object-cache save:** per-family `seed-melt`/`seed-los` jobs warm ccache / ThinLTO (`fanout-melt`/`fanout-los` run `restore-only`). `setup` resolves shared refs once + uploads `susfs4ksu-bundle.tar.gz`, and one batched `finalize` job runs `actions/attest` on `matrix-artifacts/*/*.zip` (`37→1` VM).
- **Kernel checkout & telemetry (Run #59):** `build-core.yml` checks out kernel sources via `timeout 300 git fetch --no-tags --prune --no-recurse-submodules --depth=1` with `GIT_TERMINAL_PROMPT=0`, `GIT_HTTP_LOW_SPEED_LIMIT=1000`, `GIT_HTTP_LOW_SPEED_TIME=60`, and 3× retry with backoff; packaging emits a live `Telemetry:` line (`jobs`, `peak_rss_mb`, `thinlto_files`, `thinlto_bytes`, `ccache_size`); `metadata.py` strips trailing `-dirty` from `manager_build_version_name`.
- **Maintenance:** `.github/workflows/maintenance.yml` (weekly `0 6 * * 0` cron + `workflow_dispatch` `dry_run`, `prune_stale_tagged: false`, `tagged_retention_days: 90`) verifies OCI index references before pruning untagged GHCR digests and cleans stale `actions/cache` entries (`always() && !cancelled()`, ignoring `404` races).
- **Summary Cache section:** CI/artifact summaries embed Actions hit flags, `Jobs` / `Peak RSS` / `ThinLTO size` telemetry columns, and folded `<details><summary><b>ccache -s details (N builds)</b></summary>` (raw `ccache-stats.txt`). Matrix summaries deduplicate source config cards by `(kernel_source, source_commit, toolchain, lto)` with mixed `SUSFS` counts and show `—` for `none` version. **Stripped** from GitHub Release notes (`matrix-summary-release.md`).
- Disk: hosted SDK cleanup runs only when free space `< 35 GiB` (live `ubuntu-24.04` runners expose ~84–87 GiB free).
