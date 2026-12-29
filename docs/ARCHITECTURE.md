# Marble Kernel Builder — Architecture

**Audience:** maintainers, contributors, and agents working on CI, packaging, or policy.  
**Scope:** how `marble-kernel-builder` designs and runs builds — not how to flash a phone (see [README](../README.md)).  
**Aligned with:** branch `feature/kernel-sources-refresh` (Phase 0–3 + optimization batch + Run #59 hardening + `synkaeon-6.6` `android15-6.6` preset + `finasu` manager: `setup`-level shared refs & `susfs4ksu` bundle, per-family `melt`/`los` lanes, batched `finalize` attest 37→1 VM, generic `in_tree_ksu` guard & `allow_in_tree_ksu_conflicts` override, `GHCR + ORAS v1.5.0` cache backend with isolated `jobs.save-cache`, `AnyKernel3` cache/bake, consolidated `~13` steps, resilient `timeout 300 git fetch` kernel checkout, live `Telemetry:` logging, `metadata.py` trailing `-dirty` strip, deduplicated matrix source cards with folded `ccache -s` and telemetry columns, `ccache` `4G`/`6G` cap + `ccache -c` + `ENABLE_CCACHE_COMPRESS=false`, ThinLTO cache policy, and `maintenance.yml`).

---

## Table of contents

1. [Purpose and non-goals](#1-purpose-and-non-goals)
2. [Design principles](#2-design-principles)
3. [System context](#3-system-context)
4. [Repository layout and layering](#4-repository-layout-and-layering)
5. [Workflow topology](#5-workflow-topology)
6. [Matrix generation](#6-matrix-generation)
7. [Kernel source architecture](#7-kernel-source-architecture)
8. [Build-core pipeline (detailed)](#8-build-core-pipeline-detailed)
9. [Manager and SUSFS architecture](#9-manager-and-susfs-architecture)
10. [LTO architecture](#10-lto-architecture)
11. [Caching architecture](#11-caching-architecture)
12. [Packaging and artifacts](#12-packaging-and-artifacts)
13. [Metadata and provenance](#13-metadata-and-provenance)
14. [Testing and quality gates](#14-testing-and-quality-gates)
15. [Security and trust boundaries](#15-security-and-trust-boundaries)
16. [Failure modes (operator map)](#16-failure-modes-operator-map)
17. [Script catalog](#17-script-catalog)
18. [Extensibility guide](#18-extensibility-guide)
19. [Marble vs WildKernels (architecture comparison)](#19-marble-vs-wildkernels-architecture-comparison)
20. [Glossary](#20-glossary)
21. [Related documents](#21-related-documents)
22. [Summary](#22-summary)

---

## 1. Purpose and non-goals

### 1.1 What this system is

Marble Kernel Builder is a **CI-only packaging and integration layer** for:

| Device | Codename |
|--------|----------|
| Poco F5 | `marblein` |
| Redmi Note 12 Turbo | `marble` |

It:

1. Checks out a **clean remote kernel tree** (never permanently patched upstream).
2. Optionally injects an **allowlisted** KernelSU-family manager and **SUSFS** in a temporary workspace.
3. Compiles with a **pinned toolchain** and selectable **Clang LTO** mode.
4. Packages an **AnyKernel3** flashable ZIP plus metadata, audit, and provenance.
5. Optionally creates a **ZIP-only draft GitHub release** from the same successful matrix run.

### 1.2 What this system is not

| Non-goal | Reason |
|----------|--------|
| Full AOSP / Lineage ROM build | Out of scope; kernels only |
| Permanent in-tree KSU/SUSFS forks | Clean two-repo model |
| Arbitrary custom manager URLs | Security / policy allowlist |
| Multi-device mega-matrix (100+ phones) | Single-device focus; simpler scripts |
| Default `full` build_scope shipping modules/dtbs as flash zips | Default is `image-only`; `full` is optional CI target set |

Default CI scope is **`image-only`** (kernel `Image` → AnyKernel ZIP).

---

## 2. Design principles

| Principle | Meaning in practice |
|-----------|---------------------|
| **Two-repo / clean source** | Builder holds workflows + scripts; kernel sources stay remote and unpatched in-tree. |
| **Data over hardcoding** | Managers → `config/managers.json`; kernel presets → `config/kernel-sources.json`; SUSFS pins → `config/susfs-refs.json`; pins/toolchains → `config/marble.env`. |
| **Policy before cost** | Invalid manager/SUSFS/LTO combos fail in validation, not after 20 minutes of compile. |
| **Matrix as single entrypoint** | One user-facing workflow for one or many managers — no parallel “single build” dispatch. |
| **Scripts over mega-YAML** | Core logic lives in 100% stdlib `scripts/marble.py` with thin `scripts/*.sh` wrappers; workflows orchestrate. Contrasts WildKernels-style heavy `.github/actions` + Python matrices. |
| **Free-runner realism** | Thin LTO + swap + job caps + multi-level caches so GitHub-hosted runners (~7 GiB RAM) can finish LOS/LLVM builds. |
| **Small artifacts** | Flash ZIP + checksum + metadata + summary + audit; no multi-hundred-MB debug bundles. |
| **Provenance first** | Exact commits, toolchain digests, LTO mode, cache hits recorded in `build-info.*`. |

---

## 3. System context

```text
┌──────────────────────────────────────────────────────────────────┐
│  Operator (GitHub Actions UI)                                    │
│  • src. presets · Managers · lto · toolchain · SUSFS · release  │
└────────────────────────────┬─────────────────────────────────────┘
                             │ workflow_dispatch
                             ▼
┌──────────────────────────────────────────────────────────────────┐
│  marble-kernel-builder (this repo)                               │
│  workflows/  scripts/  config/  ak3/  tests/                     │
└───────────────┬────────────────────────────┬─────────────────────┘
                │ checkout builder           │ resolve + checkout
                │                            ▼
                │              ┌──────────────────────────────────┐
                │              │ Remote kernel source (selected)  │
                │              │ melt | lineageos-23.2/24.0 | evo-x | synkaeon-6.6 | aosp-pablo-16/17 │
                │              └──────────────────────────────────┘
                │                            │
                ▼                            ▼
┌──────────────────────────────────────────────────────────────────┐
│  Ephemeral ubuntu-24.04 runner workspace                         │
│  patch manager + SUSFS → compile → AnyKernel ZIP → upload        │
└────────────────────────────┬─────────────────────────────────────┘
                             │
         ┌───────────────────┼───────────────────┐
         ▼                   ▼                   ▼
   Actions artifacts    Actions caches      Optional draft
   (flash + summary)   (clang/llvm/       GitHub Release
                        ccache/thinlto)    (ZIPs only)
```

### Control vs data flow

```text
Control flow (who calls what)
─────────────────────────────
build-matrix.yml
  ├─ setup          → policy tests + resolve-shared-refs.sh + susfs4ksu-bundle.tar.gz + melt/los matrices
  ├─ seed-melt[*]   → build-core.yml (cache_mode=seed)
  ├─ fanout-melt[*] → build-core.yml (cache_mode=restore-only, max-parallel: 16)
  ├─ seed-los[*]    → build-core.yml (cache_mode=seed)
  ├─ fanout-los[*]  → build-core.yml (cache_mode=restore-only, max-parallel: 16)
  │                    ├─ build job (contents: read, packages: read; ~13 consolidated steps)
  │                    └─ save-cache job (isolated packages: write; seed + ghcr-oras only)
  ├─ finalize       → download artifacts once + matrix-summary + batched actions/attest (37→1 VM)
  └─ release?       → prepare-promoted-release.sh + gh release create (contents: write only)

Data flow (what moves)
──────────────────────
config/*.json + marble.env
  → resolve-kernel-source / resolve-refs
  → kernel-source/ + manager + susfs patches (ephemeral)
  → out/Image → release/*.zip + build-info.*
  → artifact marble-flash-… → (optional) draft release assets
```

---

## 4. Repository layout and layering

```text
marble-kernel-builder/
├── .github/
│   ├── workflows/
│   │   ├── build-matrix.yml       # ONLY user-facing build entrypoint (melt/los lanes + finalize + release)
│   │   ├── build-core.yml         # Reusable ~13-step pipeline + isolated save-cache
│   │   ├── build-env-images.yml   # Optional weekly/manual GHCR builder image workflow
│   │   ├── maintenance.yml        # Weekly GHCR/marble-cache/actions-cache cleanup (cron + dry_run)
│   │   └── preflight.yml          # Static gate (shellcheck, actionlint, bash + Python tests)
│   └── dependabot.yml
├── docker/
│   └── Dockerfile.marble-env   # Optional GHCR builder image definition
├── config/
│   ├── marble.env              # Device, pins, toolchain URLs/SHAs
│   ├── managers.json           # Official manager allowlist + refs + zip_token
│   ├── kernel-sources.json     # Author-named kernel presets
│   └── susfs-refs.json         # SUSFS version → commit map
├── scripts/                    # Core stdlib CLI (marble.py + marble_lib/) + thin bash wrappers
│   ├── marble.py               # Thin CLI entrypoint shim
│   ├── marble_lib/             # Modular stdlib modules (common, matrix, metadata, packaging, build_summary, matrix_summary, cli)
│   ├── resolve-kernel-source.sh
│   ├── resolve-toolchain.sh
│   ├── validate-inputs.sh
│   ├── generate-build-matrix.sh
│   ├── resolve-refs.sh
│   ├── resolve-shared-refs.sh
│   ├── install-oras.sh
│   ├── oci-cache.sh
│   ├── apply-kernel-source-patches.sh
│   ├── patch-manager.sh
│   ├── apply-susfs.sh
│   ├── build-kernel.sh
│   ├── package-anykernel.sh
│   ├── prepare-promoted-release.sh
│   ├── generate-build-summary.sh
│   ├── generate-matrix-summary.sh
│   ├── write-build-info-json.sh
│   ├── audit-flashable-zip.sh
│   ├── read-manager-version.sh
│   ├── read-manager-build-metadata.sh
│   └── lib/git-common.sh
├── ak3/                        # AnyKernel3 overlay only (not full template)
├── tests/                      # 20 bash suites (test-*.sh) + Python unit suite (test_marble.py)
├── pyproject.toml              # ruff + pytest config (no runtime dependencies)
├── release/                    # Runtime env files (generated; e.g. kernel-source.env)
└── docs/                       # Architecture, versions, matrices
```

### Why not “everything under `.github/`”?

Projects such as **WildKernels** put most automation in composite actions under `.github/actions` and often use Python for large device matrices. Marble deliberately keeps:

| Concern | Location | Benefit |
|---------|----------|---------|
| Orchestration | `.github/workflows/*.yml` | Thin, reviewable |
| Behavior | `scripts/marble.py` + thin `scripts/*.sh` | Runnable and unit-tested outside Actions |
| Product data | `config/*.json` / `marble.env` | Single source of truth |
| Regression | `tests/test-*.sh` | Fail fast in preflight / matrix setup |
| Flash overlay | `ak3/` | Small, intentional delta over pinned AnyKernel3 |

### Layer diagram

```text
┌─────────────────────────────────────────────────────────┐
│  Presentation: GitHub Actions UI (workflow_dispatch)    │
└────────────────────────────┬────────────────────────────┘
                             ▼
┌─────────────────────────────────────────────────────────┐
│  Orchestration: build-matrix.yml / preflight.yml        │
└────────────────────────────┬────────────────────────────┘
                             ▼
┌─────────────────────────────────────────────────────────┐
│  Implementation: build-core.yml (workflow_call)         │
└────────────────────────────┬────────────────────────────┘
                             ▼
┌─────────────────────────────────────────────────────────┐
│  Domain logic: scripts/marble.py + thin scripts/*.sh    │
└────────────────────────────┬────────────────────────────┘
                             ▼
┌─────────────────────────────────────────────────────────┐
│  Product data: config/*  ·  Flash skin: ak3/            │
└─────────────────────────────────────────────────────────┘
```

---

## 5. Workflow topology

### 5.1 Entry points

| Workflow | File | Trigger | Cost |
|----------|------|---------|------|
| **Build Marble Kernel** | `build-matrix.yml` | Manual `workflow_dispatch` | High (compiles) |
| **Marble Builder Preflight** | `preflight.yml` | `push` main, PR, manual | Low (static only) |
| **Reusable Marble Kernel Build** | `build-core.yml` | `workflow_call` only | High (implementation) |
| **Build Env Images** | `build-env-images.yml` | Weekly + manual | Low/Medium (optional GHCR builder image; Buildx GHA cache, `--provenance=false`, toolchain/ORAS `--build-arg`s from `config/marble.env`, `scripts/install-oras.sh`, `safe.directory /opt/marble-anykernel3`) |
| **Maintenance** | `maintenance.yml` | Cron `0 6 * * 0` + manual (`dry_run`, `prune_stale_tagged: false`, `tagged_retention_days: 90`) | Low (OCI index check before pruning untagged GHCR digests; Actions cache cleanup under `always() && !cancelled()`, ignoring `404` races) |

There is **no** separate single-build dispatch. One manager or many managers both go through the matrix workflow.

### 5.2 Job graph (`build-matrix.yml`)

```text
                ┌──────────────────────────────────────┐
                │                setup                 │
                │ policy + shared refs + susfs4ksu     │
                │ tarball + melt/los seed/fanout JSON  │
                └──────────┬────────────────┬──────────┘
                           ▼                ▼
                ┌──────────────────┐ ┌──────────────────┐
                │    seed-melt     │ │     seed-los     │  (cache_mode=seed)
                └────────┬─────────┘ └────────┬─────────┘
                         ▼                    ▼
                ┌──────────────────┐ ┌──────────────────┐
                │   fanout-melt    │ │    fanout-los    │  (restore-only,
                │ max-parallel: 16 │ │ max-parallel: 16 │   if has_fanout_*)
                └────────┬─────────┘ └────────┬─────────┘
                         └─────────┬──────────┘
                                   ▼
                ┌──────────────────────────────────────┐
                │               finalize               │  (if: always())
                │ download flash-* once + summary      │
                │ + batched actions/attest (37→1 VM)   │
                └──────────────────┬───────────────────┘
                                   ▼
                ┌──────────────────────────────────────┐
                │          release (optional)          │
                │ contents: write only · draft=true    │
                └──────────────────────────────────────┘
```

| Job | Runner | Role |
|-----|--------|------|
| `setup` | `ubuntu-24.04` | Fast policy subset + `resolve-shared-refs.sh` + `marble-susfs-bundle-r{run}` (`susfs4ksu-bundle.tar.gz`, 1-day retention) + `marble.py matrix` → exposes per-family `seed_melt_matrix`/`fanout_melt_matrix`/`seed_los_matrix`/`fanout_los_matrix`, `has_*`, `total_jobs`, `prefetched_refs_json`, and `susfs_bundle_artifact` |
| `seed-melt` / `seed-los` | Reusable `build-core` | Per-family seed jobs (first SUSFS-enabled manager if present, else `none`, else first manager) with `cache_mode=seed`; warms ccache + ThinLTO (including SUSFS-patched files when enabled); triggers isolated `save-cache` on `ghcr-oras` |
| `fanout-melt` / `fanout-los` | Reusable `build-core` | Remaining managers per family with `cache_mode=restore-only`, `fail-fast: false` (both check `needs.seed-*.result != 'skipped'`, `max-parallel: 16` on `fanout-los`) |
| `finalize` | `ubuntu-24.04` | Downloads `marble-flash-*-r{run}` once (`continue-on-error: true`), runs `generate-matrix-summary.sh` with `EXPECTED_JOBS` & `ALLOW_EMPTY=true`, guards summary upload with `has_summary == 'true'`, and runs batched `actions/attest` on `matrix-artifacts/*/*.zip` (37→1 VM) |
| `release` | `ubuntu-24.04` | Conditional draft release; `contents: write` only here |

**Concurrency group** (no cancel-in-progress):

```text
workflow + ref + toolchain + lto + enable_susfs + susfs_version + susfs_ref + source_ref
  + build_scope + enable_ccache + cache_backend + ccache_compress
  + create_draft_release + allow_in_tree_ksu_conflicts + source/manager flags
```

Parallel matrix builds of different managers share the group key only when those inputs match; same config re-runs wait rather than cancel each other.

### 5.3 User-facing inputs (`build-matrix.yml`)

| Input | Type | Default | Notes |
|-------|------|---------|-------|
| `build_source_melt` · `build_source_evolution_x` | boolean | all false | Select one or more kernel source presets |
| `build_source_lineageos_branch` | choice | `none` | LineageOS branch: `none` · `lineage-23.2` · `lineage-24.0` · `both` |
| `build_source_synkaeon_6_6` | choice | `none` | Synkaeon 6.6 version: `none` · `latest` (`6.6.166`) · `6.6.164` · `6.6.144` · `all` |
| `build_source_aosp_pablo_branch` | choice | `none` | aosp-pablo branch: `none` · `16` · `17` · `both` |
| `build_source_all` | boolean | false | Build all 7 source presets at once |
| `source_ref` | string | empty | Override preset branch/tag/commit |
| `build_none` … `build_finasu` | boolean | false | Select one or more root managers (`build_sukisu_nova`, `build_bakasu`, `build_finasu`) |
| `build_scope` | choice | `image-only` | `image-only` · `full` |
| `toolchain` | choice | **`auto`** | `auto` (preset recommended) · `android-r416183b` · `llvm-22.1.8` |
| `lto` | choice | `thin` | `none` · `thin` · `full` |
| `enable_ccache` | boolean | true | Object cache layer |
| `cache_backend` | choice | `ghcr-oras` | Cache backend: `ghcr-oras` (GHCR + ORAS `v1.5.0`) or `gha` fallback |
| `ccache_compress` | boolean | false | Enable `ENABLE_CCACHE_COMPRESS` (default `false` for speed) |
| `create_draft_release` | boolean | false | ZIP-only draft on full success |
| `allow_in_tree_ksu_conflicts` | boolean | false | Allow external managers on sources marked `in_tree_ksu` |
| `use_env_container` | boolean | false | Opt into pre-built GHCR `marble-env-*` containers via `fromJSON` `null` fallback |

Workflow uses **25/25** input slots — GitHub's hard maximum (`build_finasu`, `build_source_synkaeon_6_6`, `use_env_container`, and `allow_in_tree_ksu_conflicts` added on top of `cache_backend`, `ccache_compress`, and the 19 active Phase 2 inputs). Adding any further input requires consolidating existing ones. `scripts/build-kernel.sh` sets `CCACHE_SLOPPINESS=include_file_mtime,include_file_ctime,time_macros,file_macro` to prevent spurious `ctime` direct-mode rejections and logs `ccache --show-stats -v` to stdout (keeping `ccache-stats.txt` stable for `format_ccache_hits`).

Hardcoded on matrix → core for SUSFS kernel branch:

```text
susfs_kernel_branch: gki-android12-5.10
```

### 5.4 Permissions

| Job | Permissions |
|-----|-------------|
| Default / setup | `contents: read` |
| Build (`build-core` → `build`) | `contents: read`, `packages: read` only (step-scoped `GH_TOKEN`; no write/OIDC perms) |
| Save cache (`build-core` → `save-cache`) | `contents: read`, `packages: write` (isolated; `seed` + `ghcr-oras` only) |
| Finalize (`build-matrix` → `finalize`) | `contents: read`, `actions: read`, `id-token: write`, `attestations: write` (batched `37→1` VM) |
| Release | `actions: read`, `contents: write` |

Build jobs never get write access to the repo, GHCR, or OIDC attestation tokens. `ghcr-oras` cache pushes are isolated to `jobs.save-cache`, provenance attestation is batched in `finalize`, and only the optional `release` job can create tags/releases.

### 5.5 Preflight (`preflight.yml`)

Runs on push to `main`, pull requests, and manual dispatch:

1. `bash -n` syntax on scripts/tests + `python3 -m py_compile`
2. `shellcheck v0.12.0` (SHA-256 pinned, with documented exclusions)
3. `actionlint v1.7.12` (SHA-256 pinned)
4. Embedded Python syntax check (`ast.parse` on heredocs in `.github/workflows/*.yml`)
5. Full `tests/test-*.sh` bash suite + `tests/test_marble.py` Python unit suite
6. `git diff --check` whitespace

No kernel compile — intentionally cheap.

---

## 6. Matrix generation

**UI:** static checkboxes in `build-matrix.yml` (GitHub requires a fixed input schema).
**Logic:** `scripts/marble.py matrix` (called directly or via `scripts/generate-build-matrix.sh`) + `config/managers.json` + `config/kernel-sources.json`.

### Inputs consumed

```text
BUILD_SOURCE_ALL, BUILD_SOURCE_MELT, BUILD_SOURCE_LINEAGEOS_BRANCH,
BUILD_SOURCE_EVOLUTION_X, BUILD_SOURCE_SYNKAEON_6_6, BUILD_SOURCE_AOSP_PABLO_BRANCH,
BUILD_NONE, BUILD_KERNELSU, BUILD_KERNELSU_NEXT,
BUILD_SUKISU_NOVA, BUILD_BAKASU, BUILD_FINASU, ENABLE_SUSFS
```

### Behavior

1. Include only selected sources and managers with checkbox `true`.
2. **In-tree KSU guard & safe override:** if a source preset has `"in_tree_ksu": true` and `manager != "none"`, skip that pair and emit `::warning::` on stderr unless `ALLOW_IN_TREE_KSU_CONFLICTS=true` (`synkaeon-6.6` sets `"in_tree_ksu": true`, so all-sources × all-managers yields `37` entries; `42` with override). On override, `scripts/patch-manager.sh` moves any real `drivers/kernelsu` directory aside to `drivers/kernelsu.intree` (because `ln -sf` nests symlinks inside real directories) and asserts a valid symlink (`[[ -L ]]` + `Kconfig`) after manager setup.
3. **Per-source SUSFS branch:** each matrix row carries `susfs_kernel_branch` derived from `kernel_base` / optional preset override (`gki-android12-5.10` for 5.10 trees; `gki-android15-6.6` for `synkaeon-6.6`). `setup` emits `susfs_kernel_branches`, `resolve-shared-refs.sh` packs per-branch `susfs4ksu-bundle-<branch>.tar.gz` archives into the single `marble-susfs-bundle-r<N>` artifact, and `prefetched-refs.json` indexes them under `.susfs_by_branch[<branch>]` (keeping top-level `.susfs` for backward compatibility).
3. If `ENABLE_SUSFS=true` and a manager lacks `susfs_ref` (`none`, `kernelsu`), emit `::warning::` on stderr and route that row to `enable_susfs: "false"` (direct `validate-inputs` still strictly rejects `none`/`kernelsu` + SUSFS).
4. Label becomes `<source>-<manager>` or `<source>-<manager>-susfs` when SUSFS applies.
5. **Per-family seed-and-fan-out split:** per `kernel_source`, the first SUSFS-enabled row (if any) gets `cache_mode: "seed"` so SUSFS-patched core files warm ccache/ThinLTO for the rest of the fanout; otherwise `none` (if selected) else the first selected manager seeds. Remaining managers get `cache_mode: "restore-only"`. Rows are also partitioned into `melt` and `los` lanes.
6. `marble.py matrix` emits `total_jobs` (alongside `matrix`, `seed_matrix`, `fanout_matrix`, `has_fanout`, per-family matrices, `has_*`, `has_susfs`, and `unique_managers`) to `GITHUB_OUTPUT` (supports `--print-seed` / `--print-fanout` flags); `build-matrix.yml`'s `setup` job forwards only per-family matrices, `has_*`, `total_jobs`, `prefetched_refs_json`, and `susfs_bundle_artifact`.
7. Empty source or manager selection → **error**.

### Row → `build-core` mapping

| Shared across matrix | Per row |
|----------------------|---------|
| `source_ref` | `kernel_source` |
| `toolchain`, `lto`, `build_scope` | `manager`, `enable_susfs` |
| SUSFS version / kernel branch / custom ref | `label` (`artifact_label`) |
| `enable_ccache` | `cache_mode` (`seed` \| `restore-only`) |

Child builds set:

- `run_policy_tests: false` — suite already ran in setup/preflight  
- `publish_step_summary: false` — only aggregate publishes the human-facing combined summary  

Strategy: `fail-fast: false` so one manager failure does not cancel siblings.

---

## 7. Kernel source architecture

### 7.1 Presets (`config/kernel-sources.json`)

| ID | Display | Repo | Default ref | Kernel version | Defconfig mode | ROM family |
|----|---------|------|-------------|----------------|----------------|------------|
| `melt` | Melt | `mohdakil2426/android_kernel_xiaomi_marble` | `melt-rebase` | 5.10.266 | `single` → `marble_defconfig` | HyperOS |
| `lineageos-23.2` | LineageOS (23.2) | `LineageOS/android_kernel_xiaomi_sm8450` | `lineage-23.2` | 5.10.269 | `gki_fragments` | LOS |
| `lineageos-24.0` | LineageOS (24.0) | `LineageOS/android_kernel_xiaomi_sm8450` | `lineage-24.0` | 5.10.276 | `gki_fragments` | LOS |
| `evolution-x` | Evolution-X | `Evolution-X-Devices/kernel_xiaomi_sm8450` | `cnb` | 5.10.269 | `gki_fragments` | LOS |
| `synkaeon-6.6` | Synkaeon (6.6) | `Synkaeon-Devices/kernel_xiaomi_sm8450` | `cnb-6.6` | 6.6.166 (`android15-6.6`) | `gki_fragments` (`waipio_perf.config`, `in_tree_ksu: true`) | LOS (Synkaeon / Evo X 6.6) |
| `aosp-pablo-16` | aosp-pablo (16) | `aosp-pablo/android_kernel_xiaomi_sm8450` | `16` | 5.10.260 | `gki_fragments` | LOS |
| `aosp-pablo-17` | aosp-pablo (17) | `aosp-pablo/android_kernel_xiaomi_sm8450` | `17` | 5.10.269 | `gki_fragments` | LOS |

Kernel versions were read from each branch HEAD's top-level `Makefile` (verified 2026-12-29; `EXTRAVERSION` empty). Branch tips are mutable and exact commits are recorded per build in `build-info`.

LOS presets recommend **`llvm-22.1.8`** (armv9 march flags rejected by Android clang-12 / `clang-r416183b`).

### 7.1.1 Source-local patches (optional, removable)

Some presets may declare `source_patches` in `kernel-sources.json`:

```json
"source_patches": {
  "enabled": true,
  "dir": "patches/kernel-sources/<preset>/shared",
  "match_refs": ["main"]
}
```

| Rule | Behavior |
|------|----------|
| Scope | **Only** that preset + refs in `match_refs` |
| When | After kernel checkout, **before** manager / SUSFS (`scripts/apply-kernel-source-patches.sh`) |
| Storage | Builder repo under `patches/kernel-sources/<preset>/…` — **not** pushed to the kernel upstream |
| Failure | `patch` reject → hard fail (forces remove/update when upstream already fixed) |
| Other presets | No-op |

**Current:** none — no active preset declares `source_patches` (the mechanism remains supported and tested via synthetic fixtures).

### 7.2 Defconfig modes

**`single` (Melt):**

```text
make O=out ARCH=arm64 LLVM=1 LLVM_IAS=1 CC=… marble_defconfig
```

**`gki_fragments` (LOS family)** — same chain as Lineage device trees:

```text
gki_defconfig
  + arch/arm64/configs/vendor/waipio_GKI.config
  + arch/arm64/configs/vendor/xiaomi_GKI.config
  + arch/arm64/configs/vendor/marble_GKI.config
  + arch/arm64/configs/vendor/debugfs.config
```

Merged via `scripts/kconfig/merge_config.sh -O out -m out/.config <fragments…>`, then LTO/KSU flags and `olddefconfig`.

### 7.3 Resolution (`scripts/resolve-kernel-source.sh`)

Produces env exports and `release/kernel-source.env` including:

| Variable | Purpose |
|----------|---------|
| `SOURCE_REPO`, `SOURCE_REF` | Checkout target |
| `KERNEL_SOURCE`, display/author | Identity |
| `SUPPORTED_ROM_LABEL`, `ROM_FAMILY`, `ROM_SUPPORT` | Packaging + messaging |
| `DEFCONFIG_MODE` | `single` or `gki_fragments` |
| `DEFCONFIG` / `BASE_DEFCONFIG` / `CONFIG_FRAGMENTS` | Config construction |

Optional workflow `source_ref` overrides the preset default branch/tag/commit.

### 7.4 ROM compatibility (product truth)

| Preset family | Supported ROM messaging |
|---------------|-------------------------|
| Melt | Stock HyperOS-oriented |
| LOS family | LineageOS-based custom ROMs only |

ZIP names (locked multi-kernel format):

```text
AK3_marble_<FAMILY>_<source>[_<androidBase>-<sublevel>]_<manager>[-version][-codeN][_susfs-vX.Y.Z]_rN.zip
```

`FAMILY` is `MELT` or `LOS`. Draft tags: `marble-<source(s)>-r<run>` (multi-source slugs joined with `-`).

---

## 8. Build-core pipeline (detailed)

Each matrix entry runs **one** `build-core` job (`timeout-minutes: 120`, `ubuntu-24.04`) with **~13 consolidated steps** (`cache_backend`, `ccache_compress`, `prefetched_refs_json`, and `susfs_bundle_artifact` inputs).

### Stage A — Bootstrap & `Prepare build environment`

| Step | Action |
|------|--------|
| Checkout + resolve + validate | Builder checkout (`persist-credentials: false`), `resolve-kernel-source.sh`, `resolve-toolchain.sh`, `validate-inputs.sh`, optional `run_policy_tests` |
| Checkout kernel + patches | Into `kernel-source/` via resilient `git fetch --no-tags --prune --no-recurse-submodules --depth=1` (`GIT_TERMINAL_PROMPT=0`, `GIT_HTTP_LOW_SPEED_LIMIT=1000`, `GIT_HTTP_LOW_SPEED_TIME=60`, `timeout 300`, 3× retry with backoff), then `apply-kernel-source-patches.sh` |
| `Prepare build environment` | Parallel prep: disk guard (`< 35 GiB`), 16 GiB `/swapfile` (if `lto != none`), apt deps, and toolchain fetch (slim `kernel.org` LLVM `22.1.8` fetched directly without cold cache save race; pinned `clang-r416183b` sparse checkout) |
| `Restore AnyKernel3 cache` | `actions/cache@v6.1.0` cache for pinned `ANYKERNEL3_REF` (also baked in `docker/Dockerfile.marble-env`) |

### Stage B — Toolchain

| `toolchain` input | Fetch strategy | Integrity |
|-------------------|----------------|-----------|
| `android-r416183b` | Partial clone + sparse checkout of `clang-r416183b` from AOSP prebuilts (cached) | Commit must equal `6e3223f…` in `marble.env` |
| `llvm-22.1.8` | Slim `kernel.org` PGO tarball (`77.5 MiB`) fetched directly inside `Prepare build environment` | SHA-256 `8d5d1e52…` |

Then **Select active toolchain** exports `ANDROID_CLANG_BIN`, `ACTIVE_TOOLCHAIN_ID`, `ACTIVE_TOOLCHAIN_VERSION`, `ACTIVE_TOOLCHAIN_COMMIT`, and `ACTIVE_TOOLCHAIN_DIGEST` into `GITHUB_ENV`.

### Stage C — Identity and caches

1. **`resolve-refs.sh`** — exact manager + SUSFS commits, tags, URLs → `release/resolved-refs.env`.  
2. **Generate cache keys** (when ccache enabled and/or `lto=thin`) — see [§11](#11-caching-architecture).  
3. Restore ccache directory if enabled.  
4. Restore ThinLTO cache if `lto=thin`.

### Stage D — Integrate (workspace only)

| Script | Role |
|--------|------|
| `patch-manager.sh` | Download manager `kernel/setup.sh` at pinned commit; run against `kernel-source/` (no-op for `none`; bypasses `SukiSU-Nova` `main`'s diverged Forgejo `setup.sh` by cloning directly from GitHub, and verifies `HEAD` for all managers) |
| `read-manager-version.sh` | Optional numeric version from manager Makefile / `kernel/Kbuild` (handles `BakaSU` `30000 + commits + 700` and `FinaSU` `30000 + commits`) |
| `apply-susfs.sh` | Clone simonpunk SUSFS pin; apply GKI patch + rsync fs/include; require manager Kconfig `KSU_SUSFS` |

Patches never land on the remote kernel or manager repos — only on the ephemeral runner tree.

### Stage E — Compile and package

**`build-kernel.sh`:**

1. Defconfig mode `single` or `gki_fragments`.  
2. Force `CONFIG_KSU` / `CONFIG_KSU_SUSFS` when required (for `BakaSU`, explicitly disables `KSU_TRACEPOINT_HOOK` / `KSU_MANUAL_HOOK` because `KSU_SUSFS` sits inside a mutually exclusive `choice` block on `main`).
3. Apply **LTO** (`none` / `thin` / `full`) via `scripts/config`.  
4. `olddefconfig`; assert final `.config` has required symbols.  
5. `JOBS` defaults to `$(nproc)` (all **4 vCPUs** on live `ubuntu-24.04` runners); optional `JOBS_CAP` env override.
6. Thin LTO: `ld.lld` wrapper with `--thinlto-jobs=2`, `--thinlto-cache-dir`, and `--thinlto-cache-policy=cache_size_bytes=2g:cache_size_files=100000`, passed on the `make` command line via `LD="${wrapper}"` so Linux 5.10 does not override it under `LLVM=1` (`HOSTLD` untouched).
7. `make Image` (and `modules` + `dtbs` if `build_scope=full`).  
8. Sanity: `Image` exists and size ≥ 5 000 000 bytes; copy to `release/`.

Then:

| Script | Role |
|--------|------|
| `read-manager-build-metadata.sh` | Parse compile log for manager version fields |
| `package-anykernel.sh` | Pin AnyKernel3, overlay `ak3/`, embed `Image`, name ZIP |
| write `build-info.txt` / JSON | Provenance + live `Telemetry:` log line (`jobs`, `peak_rss_mb`, `thinlto_files`, `thinlto_bytes`, `ccache_size`) |
| `audit-flashable-zip.sh` | Structural checks |
| `generate-build-summary.sh` | Per-build summary (step summary only if allowed) |

### Stage F — Publish & isolated `save-cache`

1. Upload artifact `marble-flash-<label>-<scope>-r<run>` (zip, sha256, metadata, summary, audit, ccache stats) from `build`.
2. **No `jobs.attest` in `build-core.yml`** — attestation runs once in `build-matrix.yml`'s batched `finalize` job (`37→1` VM).
3. On `cache_mode=seed && cache_backend == 'ghcr-oras'`, isolated **`jobs.save-cache`** (`packages: write`) pushes cache archives via `oci-cache.sh` (ORAS `v1.5.0`). On `gha` fallback, `seed` jobs save ccache / ThinLTO on exact miss even on failure (`!cancelled()`); `restore-only` fanout jobs never save.

### Timeline

```text
Timeline (single build-core job)
─────────────────────────────────────────────────────────────
0%   checkout + resolve + validate
10%  kernel checkout + disk/swap + deps
25%  toolchain restore/fetch
35%  refs + cache restore
45%  manager + SUSFS
50–90% compile (dominant wall time)
92%  package + audit
95%  upload + isolated attest
98%  cache save
100% done
```

---

## 9. Manager and SUSFS architecture

### 9.1 Allowlist (`config/managers.json`)

Enforced by **`validate-inputs.sh`** and tests. No arbitrary custom manager repositories.

| Manager | Non-SUSFS | SUSFS |
|---------|-----------|--------|
| `none` | Baseline no-root | **Blocked** |
| `kernelsu` | `tiann/KernelSU@main` | **Blocked** (no official path) |
| `kernelsu-next` | `KernelSU-Next/…@dev` | **`pershoot/KernelSU-Next@dev-susfs` only** |
| `sukisu-nova` | `SukiSU-Nova/SukiSU-Nova@main` | `@builtin` *(formerly SukiSU Ultra; do not use `builtin-new`)* |
| `bakasu` | `Baka-SU/BakaSU@main` | `@main` *(formerly ReSukiSU; built-in SUSFS & UI)* |
| `finasu` | `LyraVoid/FinaSU@master` | `@master` *(v2.2.2; FolkZygisk, Sui & SUSFS; Tracepoint default)* |

### 9.2 Manager apply path

```text
resolve-refs.sh
  → manager_repo, manager_commit, manager_setup_path
patch-manager.sh
  → curl raw.githubusercontent.com/{repo}/{commit}/{setup_path}
  → bash setup.sh {commit}   # inside kernel-source/
```

For `SukiSU-Nova/SukiSU-Nova` on `main`, upstream `kernel/setup.sh` clones from a diverged Forgejo server (`git.nya.shirkneko.top:20003/shirkneko/SukiSU`) and swallows checkout failures; `scripts/patch-manager.sh` bypasses `setup.sh` for that ref by cloning directly from GitHub at the resolved commit. Across all managers, `patch-manager.sh` verifies that the resulting `HEAD` matches the resolved commit.

### 9.3 SUSFS

| Concern | Detail |
|---------|--------|
| Kernel branch | Always `gki-android12-5.10` in matrix → core |
| Pins | `config/susfs-refs.json`: `v2.4.0` → `6f9968f2…` (recommended), legacy `v2.2.0` → `4003ecf2…`, `v2.1.0` → `86114db0…`; `latest` tracks `gki-android12-5.10` HEAD (`22cb310d…` as of 2026-12-29) |
| Upstream | `https://gitlab.com/simonpunk/susfs4ksu.git` |
| Kernel apply | Patch `50_add_susfs_in_gki-android12-5.10.patch` + rsync `fs/` + `include/` |
| Manager side | Require `config KSU_SUSFS` in manager Kconfig (no fragile generic double-patch for official paths). All four SUSFS managers (`kernelsu-next` via `pershoot@dev-susfs`, `sukisu-nova@builtin`, `bakasu@main`, `finasu@master`) enable `KSU_SUSFS_PRIORITY_UID_FILTER` (`default y`), making `v2.2.0`/`v2.1.0` incompatible with latest upstream refs. |
| Final config | Must have `CONFIG_KSU_SUSFS=y` when enabled |

`custom` SUSFS version uses operator-supplied `susfs_ref` (and optional expected version checks).

---

## 10. LTO architecture

| Mode | Config intent | Free-runner notes |
|------|---------------|-------------------|
| `none` | LTO disabled (`LTO_NONE` / clear clang LTO) | Fastest link; no LTO swap required |
| `thin` | **Default** — `LTO_CLANG` + `LTO_CLANG_THIN` | Swap 16 GiB; thinlto-jobs=2; ThinLTO Actions cache |
| `full` | `LTO_CLANG` + `LTO_CLANG_FULL` | Optional; memory-heavy; warning emitted |

### Application order (inside `build-kernel.sh`)

```text
defconfig / merge fragments
  → enable KSU / KSU_SUSFS if needed
  → scripts/config LTO flags for selected mode
  → olddefconfig
  → assert CONFIG_KSU / CONFIG_KSU_SUSFS
  → optional ThinLTO ld.lld wrapper
  → make -j$JOBS Image …
```

### Free-runner hardening

| Control | When | Value |
|---------|------|-------|
| Swap | `lto != none` | 16 GiB |
| `JOBS` | all presets | `$(nproc)` (4 on live runners; optional `JOBS_CAP`) |
| ThinLTO jobs | `lto=thin` | **2** (via make-line `LD=` wrapper) |
| ThinLTO cache dir | `lto=thin` | `~/.cache/thinlto` |

**Melt:** LTO follows the workflow input (default thin); never permanently forced off.  
**LOS:** Prefer `thin` + `llvm-22.1.8` on free GitHub-hosted runners.

Historical note: permanent “force LTO off” for Melt was intentionally **removed**. Selectable LTO + swap + caps is the supported model.

---

## 11. Caching architecture

```text
┌────────────────────┐     ┌────────────────────┐
│ Toolchain / AK3    │     │ Object ccache      │
│ clang-r416183b /   │     │ ~/.ccache          │
│ AnyKernel3 cache   │     │ 4G / 6G, content   │
└────────────────────┘     │ check, v5 keys     │
                           └────────────────────┘
┌────────────────────┐
│ ThinLTO cache      │  only when lto=thin
│ ~/.cache/thinlto   │  separate Actions key
└────────────────────┘
```

### 11.1 Backends & toolchain/template caches

- **Default backend (`ghcr-oras`):** `GHCR + ORAS v1.5.0` (`marble-cache` package, installed via `scripts/install-oras.sh`, tags generated via `oci-cache.sh tag`, single `oras login` + `SKIP_LOGIN="true"` + `EXIT` trap logout, exact-hit skip before `pack`, pushed via isolated `jobs.save-cache` with `continue-on-error: true`, pulled read-only via `packages: read` in `jobs.build`). One-time GitHub UI step after first push: set **Packages → `marble-cache` → Visibility → Public**.
- **Fallback backend (`gha`):** standard `actions/cache/restore` + `actions/cache/save` (`v6.1.0`).
- **AnyKernel3:** cached via `Restore AnyKernel3 cache` (`actions/cache@v6.1.0`) and baked into `docker/Dockerfile.marble-env` via `ANYKERNEL3_REF` (`safe.directory /opt/marble-anykernel3`).
- **Toolchain fetch:** Android clang uses cached sparse checkout (`marble-builder-clang-v3-…-clang-r416183b-6e3223f`); slim `kernel.org` LLVM `22.1.8` (`77.5 MiB`) is fetched directly inside `Prepare build environment` without a cold cache save race.
- **Cleanup:** `.github/workflows/maintenance.yml` (cron `0 6 * * 0` + manual `dry_run`, `prune_stale_tagged: false`, `tagged_retention_days: 90`) checks OCI index references before deleting untagged GHCR digests and prunes stale `actions/cache` entries (`always() && !cancelled()`, ignoring `404` races).

### 11.2 Ccache (object)

| Setting | Value |
|---------|--------|
| Size | **4 GiB** (Android clang) · **6 GiB** (LLVM 22) + `ccache -c` cleanup |
| Compiler check | `CCACHE_COMPILERCHECK=content` |
| Compression | `ENABLE_CCACHE_COMPRESS="${ENABLE_CCACHE_COMPRESS:-false}"` with `unset CCACHE_COMPRESS` (opt-in via `ccache_compress`; `compression_level=1` when enabled) |
| Key prefix | `marble-builder-ccache-v5-…` |

**Exact key hierarchy** (most specific first for restore-keys fallback):

```text
key =
  marble-builder-ccache-v5-{os}-{arch}-{toolchain}-lto{mode}
    -{source_repo_slug}-{defconfig_hash}
    -{source_commit}
    -{manager}
    -{manager_commit}-{susfs_commit}-{build_scope}-{config_hash}

restore-keys (prefix match, broadest last):
  manager_prefix-
  source_prefix-
  repo_prefix-
  base-
```

`defconfig_hash` hashes only the active preset's config fields (excluding `display`, `notes`, `rom_support`, `author`, `default_ref`, `repo`, `in_tree_ksu`) plus its target `source_patches` directory. `manager_hash` hashes only the active manager entry (excluding `display`, `notes`, `status`). `config_hash` combines `scripts/build-kernel.sh`, `config/marble.env`, `scripts/resolve-kernel-source.sh`, `scripts/apply-kernel-source-patches.sh`, the active target `source_patches` files, `defconfig_hash`, and `manager_hash` — preventing unrelated preset/doc edits from busting cache keys.

### 11.3 ThinLTO cache

```text
thinlto_prefix (restore-keys) =
  marble-builder-thinlto-v2-{os}-{arch}-{toolchain}-{source_repo_slug}-{defconfig_hash}-lto{mode}

thinlto_key =
  {thinlto_prefix}-{source_commit}-{manager}-{manager_commit}-{susfs_commit}-{build_scope}
```

Path restored/saved: `/home/runner/.cache/thinlto`.

### 11.4 Save policy

GitHub Actions **exact keys are immutable**, and parallel matrix jobs racing on the same key can overwrite or miss each other. Marble uses **seed-and-fan-out**:

- **`seed` jobs** (one per source) save object caches (ccache / ThinLTO) when:
  `always() && !cancelled() && cache-hit != 'true'`.
  Partial compiles that fail late still warm the next run; manual cancel or exact hit skips save.
- **`restore-only` fanout jobs** restore the warmed caches and never save.

**Product artifacts** (ZIP upload, attestation, draft release) remain **success-only**.

Bump the **version prefix** (`v5`, `v2`, …) when key semantics change so stale buckets do not poison builds.

### 11.5 Comparison note

WildKernels often uses composite actions + separate LTO cache buckets and multi-device matrices. Marble’s stack is intentionally smaller but includes the same *ideas*: multi-prefix restore, ThinLTO cache, swap, and disk free.

---

## 12. Packaging and artifacts

### 12.1 AnyKernel3

1. Restore cached AnyKernel3 (or bake via `ANYKERNEL3_REF` in `docker/Dockerfile.marble-env`), falling back to cloning pinned `ANYKERNEL3_REF` (`dca9dc37…`).
2. Overlay project files from `ak3/` only (`rsync -a` — **no** `--delete` of upstream template).  
3. Generate **text-only** dynamic `banner` (Family/Source/Manager/SUSFS/LTO/Run — no ASCII art).  
4. Place `Image` at zip root.  
5. Zip with high compression; write `.sha256`.

### 12.2 ZIP naming

```text
AK3_marble_<FAMILY>_<source>[_<androidBase>-<sublevel>]_<manager>[-version][-codeN][_susfs-vX.Y.Z]_rN.zip
```

| Token | Values |
|-------|--------|
| `FAMILY` | `MELT` (`melt`) · `LOS` (lineageos-23.2 / lineageos-24.0 / evolution-x / synkaeon-6.6 / aosp-pablo-16 / aosp-pablo-17) |
| `androidBase-sublevel` | `<androidBase>-<sublevel>` derived from `kernel_base` + `${KERNEL_DIR}/Makefile` (e.g. `android12-5.10-269`, `android15-6.6-166`; `KERNEL_BASE`/`KERNEL_VERSION` env overrides; omitted if unavailable) |
| `manager` | `noroot` · `kernelsu` · `ksunext` · `sukisu-nova` · `bakasu` · `finasu` |
| SUSFS off | omit segment |
| LTO | **not** in zip name (banner + build-info) |

Examples:

```text
AK3_marble_MELT_melt_android12-5.10-266_ksunext-v3.2.0-code33203_susfs-v2.4.0_r121.zip
AK3_marble_LOS_lineageos-23.2_android12-5.10-269_ksunext-v3.2.0-code33203_susfs-v2.4.0_r121.zip
AK3_marble_LOS_lineageos-24.0_android12-5.10-276_ksunext-v3.2.0-code33203_susfs-v2.4.0_r121.zip
AK3_marble_LOS_synkaeon-6.6_android15-6.6-166_noroot_r124.zip
AK3_marble_MELT_melt_android12-5.10-266_noroot_r124.zip
```

### 12.3 Artifact contents

```text
marble-flash-<label>-<scope>-r<run>/
├── *.zip
├── *.zip.sha256
├── build-info.txt
├── build-info.json
├── summary.md
├── zip-audit.txt
├── ccache-stats.txt
└── zip-name.env
```

| Property | Value |
|----------|--------|
| Retention | 30 days |
| Compression | level 0 (ZIPs already compressed) |
| Missing files | `if-no-files-found: error` |

### 12.4 Draft release

When `create_draft_release=true` **and** build + aggregate both succeed:

1. Download all flash artifacts for the run.  
2. `prepare-promoted-release.sh` verifies structure + checksums; writes `release-assets.txt`.  
3. Regenerates matrix summary, then **strips the CI-only Cache section** → `matrix-summary-release.md`.  
4. `gh release create` **draft** with **only clean ZIPs** (checksums not attached as release assets).  
5. Tag: `marble-<source(s)>-r<run_number>` (shortened to `marble-all-r<run_number>` for all 7 presets, or `marble-multi-Nsrc-r<run_number>` for >2 sources).
6. Title: `Marble Kernel · <Display> · rN`.  
7. Notes: **`matrix-summary-release.md`** (no Cache / ccache-stats block).  
8. Target: workflow SHA; fail if tag/release already exists.

No GitHub Environment deployment approval gate.

### 12.5 Summaries

| Document | Where | Cache section? |
|----------|--------|----------------|
| Per-build `summary.md` | Flash artifact | **Yes** — Actions hits + full `ccache -s` text |
| `matrix-summary.md` | CI artifact / step summary | **Yes** — per-manager hits, `Jobs` / `Peak RSS` / `ThinLTO size` telemetry columns, and folded `<details><summary><b>ccache -s details (N builds)</b></summary>` |
| `matrix-summary-release.md` | Draft release notes only | **No** (stripped) |

Kernel Source row links the preset id in parentheses to `https://github.com/<source_repo>`. Credits use dynamic author/repo (never hardcoded maintainers).

For multi-source runs, `scripts/marble.py matrix-summary` groups `reproduce` YAML and counts by `(kernel_source, source_commit, toolchain, lto, susfs_commit)`, while deduplicating source configuration cards by the 4-tuple `(kernel_source, source_commit, toolchain, lto)` with a combined `SUSFS` summary (e.g. `` `v2.4.0` (3 builds) · Disabled (2 builds) ``). Builds with `manager == "none"` render `—` for version. Single-group runs keep the single-source layout; multi-group runs add a `Source` column and emit every unique source's ROM support label, repo/ref/commit, toolchain, LTO, defconfig, and reproduce YAML without attributing everything to the first artifact.

---

## 13. Metadata and provenance

| File | Role |
|------|------|
| `release/resolved-refs.env` | Source-safe shell vars (manager/SUSFS commits, tags, version code) |
| `release/kernel-source.env` | Resolved preset outputs + `PACKAGE_FAMILY` |
| `build-info.txt` | Human-readable key=value for artifacts |
| `build-info.json` | Structured metadata for tooling |
| `summary.md` | Human CI/artifact summary (includes CI Cache section) |
| `zip-audit.txt` | Structural audit of flash ZIP |
| `ccache-stats.txt` | Raw `ccache -s` (also embedded in summary Cache section) |

### Notable `build-info` fields

```text
source.{preset,display,author,kernel_base,repo,ref,commit,rom_family,rom_support,supported_rom_label,defconfig_mode,defconfig,base_defconfig,config_fragments[]}
compiler.{android_clang_version,android_clang_commit,toolchain_digest}
runner.{nproc,mem_total_gib,swap_gib,disk_available_before_build_gib,jobs_used,peak_rss_mb}
cache.{backend,restore_tier,ccache_key,ccache_hit,thinlto_cache_key,thinlto_cache_hit,thinlto_cache_files,thinlto_cache_bytes}
build.{lto,toolchain,package_family,quality_channel,quality_label,scope}
manager.{name,repo,ref,commit,tag,version_code,version_method,setup_path,build.*}
artifact.{zip_name,zip_sha256,zip_size_bytes,anykernel3_commit}
workflow.{run,runner_image_os,runner_image_version}
```

**Manager version (Wild-style):** after apply, `read-manager-version.sh` computes  
`code = git rev-list --count + BASE` (KSUN/SukiSU-Nova family BASE 10200/30000; KernelSU and FinaSU 30000; `BakaSU` formula moved to `kernel/Kbuild`: `30000 + commits + 700`), injects `DKSU_VERSION`/`KSU_VERSION` when present, seeds `manager_build_version_code`. Fallback: Makefile literal. `read-manager-build-metadata.sh` parses `-- SukiSU-Nova version: <num> [v<tag>-<sha8>@<branch>]`, `FinaSU` (`-- KernelSU version:`, `-- KernelSU version full:`, `-- KernelSU Manager signature size/hash:`), and `BakaSU` log lines (`-- BakaSU version code:`, `-- BakaSU version name:`, `-- Supported Managers: KernelSU Official, KOWSU, BakaSU `, `-- Custom KernelSU Manager signature size/hash:`, no `-- BakaSU tag:`), and `metadata.py` strips any trailing `-dirty` suffix from `manager_build_version_name`.

Shared summary helpers (`strip_cache_section`, `emit_cache_section`, `format_byte_size`, `format_kernel_base`, `read_artifact_info`) live in `scripts/marble_lib/common.py`. Shared git/retry/ref-validation helpers live in `scripts/lib/git-common.sh`.

---

## 14. Testing and quality gates

| Gate | What runs |
|------|-----------|
| **preflight.yml** | Full `tests/test-*.sh`, `tests/test_marble.py`, `marble.py check-docs`, `shellcheck v0.12.0`, `actionlint v1.7.12`, `bash -n`, whitespace |
| **matrix setup** | Fast subset: workflow-policy, lto-policy, manager-policy, matrix-generator, susfs-presets |
| **build-core** | Runtime `validate-inputs` + zip audit; full tests only if `run_policy_tests=true` |

Python lint/test settings live in `pyproject.toml` (`ruff` targeting `py310`, `line-length = 120`, rules `E,F,I,UP,B`; `pytest` `testpaths = ["tests"]`). `tests/test_marble.py` uses pure stdlib `unittest` so it runs with zero external dependencies and under `pytest`.

### Test inventory (representative)

| Test | Guards |
|------|--------|
| `test-kernel-sources.sh` | Preset resolution, defconfig modes |
| `test-lto-policy.sh` | LTO validation / workflow defaults |
| `test-workflow-policy.sh` | Pins, swap, caches, matrix wiring |
| `test-manager-policy.sh` | Allowlist + SUSFS matrix rules |
| `test-matrix-generator.sh` | Checkbox → JSON include rows |
| `test-susfs-presets.sh` | Version pins |
| `test-package-naming.sh` | ZIP name rules |
| `test-promote-release.sh` | Draft release prep invariants |
| `test-build-info-json.sh` / summary tests | Metadata shape |

Policy tests run with related env vars **unset** so ambient CI env cannot fake pass.

---

## 15. Security and trust boundaries

| Boundary | Policy |
|----------|--------|
| Manager source | Official allowlist only (+ documented `pershoot` SUSFS exception for KSUNext) |
| Kernel source | Operator-selected preset or override ref; still remote GitHub |
| Secrets | Default `GITHUB_TOKEN`; `jobs.build` restricted to `contents: read` + `packages: read`; `jobs.save-cache` isolated to `packages: write` |
| Supply chain | Actions pinned by commit SHA; Dependabot for actions + Docker; batched `actions/attest` in `finalize` (`37→1` VM) |
| Toolchains | Commit pin (Android clang) or SHA-256 (LLVM tarball) |
| Patches | Exist only on ephemeral runners |
| Release write | Isolated to optional release job |

---

## 16. Failure modes (operator map)

| Symptom | Likely stage | Hint |
|---------|--------------|------|
| Matrix setup fails tests | setup | Policy regression or broken workflow pin |
| “No managers selected” | setup | Enable at least one `build_*` checkbox |
| SUSFS + kernelsu / none rejected | validate | Use ksunext / sukisu-nova / bakasu / finasu |
| armv9 / clang-12 errors | compile LOS | Use `toolchain=llvm-22.1.8` |
| Exit 137 / OOM | link LTO | Prefer `lto=thin`, ensure swap path, avoid `full` on free runners |
| Exit 143 runner shutdown | free tier load | Avoid many heavy parallel LOS jobs |
| Missing config fragment | defconfig | Wrong tree/ref for LOS fragments |
| `CONFIG_KSU` / `CONFIG_KSU_SUSFS` not y | after olddefconfig | Manager/SUSFS integration failed |
| Aggregate fails “no artifacts” | post-build | All build jobs failed before upload |
| Release skipped | end | Checkbox off or build/summary not both success |
| “Release/tag already exists” | release | Bump run or delete conflicting draft tag carefully |

---

## 17. Script catalog

| Script | Phase | Responsibility |
|--------|-------|----------------|
| `marble.py` | Core CLI | Single-source-of-truth stdlib CLI: `resolve-source`, `resolve-toolchain`, `validate-inputs`, `matrix`, `parse-manager-log`, `package-name`, `banner`, `audit-zip`, `write-build-info`, `matrix-summary`, `check-docs` |
| `resolve-kernel-source.sh` | Bootstrap | Wrapper delegating to `marble.py resolve-source` |
| `validate-inputs.sh` | Bootstrap | Reject illegal manager/SUSFS/LTO/source combos |
| `generate-build-matrix.sh` | Matrix setup | Checkboxes → JSON strategy matrix |
| `resolve-refs.sh` | Identity | Pin manager + SUSFS to exact commits (or consume `prefetched_refs_json`) |
| `resolve-shared-refs.sh` | Setup | Prefetch shared manager/SUSFS refs once and produce `susfs4ksu-bundle.tar.gz` |
| `install-oras.sh` | Cache | Idempotent pinned ORAS installer (used by `build-core.yml` and `Dockerfile.marble-env`) |
| `oci-cache.sh` | Cache | GHCR ORAS cache helper: `tag`, `pack`, `restore`, `save` (supports `SKIP_LOGIN=true`, atomic swaps, retries) |
| `apply-kernel-source-patches.sh` | Integrate | Optional preset/ref-gated source overlays (no-op when none declared) |
| `patch-manager.sh` | Integrate | Run allowlisted manager `setup.sh` |
| `apply-susfs.sh` | Integrate | Kernel SUSFS patch + manager Kconfig gate |
| `build-kernel.sh` | Compile | Defconfig, LTO, make, Image validation |
| `read-manager-version.sh` | Metadata | Makefile version (optional) |
| `read-manager-build-metadata.sh` | Metadata | Log-derived manager version fields |
| `package-anykernel.sh` | Package | Pin AK3, overlay, ZIP + sha256 |
| `write-build-info-json.sh` | Metadata | Structured build-info |
| `audit-flashable-zip.sh` | Package | Structural ZIP audit |
| `generate-build-summary.sh` | Summary | Per-job summary.md |
| `generate-matrix-summary.sh` | Aggregate | Combined multi-manager summary |
| `prepare-promoted-release.sh` | Release | Verify artifacts; list ZIP-only assets |
| `lib/git-common.sh` | Shared | Git ref validation, retry (skips permanent 404/422), deterministic commit/tag resolution, SUSFS checkout |

---

## 18. Extensibility guide

### Add a kernel preset

1. Add entry to `config/kernel-sources.json` (repo, ref, defconfig mode, ROM label, notes).  
2. Add a `build_source_*` checkbox (or branch-selector choice like `build_source_aosp_pablo_branch`) to `build-matrix.yml` + generator env wiring.
3. Extend `tests/test-kernel-sources.sh` + workflow policy options list.  
4. Document ROM family and recommended toolchain in README / versions.md.  
5. Smoke CI with `image-only` + appropriate toolchain/LTO.

### Add a manager (rare; policy-heavy)

1. Official repo + stable `kernel/setup.sh` path.  
2. Update `managers.json`, validate-inputs, matrix generator checkboxes, tests, README matrix.  
3. Decide SUSFS story (`susfs_ref` empty = blocked).  
4. Prove CI (and ideally device boot) before calling it stable.

### Change LTO or cache behavior

1. Prefer `build-kernel.sh` + `build-core.yml` + policy tests.  
2. Bump ccache/thinlto key **version prefix** when semantics change.  
3. Re-verify free-runner path: swap, JOBS cap, thinlto-jobs.

### Change packaging

1. Prefer overlay in `ak3/` over forking AnyKernel3.  
2. Bump `ANYKERNEL3_REF` only with explicit pin + versions.md update.  
3. Keep naming tests green (`test-package-naming.sh`).

---

## 19. Marble vs WildKernels (architecture comparison)

| Dimension | Marble | WildKernels-style (typical) |
|-----------|--------|-----------------------------|
| Device scope | Poco F5 / marble only | Multi-device matrices |
| Logic home | `scripts/marble.py` + thin `scripts/*.sh` + `config/*` | Heavy `.github/actions` composites |
| Matrix language | Bash generator + static checkboxes | Often Python / large JSON configs |
| Kernel sources | Named presets (Melt + LOS family) | Per-device manifests |
| Caching | Toolchain + ccache v5 + ThinLTO v2 (seed/fanout) | Mega multi-bucket caches |
| Complexity | Smaller, auditable | Higher scale, higher complexity |
| Free runners | First-class (swap, `JOBS=$(nproc)`, thin) | Often assume larger runners |
| Extensibility | Add JSON + tests + dropdown | Add device config + action wiring |

Marble intentionally optimizes for **correctness, allowlists, and free-runner builds** rather than mega-scale multi-device fan-out.

---

## 20. Glossary

| Term | Meaning |
|------|---------|
| **Builder** | This repo — workflows, scripts, config; not a permanent kernel fork |
| **Preset** | Named kernel source entry in `kernel-sources.json` |
| **GKI fragments** | Base `gki_defconfig` + vendor config fragments merged for LOS trees |
| **Manager** | KernelSU-family root integration applied via `setup.sh` |
| **SUSFS** | Hide/spoof framework (simonpunk) integrated with compatible managers |
| **ThinLTO** | Incremental link-time optimization; default free-runner-safe LTO mode |
| **Matrix** | Parallel manager builds driven by `build-matrix.yml` |
| **Artifact** | GitHub Actions upload of flash ZIP + metadata for one matrix row |
| **Draft release** | Optional ZIP-only GitHub release created from a successful run |
| **Image-only** | Default build scope: kernel `Image` only (no modules/dtbs packaging requirement) |

---

## 21. Related documents

| Doc | Contents |
|-----|----------|
| [README.md](../README.md) | User-facing usage, inputs, flash warnings |
| [versions.md](versions.md) | Pins, LTO/free-runner guidance |
| [manager-matrix.md](manager-matrix.md) | Manager × SUSFS matrix |
| Workspace `memory-bank/` | Agent-oriented current state (outside this git root when using monorepo workspace) |
| Workspace `docs/superpowers/plans/` | Historical implementation plans (LTO, matrix, releases) |

---

## 22. Summary

Marble’s architecture is a **thin orchestration layer** over:

- **data-driven** kernel and manager selection,  
- a **reusable, staged build-core pipeline**,  
- **ephemeral** manager/SUSFS integration,  
- **free-runner-aware** LTO and multi-level caching,  
- and **matrix aggregation** with optional ZIP-only draft releases.

That split—**clean sources**, **testable scripts**, **allowlisted integrations**, and **honest ROM-family boundaries**—is the invariant to preserve when extending the system.

```text
Operator inputs
      │
      ▼
setup (policy + matrix)
      │
      ▼
build-core × N  ──►  flash artifacts + provenance
      │
      ▼
aggregate summary  ──►  optional draft release (ZIPs only)
```
