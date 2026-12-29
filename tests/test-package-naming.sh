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

# Melt + FinaSU + SUSFS
assert_name \
  'AK3_marble_MELT_melt_finasu-v2.2.2-28f435b1-code33467_susfs-v2.4.0_r9.zip' \
  KERNEL_SOURCE=melt ROM_FAMILY=hyperos \
  MANAGER=finasu ENABLE_SUSFS=true \
  manager_build_version_name='v2.2.2-28f435b1@master' \
  manager_build_version_code=33467 manager_commit=28f435b1557d3674 \
  susfs_reported_version=v2.4.0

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
  'AK3_marble_LOS_lineageos-24.0_android12-5.10-276_ksunext-v3.2.0-code33203_susfs-v2.2.0_r9.zip' \
  KERNEL_SOURCE=lineageos-24.0 ROM_FAMILY=los \
  KERNEL_VERSION=5.10.276 \
  MANAGER=kernelsu-next ENABLE_SUSFS=true \
  manager_build_version_name='v3.2.0@KernelSU-Next' \
  manager_build_version_code=33203 manager_commit=66656dd123456789 \
  susfs_reported_version=v2.2.0

# Explicit KERNEL_BASE override + 6.6 auto android15-6.6
assert_name \
  'AK3_marble_LOS_lineageos-24.0_android13-5.10-276_noroot_r9.zip' \
  KERNEL_SOURCE=lineageos-24.0 ROM_FAMILY=los \
  KERNEL_BASE=android13-5.10 KERNEL_VERSION=5.10.276 \
  MANAGER=none ENABLE_SUSFS=false
assert_name \
  'AK3_marble_LOS_synkaeon-6.6_android15-6.6-166_noroot_r9.zip' \
  KERNEL_SOURCE=synkaeon-6.6 ROM_FAMILY=los \
  KERNEL_VERSION=6.6.166 \
  MANAGER=none ENABLE_SUSFS=false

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
  'AK3_marble_LOS_lineageos-23.2_android12-5.10-269_noroot_r9.zip' \
  KERNEL_SOURCE=lineageos-23.2 ROM_FAMILY=los \
  KERNEL_DIR="${tmp_kernel}" \
  MANAGER=none ENABLE_SUSFS=false

# Full packaging tests: ANYKERNEL3_DIR reuse rules, absolute RELEASE_DIR, zip_size_bytes
# shellcheck disable=SC1091
source config/marble.env
tmp_pkg="$(mktemp -d)"
trap 'rm -rf "${tmp_kernel}" "${tmp_pkg}"' EXIT

abs_release="${tmp_pkg}/abs-release"
mkdir -p "${abs_release}" "${tmp_pkg}/bin" "${tmp_pkg}/ak3-good/.git" "${tmp_pkg}/ak3-nongit"
printf 'ARM64-fake-image\n' > "${abs_release}/Image"
printf '#!/sbin/sh\n' > "${tmp_pkg}/ak3-good/anykernel.sh"
printf '#!/sbin/sh\n' > "${tmp_pkg}/ak3-nongit/anykernel.sh"

cat > "${tmp_pkg}/bin/git" <<'MOCKGIT'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "-C" ]]; then
  shift 2
fi
cmd="${1:-}"
shift || true
case "${cmd}" in
  rev-parse)
    if [[ "${1:-}" == "--is-inside-work-tree" ]]; then
      echo "true"
      exit 0
    fi
    if [[ "${1:-}" == "HEAD" ]]; then
      echo "${MOCK_AK3_HEAD:-}"
      exit 0
    fi
    ;;
  status)
    printf '%s' "${MOCK_AK3_STATUS:-}"
    exit 0
    ;;
  init|remote)
    exit 0
    ;;
  fetch)
    echo "MOCK_FETCH_CALLED" >&2
    exit 42
    ;;
esac
echo "unexpected mock git args: ${cmd} $*" >&2
exit 99
MOCKGIT
chmod +x "${tmp_pkg}/bin/git"

