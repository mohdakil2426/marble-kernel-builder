# LOS smoke checklist

## CI (image-only)

Workflow: **Build Marble Kernel**

| Input | Value |
|-------|--------|
| `build_source_lineageos_branch` | `lineage-23.2` (5.10.269; all other `src.` checkboxes off; pa-gr branch `none`) |
| `toolchain` | `auto` (resolves to `llvm-22.1.8`) |
| `lto` | `thin` |
| `build_scope` | `image-only` |
| `build_kernelsu_next` | `true` |
| `enable_susfs` | `true` (or `false` first for baseline) |
| other managers | `false` |

**Expect:**

- Green build job
- ZIP name like `AK3_marble_LOS_lineageos-23.2_kver-5.10.269_ksunext-..._susfs-v2.2.0_rN.zip`
- Text-only banner inside the ZIP with Family `LOS`

**`lineage-24.0` branch:** select `build_source_lineageos_branch=lineage-24.0` (or `both` to build `lineage-23.2` too) to build branch `lineage-24.0` (5.10.276, same GKI fragments). **Expect ZIP:** `AK3_marble_LOS_lineageos-24.0_kver-5.10.276_ksunext-..._susfs-v2.2.0_rN.zip`.

Record run URL:

```text
run: (paste)
date:
result: pass | fail
```

## Device (manual)

1. Matching LOS-based ROM on `marble` / `marblein`
2. Backup boot
3. Flash ZIP via Kernel Flasher / Recovery
4. Install manager APK matching the build
5. If SUSFS: install userspace module
6. Record boot OK / fail below

```text
ROM:
manager:
susfs module:
boot: pass | fail
notes:
```

Do **not** claim LOS product readiness until device boot is recorded.

## pa-gr smoke (optional)

| Input | Value |
|-------|--------|
| `build_source_pa_gr_branch` | `calcite` |
| default ref | `calcite` (`source_ref` empty) |
| `toolchain` | `auto` → `llvm-22.1.8` |
| `lto` | `thin` first; `full` only as experiment (free-runner OOM risk) |
| `build_kernelsu_next` | `true` |
| `enable_susfs` | `true` |
| other managers | `false` |

**Expect ZIP:** `AK3_marble_LOS_pa-gr-calcite_kver-5.10.272_ksunext-..._susfs-v2.2.0_rN.zip` (kernel base `calcite` 5.10.272)

**Risk:** `calcite` removed the in-tree KernelSU (`drivers/kernelsu`), so manager apply should be clean; the shared Clang 22 KVM patch still applies. Treat the first green/fail as CI signal only.

**`pa-gr-vauxite` preset:** select `build_source_pa_gr_branch=vauxite` (or `both` to build `calcite` too) to build branch `vauxite` (5.10.245). It still carries in-tree KernelSU, so manager apply may conflict — smoke-test separately. **Expect ZIP:** `AK3_marble_LOS_pa-gr-vauxite_kver-5.10.245_ksunext-..._susfs-v2.2.0_rN.zip`. The shared Clang 22 KVM patch applies to both `calcite` and `vauxite`.

```text
run: (paste)
date:
result: pass | fail
notes:
```
