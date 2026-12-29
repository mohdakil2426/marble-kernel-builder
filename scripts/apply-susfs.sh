#!/usr/bin/env bash
set -euo pipefail

KERNEL_DIR="${KERNEL_DIR:-kernel-source}"
ENABLE_SUSFS="${ENABLE_SUSFS:-false}"
RESOLVED_REFS_FILE="${RESOLVED_REFS_FILE:-release/resolved-refs.env}"

if [[ "${ENABLE_SUSFS}" != "true" ]]; then
  echo "SUSFS disabled"
  exit 0
fi

source config/marble.env
# shellcheck disable=SC1090
source "${RESOLVED_REFS_FILE}"

if [[ -z "${susfs_commit:-}" || -z "${susfs_kernel_branch:-}" ]]; then
  echo "::error::SUSFS resolution missing commit or kernel branch"
  exit 1
fi

retry() {
  local max_attempts=3
  local attempt=1
  while true; do
    if "$@"; then
      return 0
    fi
    if (( attempt >= max_attempts )); then
      return 1
    fi
    local delay=$((attempt * 5))
    echo "::warning::Command failed (attempt ${attempt}/${max_attempts}); retrying in ${delay}s: $*" >&2
    sleep "${delay}"
    attempt=$((attempt + 1))
  done
}

existing_susfs_dir="${SUSFS_DIR:-${susfs_dir:-}}"
susfs_dir=""
if [[ -n "${existing_susfs_dir}" && -d "${existing_susfs_dir}" ]]; then
  if git -C "${existing_susfs_dir}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    existing_head="$(git -C "${existing_susfs_dir}" rev-parse HEAD 2>/dev/null || true)"
    if [[ "${existing_head}" == "${susfs_commit}" ]]; then
      susfs_dir="${existing_susfs_dir}"
      echo "Reusing SUSFS checkout at ${susfs_dir} (${susfs_commit})"
    fi
  fi
fi

if [[ -z "${susfs_dir}" ]]; then
  work_root="$(pwd)"
  susfs_dir="${work_root}/susfs4ksu"
  clone_susfs_checkout() {
    chmod -R u+w "${susfs_dir}" 2>/dev/null || true
    rm -rf "${susfs_dir}" 2>/dev/null || true
    git clone --filter=blob:none --no-checkout "${SUSFS_REPO}" "${susfs_dir}" &&
      git -C "${susfs_dir}" checkout "${susfs_commit}"
  }
  retry clone_susfs_checkout
fi

patch_root="${susfs_dir}/kernel_patches"
if [[ ! -d "${patch_root}" ]]; then
  echo "::error::Missing SUSFS patch directory: ${patch_root}"
  exit 1
fi

pushd "${KERNEL_DIR}" >/dev/null
patch_suffix="${susfs_kernel_branch#gki-}"
main_patch="${patch_root}/50_add_susfs_in_gki-${patch_suffix}.patch"
if [[ -f "${main_patch}" ]]; then
  patch --forward --batch -p1 < "${main_patch}"
else
  echo "::error::Missing main SUSFS kernel patch for ${susfs_kernel_branch}"
  exit 1
fi

rsync -a "${susfs_dir}/kernel_patches/fs/" fs/
rsync -a "${susfs_dir}/kernel_patches/include/" include/

manager_kconfig=""
for candidate in \
  KernelSU/kernel/Kconfig \
  KernelSU-Next/kernel/Kconfig \
  SukiSU-Nova/kernel/Kconfig \
  BakaSU/kernel/Kconfig \
  SukiSU-Ultra/kernel/Kconfig \
  SukiSU/kernel/Kconfig \
  ReSukiSU/kernel/Kconfig \
  drivers/kernelsu/Kconfig; do
  if [[ -f "${candidate}" ]]; then
    manager_kconfig="${candidate}"
    break
  fi
done

if [[ -z "${manager_kconfig}" ]]; then
  echo "::error::Could not find manager source directory for SUSFS integration"
  exit 1
fi

manager_desc="${manager_repo:-unknown}"
if [[ -n "${manager_ref:-}" ]]; then
  manager_desc+="@${manager_ref}"
fi

if ! grep -q '^config KSU_SUSFS$' "${manager_kconfig}"; then
  echo "::error::Official manager ref ${manager_desc} does not include manager-side SUSFS support"
  exit 1
fi

echo "Using manager-side SUSFS support from ${manager_desc}"

popd >/dev/null
echo "SUSFS applied from ${susfs_commit}"
