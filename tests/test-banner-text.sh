#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

banner="$(
  env PACKAGE_BANNER_ONLY=true GITHUB_RUN_NUMBER=9 \
    KERNEL_SOURCE=lineageos-23.2 ROM_FAMILY=los LTO=thin KERNEL_VERSION=5.10.269 \
    MANAGER=kernelsu-next ENABLE_SUSFS=true \
    manager_build_version_name='v3.2.0' manager_build_version_code=33203 \
    susfs_reported_version=v2.2.0 \
    bash scripts/package-anykernel.sh
)"

grep -q 'Marble Kernel' <<<"${banner}" || { echo "FAIL: missing title" >&2; exit 1; }
grep -q 'Family   : LOS' <<<"${banner}" || { echo "FAIL: family" >&2; exit 1; }
grep -q 'Source   : lineageos-23.2' <<<"${banner}" || { echo "FAIL: source" >&2; exit 1; }
grep -q 'Kernel   : android12-5.10-269' <<<"${banner}" || { echo "FAIL: kernel version" >&2; exit 1; }
grep -q 'SUSFS    : v2.2.0' <<<"${banner}" || { echo "FAIL: susfs" >&2; exit 1; }
grep -q 'LTO      : thin' <<<"${banner}" || { echo "FAIL: lto" >&2; exit 1; }

if grep -q '██' <<<"${banner}"; then
  echo "FAIL: ASCII art must not appear in banner" >&2
  exit 1
fi

echo "Banner text tests passed"