# 1. Matching clean git dir reuses ANYKERNEL3_DIR, respects absolute RELEASE_DIR, records zip_size_bytes
pkg_out="$(
  PATH="${tmp_pkg}/bin:${PATH}" \
  MOCK_AK3_HEAD="${ANYKERNEL3_REF}" \
  MOCK_AK3_STATUS="" \
  ANYKERNEL3_DIR="${tmp_pkg}/ak3-good" \
  KERNEL_DIR="${tmp_kernel}" \
  RELEASE_DIR="${abs_release}" \
  RESOLVED_REFS_FILE="${tmp_pkg}/resolved-refs.env" \
  KERNEL_SOURCE=melt ROM_FAMILY=hyperos \
  MANAGER=none ENABLE_SUSFS=false GITHUB_RUN_NUMBER=11 \
  bash scripts/package-anykernel.sh
)"
grep -Fq "Reusing pre-baked AnyKernel3 at ${tmp_pkg}/ak3-good (${ANYKERNEL3_REF})" <<<"${pkg_out}" || {
  echo "FAIL: expected clean matching ANYKERNEL3_DIR to be reused" >&2
  exit 1
}
grep -Fq "anykernel3_commit=${ANYKERNEL3_REF}" "${tmp_pkg}/resolved-refs.env" || {
  echo "FAIL: resolved-refs.env missing anykernel3_commit" >&2
  exit 1
}
zip_name="$(awk -F= '$1=="zip_name"{print $2}' "${abs_release}/zip-name.env")"
zip_size_recorded="$(awk -F= '$1=="zip_size_bytes"{print $2}' "${abs_release}/zip-name.env")"
[[ -s "${abs_release}/${zip_name}" ]] || {
  echo "FAIL: ZIP was not written to absolute RELEASE_DIR (${abs_release}/${zip_name})" >&2
  exit 1
}
zip_size_actual="$(wc -c < "${abs_release}/${zip_name}" | tr -d '[:space:]')"
[[ "${zip_size_recorded}" == "${zip_size_actual}" ]] || {
  echo "FAIL: zip_size_bytes=${zip_size_recorded} != actual ${zip_size_actual}" >&2
  exit 1
}

# 2. Mismatched HEAD, dirty worktree, and non-git dir must reject reuse and fall back to git fetch
for bad_case in \
  "mismatch|${tmp_pkg}/ak3-good|0000000000000000000000000000000000000000|" \
  "dirty|${tmp_pkg}/ak3-good|${ANYKERNEL3_REF}| M anykernel.sh" \
  "nongit|${tmp_pkg}/ak3-nongit|${ANYKERNEL3_REF}|"
do
  IFS='|' read -r label bad_dir bad_head bad_status <<<"${bad_case}"
  bad_err="${tmp_pkg}/${label}.err"
  if PATH="${tmp_pkg}/bin:${PATH}" \
    MOCK_AK3_HEAD="${bad_head}" \
    MOCK_AK3_STATUS="${bad_status}" \
    ANYKERNEL3_DIR="${bad_dir}" \
    KERNEL_DIR="${tmp_kernel}" \
    RELEASE_DIR="${abs_release}" \
    RESOLVED_REFS_FILE="${tmp_pkg}/${label}.refs" \
    KERNEL_SOURCE=melt ROM_FAMILY=hyperos \
    MANAGER=none ENABLE_SUSFS=false GITHUB_RUN_NUMBER=11 \
    bash scripts/package-anykernel.sh >/dev/null 2>"${bad_err}"; then
    echo "FAIL: ${label} ANYKERNEL3_DIR should not have been reused" >&2
    exit 1
  fi
  grep -Fq "MOCK_FETCH_CALLED" "${bad_err}" || {
    echo "FAIL: ${label} ANYKERNEL3_DIR did not fall back to git fetch" >&2
    cat "${bad_err}" >&2
    exit 1
  }
done

echo "Package naming tests passed"
