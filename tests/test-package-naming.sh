#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

assert_name() {
  local expected="$1"
  shift
  local actual
  actual="$(env PACKAGE_NAME_ONLY=true GITHUB_RUN_NUMBER=9 "$@" bash scripts/package-anykernel.sh)"
  if [[ "${actual}" != "${expected}" ]]; then
    echo "FAIL: expected ${expected}, got ${actual}" >&2
    exit 1
  fi
}

# Melt + KSUNext + SUSFS
assert_name \
  'AK3_marble_MELT_melt_ksunext-v3.2.0-code33203_susfs-v2.2.0_r9.zip' \
  KERNEL_SOURCE=melt ROM_FAMILY=hyperos \
  MANAGER=kernelsu-next ENABLE_SUSFS=true \
  manager_build_version_name='v3.2.0@KernelSU-Next' \
  manager_build_version_code=33203 manager_commit=66656dd123456789 \
  susfs_reported_version=v2.2.0

# Melt + SukiSU-Nova + SUSFS (version may include commit-ish fragment)
assert_name \
  'AK3_marble_MELT_melt_sukisu-nova-v3.0.0-4bec532d-code30201_susfs-v2.2.0_r9.zip' \
  KERNEL_SOURCE=melt ROM_FAMILY=hyperos \
  MANAGER=sukisu-nova ENABLE_SUSFS=true \
  manager_build_version_name='v3.0.0-4bec532d@builtin' \
  manager_build_version_code=30201 manager_commit=4bec532d561b6e00 \
  susfs_reported_version=v2.2.0

# Melt + BakaSU, no SUSFS (omit susfs segment)
assert_name \
  'AK3_marble_MELT_melt_bakasu-177b014-code35354_r9.zip' \
  KERNEL_SOURCE=melt ROM_FAMILY=hyperos \
  MANAGER=bakasu ENABLE_SUSFS=false \
  manager_version_code=35354 manager_commit=177b01443840436b

# Melt + noroot
assert_name \
  'AK3_marble_MELT_melt_noroot_r9.zip' \
  KERNEL_SOURCE=melt ROM_FAMILY=hyperos \
  MANAGER=none ENABLE_SUSFS=false

# LOS lineageos-23.2 + KSUNext + SUSFS (no kver available -> omitted cleanly)
assert_name \
  'AK3_marble_LOS_lineageos-23.2_ksunext-v3.2.0-code33203_susfs-v2.2.0_r9.zip' \
  KERNEL_SOURCE=lineageos-23.2 ROM_FAMILY=los \
  MANAGER=kernelsu-next ENABLE_SUSFS=true \
  manager_build_version_name='v3.2.0@KernelSU-Next' \
  manager_build_version_code=33203 manager_commit=66656dd123456789 \
  susfs_reported_version=v2.2.0

# LOS lineageos-24.0 + explicit KERNEL_VERSION override
assert_name \
  'AK3_marble_LOS_lineageos-24.0_kver-5.10.276_ksunext-v3.2.0-code33203_susfs-v2.2.0_r9.zip' \
  KERNEL_SOURCE=lineageos-24.0 ROM_FAMILY=los \
  KERNEL_VERSION=5.10.276 \
  MANAGER=kernelsu-next ENABLE_SUSFS=true \
  manager_build_version_name='v3.2.0@KernelSU-Next' \
  manager_build_version_code=33203 manager_commit=66656dd123456789 \
  susfs_reported_version=v2.2.0

# Read VERSION.PATCHLEVEL.SUBLEVEL dynamically from KERNEL_DIR/Makefile
tmp_kernel="$(mktemp -d)"
trap 'rm -rf "${tmp_kernel}"' EXIT
cat > "${tmp_kernel}/Makefile" <<'EOF'
# SPDX-License-Identifier: GPL-2.0
VERSION = 5
PATCHLEVEL = 10
SUBLEVEL = 269
EXTRAVERSION =
EOF
assert_name \
  'AK3_marble_LOS_lineageos-23.2_kver-5.10.269_noroot_r9.zip' \
  KERNEL_SOURCE=lineageos-23.2 ROM_FAMILY=los \
  KERNEL_DIR="${tmp_kernel}" \
  MANAGER=none ENABLE_SUSFS=false

echo "Package naming tests passed"
