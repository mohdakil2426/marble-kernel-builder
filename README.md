<div align="center">

<img src="docs/assets/marble-banner.svg" alt="Marble Kernel Builder" width="720" />

<h3>CI-driven AnyKernel3 kernel builder for Poco F5 &amp; Redmi Note 12 Turbo</h3>

<p>
  <em>Pick a kernel source. Pick your root manager. Press run.</em><br/>
  <sub>5 upstream trees &middot; 7 source presets &middot; five KernelSU-family managers &middot; optional SUSFS &middot; zero in-tree patches</sub>
</p>

<p>
  <code>marble</code> &nbsp;·&nbsp; <code>marblein</code>
</p>

<p>
  <a href="https://github.com/mohdakil2426/marble-kernel-builder/actions"><img src="https://img.shields.io/badge/GitHub_Actions-CI_builder-2088FF?style=for-the-badge&logo=githubactions&logoColor=white" alt="CI" /></a>
  <a href="https://github.com/mohdakil2426/marble-kernel-builder"><img src="https://img.shields.io/badge/device-Poco_F5_·_RN12_Turbo-EF5350?style=for-the-badge&logo=xiaomi&logoColor=white" alt="Device" /></a>
  <a href="https://gitlab.com/simonpunk/susfs4ksu"><img src="https://img.shields.io/badge/SUSFS-v2.4.0-FF6D00?style=for-the-badge&logo=gitlab&logoColor=white" alt="SUSFS" /></a>
</p>

<p>
  <img src="https://img.shields.io/badge/KernelSU-supported-4CAF50?style=flat-square&logo=android&logoColor=white" alt="KernelSU" />
  <img src="https://img.shields.io/badge/KernelSU--Next-supported-4CAF50?style=flat-square&logo=android&logoColor=white" alt="KernelSU-Next" />
  <img src="https://img.shields.io/badge/SukiSU--Nova-supported-4CAF50?style=flat-square&logo=android&logoColor=white" alt="SukiSU-Nova" />
  <img src="https://img.shields.io/badge/BakaSU-supported-4CAF50?style=flat-square&logo=android&logoColor=white" alt="BakaSU" />
  <img src="https://img.shields.io/badge/FinaSU-supported-4CAF50?style=flat-square&logo=android&logoColor=white" alt="FinaSU" />
  <img src="https://img.shields.io/badge/LTO-thin_·_full_·_none-8E24AA?style=flat-square" alt="LTO" />
</p>

<p>
  <a href="#-quick-start"><b>Quick start</b></a> &nbsp;·&nbsp;
  <a href="#-kernel-sources"><b>Sources</b></a> &nbsp;·&nbsp;
  <a href="#-kernel-versions"><b>Versions</b></a> &nbsp;·&nbsp;
  <a href="#-managers--susfs"><b>Managers</b></a> &nbsp;·&nbsp;
  <a href="#-how-a-build-runs"><b>Pipeline</b></a> &nbsp;·&nbsp;
  <a href="#-flashing"><b>Flashing</b></a> &nbsp;·&nbsp;
  <a href="docs/ARCHITECTURE.md"><b>Architecture</b></a>
</p>

</div>

---

