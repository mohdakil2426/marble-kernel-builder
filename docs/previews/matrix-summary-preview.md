<!--
  Design reference for the combined matrix summary
  (scripts/generate-matrix-summary.sh -> scripts/marble.py matrix-summary -> matrix-summary.md / release notes).

  GENERATED from the real generator with fixture data -- regenerate it, do not
  hand-edit. Sample data mirrors a 3-manager SUSFS v2.4.0 matrix on the Melt preset.
  Sizes and SHA-256 values are placeholders; production fills them from the
  real ZIPs.
-->

<div align="center">

<img src="https://raw.githubusercontent.com/mohdakil2426/marble-kernel-builder/main/docs/assets/marble-banner.svg" alt="Marble Kernel" width="720" />

<br/>

# Marble Kernel · Matrix Build

**Combined summary for a successful multi-manager CI run**

`marble` · `marblein` · `image-only`

<br/>

[![Matrix](https://img.shields.io/badge/Matrix-3_builds_passed-4CAF50?logo=githubactions&logoColor=white)](https://github.com/mohdakil2426/marble-kernel-builder/actions/runs/5)
[![LTO](https://img.shields.io/badge/LTO-thin-9C27B0)](https://github.com/mohdakil2426/marble-kernel-builder/actions/runs/5)
[![SUSFS](https://img.shields.io/badge/SUSFS-v2.4.0-FF6D00?logo=gitlab&logoColor=white)](https://gitlab.com/simonpunk/susfs4ksu/-/commit/6f9968f20f0afa11a21f40ed159262c3b3881c73)
[![Device](https://img.shields.io/badge/Device-Poco_F5_%2F_RN12_Turbo-EF5350)](https://github.com/mohdakil2426/android_kernel_xiaomi_marble)
[![Scope](https://img.shields.io/badge/Scope-image--only-2088FF)](https://github.com/mohdakil2426/marble-kernel-builder/actions/runs/5)

<br/>

🕐 **2026-12-29 00:57:22 UTC** &nbsp;·&nbsp; 🔢 **Run #5** &nbsp;·&nbsp; 🔗 **[View workflow](https://github.com/mohdakil2426/marble-kernel-builder/actions/runs/5)**

</div>

---

## ✅ Result

> [!NOTE]
> **3 of 3 manager builds passed.** Every ZIP below was compiled from the **same** kernel commit, the **same** toolchain and the **same** SUSFS commit — they differ *only* by root manager.

| Manager | Version | Code | SUSFS | Build | Size |
|:---|:---|:---:|:---:|:---:|:---:|
| **BakaSU** | `v1.0.0-177b0144@main` | `35354` | 🛡️ on | ✅ passed | 6B |
| **KernelSU-Next** | `v3.2.0` | `33201` | 🛡️ on | ✅ passed | 7B |
| **SukiSU-Nova** | `v3.0.0-4bec532d@builtin` | `30201` | 🛡️ on | ✅ passed | 11B |

---

## 🎯 Which ZIP do I flash?

> [!IMPORTANT]
> **Pick exactly one.** These are alternative kernels, not components of a set. Flashing a second one simply replaces the first.

| If you want | Flash this ZIP | Then install |
|:---|:---|:---|
| **BakaSU** `v1.0.0-177b0144@main` | `AK3_marble_MELT_melt_kver-5.10.266_bakasu-v1.0.0-177b0144-code35354_susfs-v2.4.0_r5.zip` | [BakaSU app](https://github.com/Baka-SU/BakaSU/releases) |
| **KernelSU-Next** `v3.2.0` | `AK3_marble_MELT_melt_kver-5.10.266_ksunext-v3.2.0-code33201_susfs-v2.4.0_r5.zip` | [KernelSU-Next app](https://github.com/KernelSU-Next/KernelSU-Next/releases) |
| **SukiSU-Nova** `v3.0.0-4bec532d@builtin` | `AK3_marble_MELT_melt_kver-5.10.266_sukisu-nova-v3.0.0-4bec532d-code30201_susfs-v2.4.0_r5.zip` | [SukiSU-Nova app](https://github.com/SukiSU-Nova/SukiSU-Nova/releases) |

---

## ⚠️ Before you flash

> [!CAUTION]
> Custom kernels can bootloop or cause data loss. Artifacts are provided **as-is**.

| | Check |
|:---:|:---|
| 🟠 | **Official Xiaomi stock HyperOS only** — flashing across ROM families is the most common way to bootloop this device |
| 📱 | **Poco F5** (`marblein`) or **Redmi Note 12 Turbo** (`marble`) only |
| 🔓 | Unlocked bootloader required |
| 💾 | Back up `boot.img` from the **same** ROM / firmware, stored **off-device** |
| 🧩 | Match **device + ROM** to the build you flash |
| ✅ | Verify **SHA-256** before flashing |

---

## ⚙️ Matrix configuration

| | |
|:---|:---|
| 📱 **Device** | Poco F5 (`marblein`) · Redmi Note 12 Turbo (`marble`) |
| 🟠 **ROM support** | **Official Xiaomi stock HyperOS only** |
| 👤 **Kernel source** | **Melt** ([`melt`](https://github.com/mohdakil2426/android_kernel_xiaomi_marble)) |
| 📦 **Source** | [`melt-rebase @ fb35f6d`](https://github.com/mohdakil2426/android_kernel_xiaomi_marble/commit/fb35f6d7056c12ea62094aee45ea10bf903dec37) |
| 🧬 **Kernel base** | `android12-5.10` |
| 🛠️ **Build scope** | `image-only` |
| 🏷️ **Package family** | `MELT` |
| 🔗 **LTO** | `thin` |
| 🧰 **Toolchain** | `android-r416183b` |
| 🔨 **Compiler** | `clang-r416183b` |
| 🧷 **Compiler commit** | `6e3223f` |
| 🛡️ **SUSFS** | `v2.4.0` · `gki-android12-5.10` · [`6f9968f`](https://gitlab.com/simonpunk/susfs4ksu/-/commit/6f9968f20f0afa11a21f40ed159262c3b3881c73) |
| 🖥️ **Runner** | `ubuntu24` · image `20261229.1.0` |
| ✅ **Result** | **3 / 3** manager builds passed |

---

<!-- marble-ci-cache-start -->
## 💾 Cache

> CI diagnostics only — this section is **not** included in GitHub Release notes.

| Manager | Actions ccache | Actions ThinLTO | Hit rate |
|:---|:---:|:---:|:---:|
| **BakaSU** | `false` | `false` | n/a |
| **KernelSU-Next** | `false` | `false` | n/a |
| **SukiSU-Nova** | `false` | `false` | n/a |

### ccache -s — BakaSU

```text
(ccache-stats.txt not available)
```

### ccache -s — KernelSU-Next

```text
(ccache-stats.txt not available)
```

### ccache -s — SukiSU-Nova

```text
(ccache-stats.txt not available)
```

<!-- marble-ci-cache-end -->
---

## 🔑 Managers

| Manager | Version | Code | SUSFS | Status |
|:---|:---|:---:|:---:|:---:|
| **BakaSU** | `v1.0.0-177b0144@main` | `35354` | ✅ | ✅ Passed |
| **KernelSU-Next** | `v3.2.0` | `33201` | ✅ | ✅ Passed |
| **SukiSU-Nova** | `v3.0.0-4bec532d@builtin` | `30201` | ✅ | ✅ Passed |

<details>
<summary><b>BakaSU</b> — v1.0.0-177b0144@main · code 35354 · ✅ Passed</summary>

<br/>

| | |
|:---|:---|
| 📁 **Repository** | [`Baka-SU/BakaSU @ main`](https://github.com/Baka-SU/BakaSU) |
| 🏷️ **Version name** | `v1.0.0-177b0144@main` |
| 🔢 **Version code** | `35354` |
| 🔗 **Commit** | [`177b014`](https://github.com/Baka-SU/BakaSU/commit/177b01445693d697d8d0bfb03b9a07debbdd9053) |
| 📦 **Flashable ZIP** | `AK3_marble_MELT_melt_kver-5.10.266_bakasu-v1.0.0-177b0144-code35354_susfs-v2.4.0_r5.zip` |
| 📦 **App** | [Manager releases](https://github.com/Baka-SU/BakaSU/releases) |

</details>

<details>
<summary><b>KernelSU-Next</b> — v3.2.0 · code 33201 · ✅ Passed</summary>

<br/>

| | |
|:---|:---|
| 📁 **Repository** | [`pershoot/KernelSU-Next @ dev-susfs`](https://github.com/pershoot/KernelSU-Next) |
| 🔖 **Version** | `v3.2.0` |
| 🔢 **Version code** | `33201` |
| 🔗 **Commit** | [`5a8a604`](https://github.com/pershoot/KernelSU-Next/commit/5a8a604a9078c2fbfb50e2b0cba87b3a6f4da1c2) |
| 📦 **Flashable ZIP** | `AK3_marble_MELT_melt_kver-5.10.266_ksunext-v3.2.0-code33201_susfs-v2.4.0_r5.zip` |
| 📌 **Ref policy** | Non-SUSFS builds use official `KernelSU-Next/KernelSU-Next@dev` · SUSFS builds use `pershoot/dev-susfs` |
| 📦 **App** | [Manager releases](https://github.com/KernelSU-Next/KernelSU-Next/releases) |

</details>

<details>
<summary><b>SukiSU-Nova</b> — v3.0.0-4bec532d@builtin · code 30201 · ✅ Passed</summary>

<br/>

| | |
|:---|:---|
| 📁 **Repository** | [`SukiSU-Nova/SukiSU-Nova @ builtin`](https://github.com/SukiSU-Nova/SukiSU-Nova) |
| 🏷️ **Version name** | `v3.0.0-4bec532d@builtin` |
| 🔢 **Version code** | `30201` |
| 🔗 **Commit** | [`4bec532`](https://github.com/SukiSU-Nova/SukiSU-Nova/commit/4bec532dd447e2852aa8932afa768255350c103a) |
| 📦 **Flashable ZIP** | `AK3_marble_MELT_melt_kver-5.10.266_sukisu-nova-v3.0.0-4bec532d-code30201_susfs-v2.4.0_r5.zip` |
| 📦 **App** | [Manager releases](https://github.com/SukiSU-Nova/SukiSU-Nova/releases) |

</details>

---

## 🛡️ SUSFS

| | |
|:---|:---|
| 🏷️ **Version** | `v2.4.0` |
| 🌿 **Kernel branch** | `gki-android12-5.10` |
| 🔗 **Commit** | [`6f9968f`](https://gitlab.com/simonpunk/susfs4ksu/-/commit/6f9968f20f0afa11a21f40ed159262c3b3881c73) |
| ✅ **Kconfig verified** | `CONFIG_KSU=y` · `CONFIG_KSU_SUSFS=y` |
| 📦 **Userspace module** | [sidex15/susfs4ksu-module](https://github.com/sidex15/susfs4ksu-module/releases) |

### SUSFS userspace module

If this build includes **SUSFS**, flash the kernel ZIP **and** install a compatible SUSFS userspace module for your manager (for example [sidex15/susfs4ksu-module](https://github.com/sidex15/susfs4ksu-module/releases)). Kernel patches alone are not enough for full hide functionality.

---

## 📦 Artifacts & checksums

| Manager | File | Size | SHA-256 |
|:---|:---|:---:|:---|
| BakaSU | `AK3_marble_MELT_melt_kver-5.10.266_bakasu-v1.0.0-177b0144-code35354_susfs-v2.4.0_r5.zip` | 6B | `04b1dde7652aba5691ccd39a80834bc917071345cea075a2c7a45e32f0fda86a` |
| KernelSU-Next | `AK3_marble_MELT_melt_kver-5.10.266_ksunext-v3.2.0-code33201_susfs-v2.4.0_r5.zip` | 7B | `9f4e17c63e0a6547e36c6b89cd1aaf383b98cbf0fc6539dbd519322a9416533e` |
| SukiSU-Nova | `AK3_marble_MELT_melt_kver-5.10.266_sukisu-nova-v3.0.0-4bec532d-code30201_susfs-v2.4.0_r5.zip` | 11B | `cc243a45a3c59de0927f76284155ab6a411090bc1bcc3d14534d854480fc2b39` |

Each artifact also carries `build-info.txt`, `build-info.json`, `summary.md`, `zip-audit.txt` and `ccache-stats.txt`.

---

## 🔁 Reproduce this build

Every resolved input, in one block. Same values in → byte-identical `Image` out.

```yaml
kernel_source:   melt
source_repo:     mohdakil2426/android_kernel_xiaomi_marble
source_ref:      melt-rebase
source_commit:   fb35f6d7056c12ea62094aee45ea10bf903dec37
toolchain:       android-r416183b
clang_commit:    6e3223f76384455acde43affde3df0ea9df66c0d
lto:             thin
build_scope:     image-only
enable_susfs:    true
susfs_version:   v2.4.0
susfs_branch:    gki-android12-5.10
susfs_commit:    6f9968f20f0afa11a21f40ed159262c3b3881c73
anykernel3:      dca9dc370838d919d56c1f59ec78b27a14a72c68
managers:
  bakasu: Baka-SU/BakaSU@main 177b01445693d697d8d0bfb03b9a07debbdd9053
  kernelsu-next: pershoot/KernelSU-Next@dev-susfs 5a8a604a9078c2fbfb50e2b0cba87b3a6f4da1c2
  sukisu-nova: SukiSU-Nova/SukiSU-Nova@builtin 4bec532dd447e2852aa8932afa768255350c103a
```

🔏 **Provenance** — every ZIP carries an OIDC-backed [artifact attestation](https://github.com/mohdakil2426/marble-kernel-builder/attestations). Verify a download with:

```bash
gh attestation verify <zip> --repo mohdakil2426/marble-kernel-builder
```

---

## 📲 Installation

<details>
<summary><b>Prerequisites</b></summary>

<br/>

- 🔓 Unlocked bootloader
- 📱 Poco F5 (`marblein`) or Redmi Note 12 Turbo (`marble`) only
- 🧩 Kernel build that matches your **device + ROM**
- 💾 Original `boot.img` from the same ROM/firmware stored **off-device**
- 🧵 Free runners: avoid many parallel LOS+LLVM jobs; prefer `lto=thin`
- 📦 [BakaSU manager app](https://github.com/Baka-SU/BakaSU/releases) for the BakaSU ZIP
- 📦 [KernelSU-Next manager app](https://github.com/KernelSU-Next/KernelSU-Next/releases) for the KernelSU-Next ZIP
- 📦 [SukiSU-Nova manager app](https://github.com/SukiSU-Nova/SukiSU-Nova/releases) for the SukiSU-Nova ZIP
- 🛡️ [KSU SUSFS module](https://github.com/sidex15/susfs4ksu-module/releases) matching `v2.4.0`

</details>

<details>
<summary><b>Flash steps</b> (Kernel Flasher recommended)</summary>

<br/>

1. Download the ZIP for **one** manager
2. Verify **SHA-256** against the table above
3. Flash to the **active slot** with [Kernel Flasher](https://github.com/fatalcoder524/KernelFlasher/releases)
4. AnyKernel3 will verify codename (`marble` / `marblein`) and **auto-back up** boot to `/sdcard/marble-kernel-backup/`
5. Reboot · install / open the matching manager app
6. Install the SUSFS userspace module, configure rules, reboot

</details>

> [!CAUTION]
> **Bootloop?** Flash the original `boot.img` from the same ROM/firmware back to the active slot (Kernel Flasher or fastboot). On A/B devices confirm you are targeting the correct slot. Keep that backup accessible **before** you flash.

---

## 🙏 Credits

| | |
|:---|:---|
| 🧑‍💻 **Kernel source** | [Melt](https://github.com/mohdakil2426/android_kernel_xiaomi_marble) (`mohdakil2426/android_kernel_xiaomi_marble`) |
| 📦 **AnyKernel3** | [osm0sis/AnyKernel3](https://github.com/osm0sis/AnyKernel3) |
| 🔑 **BakaSU** | [`Baka-SU/BakaSU`](https://github.com/Baka-SU/BakaSU) |
| 🔑 **KernelSU-Next** | [`pershoot/KernelSU-Next`](https://github.com/pershoot/KernelSU-Next) |
| 🔑 **SukiSU-Nova** | [`SukiSU-Nova/SukiSU-Nova`](https://github.com/SukiSU-Nova/SukiSU-Nova) |
| 🛡️ **SUSFS** | [simonpunk/susfs4ksu](https://gitlab.com/simonpunk/susfs4ksu) |

---

<div align="center">

**⚡ Built with GitHub Actions · for Marble**

<br/>

`marble` · `marblein`

</div>
