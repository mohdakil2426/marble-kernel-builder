# Manager Matrix

Last checked: 2026-12-29 (`SukiSU-Ultra` → `SukiSU-Nova`, `ReSukiSU` → `BakaSU`, SUSFS `v2.4.0`, multi-kernel presets including `pa-gr`). Kernel **source** selection is independent — see `config/kernel-sources.json` and README presets (Melt vs LOS-family: lineageos-23.2 / lineageos-24.0 / evolution-x / aosp-pablo-16 / aosp-pablo-17 / pa-gr-calcite / pa-gr-vauxite).

`none` is a baseline no-root build mode. It is useful for validating the clean kernel source, build system, packaging, and AnyKernel3 flashing path. It is not a root solution, and SUSFS is blocked with `none` because SUSFS needs manager-side KernelSU-compatible hooks.

| Manager | Without SUSFS | With SUSFS | Selected refs |
|---|---:|---:|---|
| `none` | Pass | Blocked | No manager source |
| `kernelsu` | Pass | Blocked | `tiann/KernelSU@main`; official KernelSU SUSFS is not used |
| `kernelsu-next` | Pass | Pass | `KernelSU-Next/KernelSU-Next@dev` without SUSFS; `pershoot/KernelSU-Next@dev-susfs` with SUSFS |
| `sukisu-nova` | Pass | Pass | `SukiSU-Nova/SukiSU-Nova@main` without SUSFS; `SukiSU-Nova/SukiSU-Nova@builtin` with SUSFS *(formerly SukiSU Ultra; do not use `builtin-new`)* |
| `bakasu` | Pass | Pass | `Baka-SU/BakaSU@main` *(formerly ReSukiSU; `KSU_SUSFS` lives in a mutually exclusive `choice` block on `main`)* |

For final SUSFS builds, use only:

- `manager=kernelsu-next`
- `manager=sukisu-nova`
- `manager=bakasu`

Do not use SUSFS with:

- `manager=none`
- `manager=kernelsu`

## Rebrands & upstream integration notes

- **`SukiSU-Nova` (`sukisu-nova`, ZIP token `sukisu-nova`, workflow input `build_sukisu_nova`):** formerly SukiSU Ultra (`SukiSU-Ultra/SukiSU-Ultra` 301-redirects to `SukiSU-Nova/SukiSU-Nova`). APK package name is `com.sukisu.nova` ([releases](https://github.com/SukiSU-Nova/SukiSU-Nova/releases)). Do **not** use `builtin-new` (upstream `setup.sh` omits the `KernelSU` clone directory argument). Upstream `main/kernel/setup.sh` clones from a diverged Forgejo server (`git.nya.shirkneko.top:20003/shirkneko/SukiSU`) and swallows checkout failures, so `scripts/patch-manager.sh` bypasses it by cloning directly from GitHub at the resolved commit and verifies `HEAD` for all managers. `builtin/kernel/Makefile` logs `-- SukiSU-Nova version: <num> [v<tag>-<sha8>@<branch>]`.
- **`BakaSU` (`bakasu`, ZIP token `bakasu`, workflow input `build_bakasu`):** formerly ReSukiSU (`ReSukiSU/ReSukiSU` 301-redirects to `Baka-SU/BakaSU`). APK package name stays `com.resukisu.resukisu` upstream for upgrade continuity ([releases](https://github.com/Baka-SU/BakaSU/releases)). `BakaSU` includes a built-in SUSFS UI + `ksud` and does **not** require `sidex15/susfs4ksu-module`. `config KSU_SUSFS` resides directly on `main` inside a mutually exclusive `choice` block (`build-kernel.sh` explicitly disables `KSU_TRACEPOINT_HOOK` / `KSU_MANUAL_HOOK` when enabling `KSU_SUSFS`). Version formula moved to `kernel/Kbuild` (`30000 + commits + 700`, handled by `scripts/read-manager-version.sh`), and build logs emit `-- BakaSU version code:`, `-- BakaSU version name:`, `-- Supported Managers: KernelSU Official, KOWSU, BakaSU `, and `-- Custom KernelSU Manager signature size/hash:` (no `-- BakaSU tag:`).
- **SUSFS `v2.4.0` requirement:** all three SUSFS managers (`kernelsu-next` via `pershoot/KernelSU-Next@dev-susfs`, `sukisu-nova@builtin`, `bakasu@main`) now enable `KSU_SUSFS_PRIORITY_UID_FILTER` (`default y`). Use `susfs_version=latest` (`22cb310d506c77c81df6901724abf9fb28302690`, `v2.4.0` as of 2026-12-29, includes `READ_ONCE`/`WRITE_ONCE` `fake_status` hardening in `selinuxfs.c`) or `susfs_version=v2.4.0` (`6f9968f20f0afa11a21f40ed159262c3b3881c73`); legacy `v2.2.0` / `v2.1.0` emit warnings and are incompatible with latest upstream refs.
- **Official `tiann/KernelSU` & `KernelSU-Next@dev` notes:** `tiann/KernelSU` has zero SUSFS support across all branches and is officially LKM-only from `v3.0+` (in-tree `CONFIG_KSU=y` still builds on arm64 5.10 with `KPROBES && EXT4_FS`, untested upstream). `KernelSU-Next@dev` ships a standalone out-of-tree `susfs_guard_lkm.ko` rather than built-in `CONFIG_KSU_SUSFS`; `pershoot@dev-susfs` explicitly blacklists it when `CONFIG_KSU_SUSFS=y` and logs plural `-- KernelSU-Next Manager signatures: 0x3e6:...,0x338:...` (parsed by `scripts/marble.py`).