> [!CAUTION]
> **Flashing a custom kernel can bootloop or brick your device, and your warranty may no longer be valid.**
>
> Everything here is experimental and provided **as-is**. Before you flash:
>
> | | Requirement |
> |:---:|---|
> | 🔓 | Unlocked bootloader |
> | 📱 | **Poco F5** (`marblein`) or **Redmi Note 12 Turbo** (`marble`) — no other device |
> | 💾 | A stock `boot.img` from the **exact same ROM build**, saved **off-device** |
> | 🧩 | A ZIP matching your **ROM family** — see [compatibility](#-kernel-sources) |
>
> By flashing these artifacts you accept all risk. The maintainer is not responsible for bricked devices or data loss.

---

## ✨ What this is

Marble Kernel Builder is a **GitHub Actions pipeline** that compiles a flashable kernel for the Poco F5 / Redmi Note 12 Turbo without ever touching upstream kernel source.

The core idea is separation:

```
   this repo                          upstream kernel trees
   ─────────                          ─────────────────────
   workflows · scripts                Melt · LineageOS · Evolution-X
   config    · packaging     ──▶      Synkaeon (6.6) · aosp-pablo (16 / 17)
                                      (cloned clean, patched only in
   never patched in-tree               the ephemeral CI workspace)
```

Root managers and SUSFS are applied **inside the runner's temp workspace** and thrown away when the job ends. Nothing is ever committed back to a kernel tree.

| | Capability |
|:---:|---|
| 🧬 | **7 source presets** — Melt (HyperOS), LineageOS (23.2 / 24.0), Evolution-X, Synkaeon (6.6), aosp-pablo (16 / 17) |
| 🔑 | **5 root managers + baseline** — KernelSU, KernelSU-Next, SukiSU-Nova, BakaSU, FinaSU, or clean no-root |
| 🛡️ | **Optional SUSFS** — pinned `v2.4.0` (recommended) / legacy `v2.2.0` / `v2.1.0` presets, or a custom ref |
| ⚙️ | **Selectable LTO** — `none` · `thin` (default) · `full`, hardened for free runners |
| 📦 | **AnyKernel3 ZIPs** — codename verification + automatic boot backup before flashing |
| 🚀 | **Parallel matrix builds** — build every manager at once, one combined summary |
| 🔒 | **Pinned & attested** — commit-pinned toolchains, allowlisted managers, OIDC artifact attestations |

---

## 🚀 Quick start

<table>
<tr><td width="60" align="center"><h3>1</h3></td><td>

Open **[Actions → Build Marble Kernel → Run workflow](https://github.com/mohdakil2426/marble-kernel-builder/actions)**

</td></tr>
<tr><td align="center"><h3>2</h3></td><td>

Pick a **kernel source** and tick the **manager(s)** you want.
Leave `toolchain=auto` and `lto=thin` — they are already right for every preset.

</td></tr>
<tr><td align="center"><h3>3</h3></td><td>

Run it. When the job is green, download the artifact and flash the `.zip`.

</td></tr>
</table>

> [!TIP]
> **First time here?** Tick `src. Melt` with `build_none` and `lto=thin`. That is the fastest path to a known-good, no-root kernel and proves your flash workflow before root enters the picture. Then follow the [safe build order](#-safe-build-order).

---

## 🧬 Kernel sources

Presets are named after the project that maintains the tree. Select them with the `src.` checkboxes (LineageOS and aosp-pablo via their branch dropdowns); defined in [`config/kernel-sources.json`](config/kernel-sources.json).

| Preset | Upstream tree | Default ref | Defconfig | ROM family |
|---|---|---|---|---|
| **`melt`** | [`mohdakil2426/android_kernel_xiaomi_marble`](https://github.com/mohdakil2426/android_kernel_xiaomi_marble) | `melt-rebase` | `marble_defconfig` | 🟢 Stock **HyperOS** |
| **`lineageos-23.2`** | [`LineageOS/android_kernel_xiaomi_sm8450`](https://github.com/LineageOS/android_kernel_xiaomi_sm8450) | `lineage-23.2` | GKI + fragments | 🟠 **LOS-based** ROMs |
| **`lineageos-24.0`** | [`LineageOS/android_kernel_xiaomi_sm8450`](https://github.com/LineageOS/android_kernel_xiaomi_sm8450) | `lineage-24.0` | GKI + fragments | 🟠 **LOS-based** ROMs |
| **`evolution-x`** | [`Evolution-X-Devices/kernel_xiaomi_sm8450`](https://github.com/Evolution-X-Devices/kernel_xiaomi_sm8450) | `cnb` | GKI + fragments | 🟠 **LOS-based** ROMs |
| **`synkaeon-6.6`** | [`Synkaeon-Devices/kernel_xiaomi_sm8450`](https://github.com/Synkaeon-Devices/kernel_xiaomi_sm8450) | `cnb-6.6` | GKI + `waipio_perf` *(6.6, in-tree KSU-Next)* | 🟠 **Synkaeon / Evo X 6.6** |
| **`aosp-pablo-16`** | [`aosp-pablo/android_kernel_xiaomi_sm8450`](https://github.com/aosp-pablo/android_kernel_xiaomi_sm8450) | `16` | GKI + fragments | 🟠 **LOS-based** ROMs |
| **`aosp-pablo-17`** | [`aosp-pablo/android_kernel_xiaomi_sm8450`](https://github.com/aosp-pablo/android_kernel_xiaomi_sm8450) | `17` | GKI + fragments | 🟠 **LOS-based** ROMs |

> [!WARNING]
> **ROM family is not interchangeable.** A `melt` build is for **stock HyperOS**. The LOS-family builds are for **LineageOS-based custom ROMs only**. Flashing across families is the most common way to bootloop this device.

<details>
<summary><b>How the two defconfig modes differ</b></summary>

<br/>

**`single`** (Melt) — a plain, complete device defconfig:

```bash
make marble_defconfig
```

**`gki_fragments`** (all LOS-family presets) — generic GKI base plus vendor overlays merged on top:

```text
gki_defconfig
  + vendor/waipio_GKI.config     # SoC   (SM8450)
  + vendor/xiaomi_GKI.config     # OEM
  + vendor/marble_GKI.config     # device
  + vendor/debugfs.config
```

This is why LOS presets need a newer compiler — the merged config enables armv9 code paths that Android's `clang-r416183b` does not accept.

</details>

<details>
<summary><b>Source-local patches (optional overlay mechanism)</b></summary>

<br/>

A preset may optionally declare `source_patches` in [`config/kernel-sources.json`](config/kernel-sources.json) to apply CI-only patches under `patches/kernel-sources/<preset>/` (gated by `match_refs`, never pushed upstream). **No active preset currently declares `source_patches`**, so this step is a no-op until a tree needs a temporary overlay.

Presets that ship in-tree KernelSU can also set `"in_tree_ksu": true` (currently **`synkaeon-6.6`**, which ships built-in KernelSU-Next with `KSU_MULTI_MANAGER=y` and no built-in SUSFS); matrix builds automatically skip external managers (`manager != "none"`) with a `::warning::` unless `allow_in_tree_ksu_conflicts=true` (`ALLOW_IN_TREE_KSU_CONFLICTS=true`) is set. When overriding, `scripts/patch-manager.sh` moves the real in-tree `drivers/kernelsu` directory aside to `drivers/kernelsu.intree` and asserts a valid symlink (`[[ -L drivers/kernelsu ]]`) after setup so the external manager genuinely replaces it. SUSFS patch branches are auto-selected per preset (`gki-android12-5.10` for 5.10 trees; `gki-android15-6.6` `v2.4.0`/`latest` for `synkaeon-6.6`).

</details>

---

## 🌿 Kernel versions

Base kernel versions read from each upstream branch's top-level `Makefile` at branch HEAD, verified **2026-12-29**. Branch tips are mutable; every CI run records the exact resolved commit in `build-info.txt` / `build-info.json`.

| Preset | Branch | Kernel | Defconfig mode |
|---|---|---|---|
| **`melt`** | `melt-rebase` | **5.10.266** | `marble_defconfig` (single) |
| **`lineageos-23.2`** | `lineage-23.2` | **5.10.269** | GKI + fragments |
| **`lineageos-24.0`** | `lineage-24.0` | **5.10.276** | GKI + fragments |
| **`evolution-x`** | `cnb` | **5.10.269** | GKI + fragments |
| **`synkaeon-6.6`** | `cnb-6.6` | **6.6.166** *(android15-6.6)* | GKI + `waipio_perf.config` *(in-tree KSU-Next, `CLANG_VERSION=r510928`)* |
| **`aosp-pablo-16`** | `16` | **5.10.260** | GKI + fragments |
| **`aosp-pablo-17`** | `17` | **5.10.269** | GKI + fragments |

`EXTRAVERSION` is empty on all branches; `CONFIG_LOCALVERSION` from the defconfig may still append a suffix in the built kernel. Exact verified commits are listed in [`docs/versions.md`](docs/versions.md).

---

## 🔑 Managers & SUSFS

Only **official upstream** manager repositories are allowlisted at CI time. Random forks are rejected by [`validate-inputs.sh`](scripts/validate-inputs.sh) and covered by policy tests.

| Manager | Plain | + SUSFS | Resolved source |
|---|:---:|:---:|---|
| `none` | ✅ | — | Baseline no-root validation build |
| `kernelsu` | ✅ | ❌ | [`tiann/KernelSU@main`](https://github.com/tiann/KernelSU) |
| `kernelsu-next` | ✅ | ✅ | official [`@dev`](https://github.com/KernelSU-Next/KernelSU-Next) → SUSFS switches to [`pershoot@dev-susfs`](https://github.com/pershoot/KernelSU-Next) |
| `sukisu-nova` | ✅ | ✅ | [`@main`](https://github.com/SukiSU-Nova/SukiSU-Nova) → SUSFS switches to official `@builtin` *(formerly SukiSU Ultra; do not use `builtin-new`)* |
| `bakasu` | ✅ | ✅ | [`@main`](https://github.com/Baka-SU/BakaSU) — manager-side SUSFS & UI are built in *(formerly ReSukiSU)* |
| `finasu` | ✅ | ✅ | [`@master`](https://github.com/LyraVoid/FinaSU) — built-in FolkZygisk, Sui & SUSFS (`v2.2.2`, APK `me.yuki.fina`) |

> [!NOTE]
> **The one sanctioned exception** is `pershoot/KernelSU-Next@dev-susfs` — a CI-proven fork of official `dev` — used *only* for KernelSU-Next + SUSFS, because the official KernelSU-Next SUSFS path is not Marble-compatible. Official **KernelSU + SUSFS stays rejected** until a compatible integration exists.
>
> **Rebrands & upstream notes:** `SukiSU-Ultra/SukiSU-Ultra` 301-redirects to `SukiSU-Nova/SukiSU-Nova` (APK `com.sukisu.nova`; upstream `main/kernel/setup.sh` clones from a diverged Forgejo server and swallows checkout errors, so `scripts/patch-manager.sh` clones directly from GitHub and verifies `HEAD` for all managers). `ReSukiSU/ReSukiSU` 301-redirects to `Baka-SU/BakaSU` (APK stays `com.resukisu.resukisu` for upgrade continuity; `KSU_SUSFS` lives in a mutually exclusive `choice` block on `main` and version computation moved to `kernel/Kbuild`). `LyraVoid/FinaSU@master` (`v2.2.2`, APK `me.yuki.fina`) keeps `KSU_SUSFS` under a Tracepoint / SUSFS Inline `choice` block (builder uses default `KSU_HOOK_TRACEPOINT` + `CONFIG_KSU_SUSFS=y`, requiring `CONFIG_KALLSYMS_ALL=y`); its `kernel/Kbuild` defaults `KSU_EXPECTED_SIZE`/`HASH` to upstream KernelSU's placeholder, so `me.yuki.fina` needs `KSU_EXPECTED_SIZE`/`HASH` overrides or `KSU_DYNAMIC_MANAGER=y` opt-in to be trusted.

**For SUSFS builds, use `kernelsu-next`, `sukisu-nova`, `bakasu`, or `finasu`.** SUSFS with `none` or `kernelsu` is blocked at validation.

<details>
<summary><b>SUSFS pins &amp; userspace module</b></summary>

<br/>

Kernel branch `gki-android12-5.10`, from [`simonpunk/susfs4ksu`](https://gitlab.com/simonpunk/susfs4ksu):

| Preset | Target | Description |
|---|---|---|
| `latest` *(default)* | `gki-android12-5.10` branch HEAD | Dynamically tracks newest upstream commits and version from `susfs.h` (`22cb310d506c77c81df6901724abf9fb28302690`, `v2.4.0` as of 2026-12-29) |
| `v2.4.0` | `6f9968f20f0afa11a21f40ed159262c3b3881c73` | Recommended pinned stable commit (verified from `Baka-SU/BakaSU` `v1.0.0` release notes & `susfs.h`) |
| `v2.2.0` | `4003ecf2d01c6d13fa8edf6c4f2607365738dc3d` | Legacy pinned commit (emits warnings / incompatible with latest upstream refs) |
| `v2.1.0` | `86114db0c49f20fa7857b8b559f3ab87cbc2d00d` | Legacy pinned commit (WildKernels GKI r4 pin; incompatible with latest upstream refs) |
| `custom` | User `susfs_ref` input | Custom branch, tag, or commit SHA |

All four SUSFS managers (`kernelsu-next` via `pershoot@dev-susfs`, `sukisu-nova@builtin`, `bakasu@main`, `finasu@master`) enable `KSU_SUSFS_PRIORITY_UID_FILTER` (`default y`), so use `latest` or `v2.4.0` with current upstream refs. The kernel side is only half of SUSFS — after flashing `kernelsu-next` or `sukisu-nova`, also install the matching **[userspace module](https://github.com/sidex15/susfs4ksu-module/releases)** and configure your hiding rules. **`BakaSU` ships a built-in SUSFS UI + `ksud`** and does not require `sidex15/susfs4ksu-module`; **`FinaSU` also provides built-in SUSFS controls in its manager**. The final config is verified to contain `CONFIG_KSU=y` and `CONFIG_KSU_SUSFS=y`.

</details>

---

## ⚙️ How a build runs

Two workflows do the work: **`build-matrix.yml`** is the entrypoint you use, generating per-family seed/fan-out matrices via [`scripts/marble.py`](scripts/marble.py), prefetching shared refs + a `susfs4ksu-bundle.tar.gz` tarball once in `setup`, calling reusable **`build-core.yml`** across **`melt`/`los` lanes**, then running one batched **`finalize`** job (summary + `actions/attest`, **37→1** VM).

```mermaid
flowchart TD
    A["▶️ Build Marble Kernel<br/><sub>build-matrix.yml</sub>"] --> B["🧪 setup<br/><sub>policy tests + shared refs + susfs4ksu bundle<br/>+ melt/los seed/fanout matrices</sub>"]
    B --> SM["🌱 seed-melt<br/><sub>cache_mode=seed</sub>"]
    B --> SL["🌱 seed-los<br/><sub>cache_mode=seed</sub>"]
    SM --> FM["🔧 fanout-melt<br/><sub>restore-only · max-parallel: 16</sub>"]
    SL --> FL["🔧 fanout-los<br/><sub>restore-only · max-parallel: 16</sub>"]
    SM & FM & SL & FL --> D["📋 finalize<br/><sub>summary + batched actions/attest (37→1 VM)</sub>"]
    D --> E{"create_draft_release?"}
    E -->|yes| F["🚀 ZIP-only draft release<br/><sub>contents: write only · marble-&lt;tag&gt;-rN</sub>"]
    E -->|no| G["📦 artifacts only"]

    style A fill:#2088FF,stroke:#1a6fd4,color:#fff
    style B fill:#8E24AA,stroke:#6a1b7a,color:#fff
    style SM fill:#F57C00,stroke:#e65100,color:#fff
    style SL fill:#F57C00,stroke:#e65100,color:#fff
    style D fill:#00897B,stroke:#00695c,color:#fff
    style F fill:#43A047,stroke:#2e7d32,color:#fff
    style G fill:#546E7A,stroke:#37474f,color:#fff
```

Inside each build job, `build-core.yml` runs a consolidated **~13-step** pipeline (`jobs.build` stays `contents: read` + `packages: read` only). Object-cache pushes run in an isolated **`jobs.save-cache`** job (`packages: write`, only on `seed` + `ghcr-oras`); attestation runs once in `build-matrix.yml`'s `finalize` job:

```mermaid
flowchart LR
    subgraph S1["① Resolve & Prepare"]
        A1["source + validate<br/>+ prefetched refs"] --> A2["Prepare build env<br/>(LLVM 22.1.8 direct / Clang + AK3 cache)"] --> A3["restore cache<br/>(ghcr-oras / gha)"]
    end
    subgraph S2["② Integrate"]
        C1["manager"] --> C2["SUSFS bundle"]
    end
    subgraph S3["③ Produce"]
        D1["compile<br/>(ccache 4G/6G)"] --> D2["AnyKernel3<br/>ZIP + audit"]
    end
    subgraph S4["④ Save Cache (seed)"]
        E1["isolated save-cache<br/>(packages: write)"]
    end
    S1 --> S2 --> S3 --> S4
```

> [!IMPORTANT]
> Manager and SUSFS integration happens in **step ③, inside the runner's workspace**. The kernel repositories are cloned read-only and never receive a commit.

<details>
<summary><b>All workflow inputs</b></summary>

<br/>

| Input | Default | Description |
|---|---|---|
| `build_source_melt` | `false` | src. Melt · melt-rebase · HyperOS |
| `build_source_lineageos_branch` | `none` | src. LineageOS · branch: `none` · `lineage-23.2` · `lineage-24.0` · `both` |
| `build_source_evolution_x` | `false` | src. Evolution-X · cnb · LOS |
| `build_source_synkaeon_6_6` | `none` | src. Synkaeon 6.6 · version: `none` · `latest` (`6.6.166`) · `6.6.164` · `6.6.144` · `all` |
| `build_source_aosp_pablo_branch` | `none` | src. aosp-pablo · branch: `none` · `16` · `17` · `both` |
| `build_source_all` | `false` | src. ALL · 7 presets |
| `source_ref` | *(empty)* | Override branch/tag/commit (empty = preset defaults) |
| `build_none` | `false` | Baseline no-root kernel |
| `build_kernelsu` | `false` | KernelSU (auto no-SUSFS routing in matrix runs) |
| `build_kernelsu_next` | `false` | KernelSU-Next |
| `build_sukisu_nova` | `false` | SukiSU-Nova (formerly SukiSU Ultra) |
| `build_bakasu` | `false` | BakaSU (formerly ReSukiSU) |
| `build_finasu` | `false` | FinaSU (FolkZygisk, Sui, SUSFS) |
| `enable_susfs` | `false` | Applies to KSU-Next, SukiSU-Nova, BakaSU, FinaSU |
| `susfs_version` | `latest` | `latest` · `v2.4.0` · `v2.2.0` · `v2.1.0` · `custom` |
| `susfs_ref` | *(empty)* | Branch/tag/commit — only with `custom` |
| `toolchain` | **`auto`** | `auto` picks the preset's recommendation · or force `android-r416183b` / `llvm-22.1.8` |
| `lto` | `thin` | `none` · `thin` · `full` |
| `build_scope` | `image-only` | `image-only` or `full` |
| `enable_ccache` | `true` | Object cache + ThinLTO cache when `lto=thin` |
| `cache_backend` | `ghcr-oras` | Cache backend: `ghcr-oras` (default, GHCR + ORAS `v1.5.0`) or `gha` fallback |
| `ccache_compress` | `false` | Optional ccache compression (`ENABLE_CCACHE_COMPRESS`, default `false` for speed) |
| `create_draft_release` | `false` | ZIP-only draft release after a fully green run |
| `allow_in_tree_ksu_conflicts` | `false` | Allow external managers on sources marked `in_tree_ksu` |
| `use_env_container` | `false` | Run builds inside pre-built GHCR `marble-env-*` containers (requires merging `build-env-images.yml` to `main`, running it once, and flipping images Public) |

Ticking several `build_*` boxes runs per-family `seed-melt`/`seed-los` jobs first (to warm ccache + ThinLTO), then fans out `fanout-melt`/`fanout-los` in `restore-only` mode (`max-parallel: 16`, `fail-fast: false`), using **25/25** workflow inputs (GitHub's hard limit — adding another input requires consolidating existing ones). In matrix runs with `enable_susfs=true`, `none` and `kernelsu` are auto-routed to `enable_susfs=false` with a `::warning::` (direct `validate-inputs` still rejects them). Sources marked `"in_tree_ksu": true` (`synkaeon-6.6`) skip external managers with a `::warning::` unless `allow_in_tree_ksu_conflicts=true` (`ALLOW_IN_TREE_KSU_CONFLICTS=true`) is set (all-sources × all-managers yields `37` entries; `42` with override).

</details>

<details>
<summary><b>Toolchains, LTO and free-runner limits</b></summary>

<br/>

`toolchain=auto` resolves from the preset — you rarely need to override it.

| Toolchain | Used by | Pinning |
|---|---|---|
| `android-r416183b` | Melt / HyperOS | Sparse checkout at commit `6e3223f7…`, verified before use |
| `llvm-22.1.8` | **required** for all LOS-family presets (armv9) | Slim `kernel.org` PGO tarball (`77.5 MiB`) + SHA-256 `8d5d1e52…` |

Live GitHub `ubuntu-24.04` runners expose ~4 vCPUs and ~15 GiB RAM (smaller runners may have ~7 GiB RAM), so the pipeline tunes itself cleanly:

| Guard | Behavior |
|---|---|
| Swap | **16 GiB** `/swapfile` added whenever `lto != none` |
| Parallelism | `JOBS=$(nproc)` (4 on live runners); optional `JOBS_CAP` env override |
| ThinLTO | `--thinlto-jobs=2`, cache at `~/.cache/thinlto` (`cache_size_bytes=2g:cache_size_files=100000`) via make-line `LD=` wrapper |
| Object cache | Default **`GHCR + ORAS v1.5.0`** (`marble-cache`) via isolated `jobs.save-cache`; `gha` fallback |
| `ccache` tuning | **`4G`** (Android Clang) / **`6G`** (LLVM 22) + `ccache -c` cleanup; `ENABLE_CCACHE_COMPRESS=false` default (opt-in via `ccache_compress`; `CCACHE_COMPRESS` unset for `ccache >=4`) |
| `AnyKernel3` | Cached via `Restore AnyKernel3 cache` (`actions/cache@v6.1.0`) and baked in `docker/Dockerfile.marble-env` (`ANYKERNEL3_REF`, `safe.directory`) |
| LLVM 22.1.8 | Slim `kernel.org` tarball fetched directly inside `Prepare build environment` (no cold cache save race) |
| Seed-and-fan-out | Per-family `seed-melt`/`seed-los` warm ccache + ThinLTO; `fanout-melt`/`fanout-los` restore read-only |
| Disk | Hosted SDKs purged only when free space `< 35 GiB` |
| Maintenance | Weekly `.github/workflows/maintenance.yml` (`0 6 * * 0` + `workflow_dispatch` `dry_run`, `prune_stale_tagged: false`, `tagged_retention_days: 90`) checks OCI index references before pruning untagged GHCR digests and cleans stale `actions/cache` entries (`always() && !cancelled()`, ignoring `404` races) |
| Kernel checkout | Non-interactive `git fetch` (`GIT_TERMINAL_PROMPT=0`, `GIT_HTTP_LOW_SPEED_LIMIT=1000`, `GIT_HTTP_LOW_SPEED_TIME=60`, `timeout 300`, 3× retry with backoff) |
| Telemetry & summaries | Live `Telemetry:` line (`jobs`, `peak_rss_mb`, `thinlto_files`, `thinlto_bytes`, `ccache_size`); matrix summaries deduplicate source cards by `(kernel_source, source_commit, toolchain, lto)` with mixed `SUSFS` counts, render `—` for `none` version, fold raw `ccache -s` in `<details>`, and add `Jobs` / `Peak RSS` / `ThinLTO size` columns; `metadata.py` strips trailing `-dirty` from `manager_build_version_name` |

> [!IMPORTANT]
> **One-time GHCR setup:** after the first push creates the `marble-cache` package, open GitHub UI (**Packages → `marble-cache` → Package settings → Change visibility → Public**) so read-only pulls work cleanly across jobs.

| Mode | When |
|---|---|
| `none` | Fastest link — quick smoke builds |
| **`thin`** | **Default.** The free-runner-safe choice |
| `full` | Best optimization, memory-heavy — expect OOM on free runners |

</details>

---

## 📦 Artifacts

Each build job uploads `marble-flash-<label>-<scope>-r<run>` (30-day retention, stored uncompressed):

```text
marble-flash-ksunext-susfs-image-only-r121/
├─ AK3_marble_MELT_melt_android12-5.10-266_ksunext-v3.2.0-code33203_susfs-v2.4.0_r121.zip
├─ …zip.sha256                 # checksum
├─ build-info.txt              # every resolved commit + workflow metadata
├─ build-info.json             # same, machine-readable
├─ summary.md                  # human report, includes the Cache section
├─ zip-audit.txt               # ZIP structure audit
└─ ccache-stats.txt            # raw ccache -s
```

**Naming scheme**

```text
AK3_marble_<FAMILY>_<source>[_<androidBase>-<sublevel>]_<manager>[-version][-codeN][_susfs-vX.Y.Z]_rN.zip
           ▲        ▲        ▲                           ▲                              ▲          ▲
           │        │        │                           │                              │          └ run number
           │        │        │                           │                              └ omitted when SUSFS is off
           │        │        │                           └ manager id, or "noroot" for a baseline build
           │        │        └ Android GKI base + sublevel from Makefile (e.g. android12-5.10-269, android15-6.6-166)
           │        └ preset id
           └ MELT (melt) or LOS (lineageos-23.2 · lineageos-24.0 · evolution-x · synkaeon-6.6 · aosp-pablo-16 · aosp-pablo-17)
```

```text
AK3_marble_MELT_melt_android12-5.10-266_ksunext-v3.2.0-code33203_susfs-v2.4.0_r121.zip
AK3_marble_LOS_lineageos-24.0_android12-5.10-276_ksunext-v3.2.0-code33203_susfs-v2.4.0_r121.zip
AK3_marble_LOS_evolution-x_android12-5.10-269_sukisu-nova-v3.0.0_susfs-v2.4.0_r122.zip
AK3_marble_LOS_aosp-pablo-17_android12-5.10-269_bakasu-v1.0.0_r123.zip
AK3_marble_LOS_synkaeon-6.6_android15-6.6-166_noroot_r124.zip
AK3_marble_MELT_melt_android12-5.10-266_noroot_r124.zip
```

> [!NOTE]
> **LTO and toolchain are deliberately not in the filename.** They would make names unreadable and they are already recorded in the flash banner and `build-info.*`. Read those, not the filename, to know exactly what you have.

<details>
<summary><b>Draft releases</b></summary>

<br/>

Tick **`create_draft_release`** on the same run. The release job is gated on *every* selected build **and** the combined summary succeeding, then creates draft tag `marble-<source(s)>-r<run>` (shortened to `marble-all-r<run>` for all 7 presets or `marble-multi-Nsrc-r<run>` for >2 sources).

- Assets are **flashable ZIPs only** — checksums and metadata stay in Actions artifacts.
- Checksums are re-verified by `prepare-promoted-release.sh` before anything is attached.
- The CI-only **Cache** section is stripped from the public release notes.
- The checkbox *is* the gate; no GitHub Environment approval is involved.
- It stays a **draft** — you review and publish by hand.

</details>

---

## 🧪 Safe build order

Each step proves one new variable. Verify before moving on.

| Step | Build | Proves |
|:---:|---|---|
| **1** | `melt` · `build_none` · `lto=thin` · `image-only` | Toolchain, packaging, your flash process |
| **2** | `melt` · one manager · SUSFS **off** | Manager integration |
| **3** | `melt` · `kernelsu-next` / `sukisu-nova` / `bakasu` / `finasu` · SUSFS **on** | The boot-proven root path |
| **4** | LOS preset · `toolchain=auto` · `build_none` first | The armv9 / GKI-fragment path |
| **5** | Multi-manager matrix · optional draft release | Fan-out and release plumbing |

---

## 📲 Flashing

**You need:** an unlocked bootloader · a `marble`/`marblein` device · a ZIP matching your ROM family · your stock `boot.img` from the **same** ROM build, stored **off-device** · the matching manager app.

<table>
<tr><td width="60" align="center"><h3>1</h3></td><td>Download the ZIP and <b>verify its SHA-256</b> against the build summary.</td></tr>
<tr><td align="center"><h3>2</h3></td><td>Flash to the <b>active slot</b> with <a href="https://github.com/fatalcoder524/KernelFlasher/releases">Kernel Flasher</a>.</td></tr>
<tr><td align="center"><h3>3</h3></td><td>AnyKernel3 verifies the codename (<code>marble</code>/<code>marblein</code>) and <b>auto-backs up your current boot</b> to <code>/sdcard/marble-kernel-backup/</code>.</td></tr>
<tr><td align="center"><h3>4</h3></td><td>Reboot, then install the matching manager app.</td></tr>
<tr><td align="center"><h3>5</h3></td><td>SUSFS build? For <code>kernelsu-next</code> / <code>sukisu-nova</code>, also install the <a href="https://github.com/sidex15/susfs4ksu-module/releases">SUSFS userspace module</a> and set your hiding rules (<b>BakaSU</b> has built-in SUSFS UI + <code>ksud</code>).</td></tr>
</table>

> [!CAUTION]
> **Bootloop recovery** — flash the stock `boot.img` from the **same ROM build** back to the active slot. On A/B devices make sure you target the correct slot (or both). This is why the backup above is not optional.

---

## 🔒 Verified pins

Every moving input is pinned and recorded. Full table: [`docs/versions.md`](docs/versions.md).

| Component | Pin |
|---|---|
| **Android Clang** | `clang-r416183b` @ `6e3223f76384455acde43affde3df0ea9df66c0d` |
| **LLVM** | `22.1.8` (`kernel.org` slim PGO, 77.5 MiB), SHA-256 `8d5d1e52a06e1c10e457fd36489047053ac451ddad9c88017b0d0fc6b8e5d4c0` |
| **AnyKernel3** | `dca9dc370838d919d56c1f59ec78b27a14a72c68` (cached + baked in `Dockerfile.marble-env`) |
| **ORAS** | `v1.5.0` · SHA-256 `a3f9600ede822fa0eacc1160cb27243c1253f62cf2ddada7bebe203c551e6bb6` (`ghcr-oras` cache backend) |
| **SUSFS `v2.4.0`** | `6f9968f20f0afa11a21f40ed159262c3b3881c73` *(recommended; `latest` HEAD `22cb310d506c77c81df6901724abf9fb28302690`)* |
| **SUSFS `v2.2.0`** | `4003ecf2d01c6d13fa8edf6c4f2607365738dc3d` *(legacy)* |
| **SUSFS `v2.1.0`** | `86114db0c49f20fa7857b8b559f3ab87cbc2d00d` *(legacy)* |
| **KernelSU** | `tiann/KernelSU@main` |
| **KernelSU-Next** | official `@dev` · SUSFS `pershoot@dev-susfs` |
| **SukiSU-Nova** | `SukiSU-Nova/SukiSU-Nova@main` · SUSFS `@builtin` *(formerly SukiSU Ultra)* |
| **BakaSU** | `Baka-SU/BakaSU@main` *(formerly ReSukiSU)* |
| **FinaSU** | `LyraVoid/FinaSU@master` (`v2.2.2`, `28f435b1…`) |

Review `config/susfs-refs.json` and `config/managers.json` every **2–4 weeks**, or immediately after upstream breaks CI.

<details>
<summary><b>CI reliability practices</b></summary>

<br/>

| Area | Practice |
|---|---|
| **Actions** | Every third-party action pinned to an immutable commit SHA · Dependabot weekly |
| **Toolchains** | Clang verified against its pinned commit before checkout; LLVM SHA-256 checked before extraction |
| **Provenance** | OIDC-backed [artifact attestations](https://github.com/mohdakil2426/marble-kernel-builder/attestations) on every final ZIP |
| **Permissions** | `jobs.build`: `contents: read`, `packages: read` (step-scoped `GH_TOKEN`); `jobs.save-cache`: isolated `packages: write` (`seed` + `ghcr-oras`); `finalize`: batched `actions/attest` (`id-token: write`, `attestations: write`, `actions: read` — 37→1 VM); `release`: isolated `contents: write` |
| **Policy** | Manager/SUSFS/LTO allowlists and `in_tree_ksu` guard enforced **before** the matrix fans out |
| **Object caches** | `GHCR + ORAS v1.5.0` default (`gha` fallback); per-family seed jobs save ccache (`4G`/`6G`) + ThinLTO even on failure; fanout jobs run `restore-only` |
| **Concurrency** | Groups keyed on source + toolchain + LTO + SUSFS + scope, so unrelated builds never cancel each other |

**Device boot proof:** KernelSU-Next / SukiSU Ultra (now SukiSU-Nova) / ReSukiSU (now BakaSU) + SUSFS `v2.2.0` on **Melt / HyperOS**, 2026-06-22 (prior to the late-2026 upstream rebrands and SUSFS `v2.4.0` bump). LOS-family manager builds are verified at compile-and-package level in CI, and have not been re-boot-tested on device.

</details>

---

## 🗂️ Repository layout

```text
marble-kernel-builder/
├── .github/workflows/
│   ├── build-matrix.yml       # ▶ entrypoint: setup + melt/los lanes + batched finalize + release
│   ├── build-core.yml         # reusable ~13-step build pipeline + isolated save-cache
│   ├── build-env-images.yml   # optional weekly/manual GHCR builder image (--provenance=false, Buildx GHA cache)
│   ├── maintenance.yml        # weekly GHCR / marble-cache / orphan actions/cache cleanup (OCI index safe)
│   └── preflight.yml          # shellcheck · actionlint · workflow Python AST check · bash + Python tests
├── scripts/                   # ← marble.py shim + marble_lib/ stdlib package + lib/git-common.sh + install-oras.sh + thin wrappers
├── docker/                    # optional GHCR builder Dockerfile
├── config/                    # kernel-sources · managers · susfs-refs · pins
├── patches/kernel-sources/    # optional per-preset CI-only patches
├── ak3/                       # AnyKernel3 overlay (anykernel.sh + banner)
├── tests/                     # 20 bash suites + Python unit tests (test_marble.py)
├── pyproject.toml             # ruff + pytest config
└── docs/                      # ARCHITECTURE · versions · manager-matrix
```

> [!NOTE]
> **Why `scripts/marble.py` + thin bash wrappers instead of composite actions?** Because you can run and test everything locally in seconds. Core logic lives in pure-stdlib `scripts/marble.py`, thin `scripts/*.sh` wrappers keep workflow calls simple, and `tests/test_marble.py` plus `tests/test-*.sh` verify behavior outside CI.

**Going deeper:** [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) covers CI topology, cache identity, LTO application order, packaging, trust boundaries, and how to add a preset.

---

## 🔗 Resources

<table>
<tr><td valign="top" width="50%">

**Kernel sources**

- [Melt / HyperOS](https://github.com/mohdakil2426/android_kernel_xiaomi_marble)
- [LineageOS SM8450](https://github.com/LineageOS/android_kernel_xiaomi_sm8450)
- [Evolution-X SM8450](https://github.com/Evolution-X-Devices/kernel_xiaomi_sm8450)
- [Synkaeon SM8450 (6.6)](https://github.com/Synkaeon-Devices/kernel_xiaomi_sm8450)
- [aosp-pablo SM8450](https://github.com/aosp-pablo/android_kernel_xiaomi_sm8450)

**Tooling**

- [AnyKernel3](https://github.com/osm0sis/AnyKernel3)
- [Kernel Flasher](https://github.com/fatalcoder524/KernelFlasher/releases)
- [WildKernels](https://github.com/WildKernels/GKI_KernelSU_SUSFS) *(CI reference)*

</td><td valign="top" width="50%">

**Root managers**

- [KernelSU](https://github.com/tiann/KernelSU)
- [KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next)
- [pershoot `dev-susfs`](https://github.com/pershoot/KernelSU-Next)
- [SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova) *(formerly SukiSU Ultra)*
- [BakaSU](https://github.com/Baka-SU/BakaSU) *(formerly ReSukiSU)*
- [FinaSU](https://github.com/LyraVoid/FinaSU)

**SUSFS**

- [susfs4ksu](https://gitlab.com/simonpunk/susfs4ksu) *(kernel side)*
- [SUSFS module](https://github.com/sidex15/susfs4ksu-module) *(userspace)*

</td></tr>
</table>

---

## 🏆 Credits

This builder is glue. The hard parts belong to other people.

**[osm0sis](https://github.com/osm0sis)** — AnyKernel3 · **[tiann](https://github.com/tiann)** — KernelSU · **[KernelSU-Next team](https://github.com/KernelSU-Next)** · **[pershoot](https://github.com/pershoot)** — the KSU-Next SUSFS path · **[SukiSU-Nova team](https://github.com/SukiSU-Nova)** *(formerly SukiSU Ultra)* · **[BakaSU team](https://github.com/Baka-SU)** *(formerly ReSukiSU)* · **[FinaSU team](https://github.com/LyraVoid/FinaSU)** · **[simonpunk](https://gitlab.com/simonpunk)** — susfs4ksu · **[sidex15](https://github.com/sidex15)** — SUSFS module · **[WildKernels](https://github.com/WildKernels)** — reference CI, LTO and cache patterns · **Melt, LineageOS, Evolution-X, Synkaeon and aosp-pablo maintainers** — the kernel trees · **the marble community** — HyperOS and LOS-family device support.

🙏 Thank you to everyone who publishes their work openly.

---

## 💬 Support

- 🐛 Builder or CI problem → **[open an issue](https://github.com/mohdakil2426/marble-kernel-builder/issues)**
- 📐 How it works → [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)
- 🔖 Exact pins → [`docs/versions.md`](docs/versions.md)
- 🔑 Manager rules → [`docs/manager-matrix.md`](docs/manager-matrix.md)

> Please include the **run URL** and the `build-info.txt` from your artifact — it contains every resolved commit and makes a build reproducible on the first try.

---

<div align="center">
<sub>

**⚡ Built with GitHub Actions, for `marble`**

Poco F5 · Redmi Note 12 Turbo &nbsp;|&nbsp; KernelSU family · SUSFS

</sub></div>
