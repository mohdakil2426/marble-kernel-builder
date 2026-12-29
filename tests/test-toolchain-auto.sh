#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

mkdir -p "${tmp_dir}/config" "${tmp_dir}/scripts"
cp "${repo_root}/config/kernel-sources.json" "${tmp_dir}/config/"
cp "${repo_root}/scripts/marble.py" "${tmp_dir}/scripts/"
cp -R "${repo_root}/scripts/marble_lib" "${tmp_dir}/scripts/"
cp "${repo_root}/scripts/resolve-toolchain.sh" "${tmp_dir}/scripts/"
cp "${repo_root}/scripts/resolve-kernel-source.sh" "${tmp_dir}/scripts/"

cd "${tmp_dir}"

out="$(KERNEL_SOURCE=lineageos-23.2 SOURCE_REF='' TOOLCHAIN=auto bash scripts/resolve-toolchain.sh)"
echo "${out}" | grep -q 'TOOLCHAIN=llvm-22.1.8' || {
  echo "FAIL: LOS auto should resolve to llvm-22.1.8 (got: ${out})" >&2
  exit 1
}

out="$(KERNEL_SOURCE=melt SOURCE_REF='' TOOLCHAIN=auto bash scripts/resolve-toolchain.sh)"
echo "${out}" | grep -Eq 'TOOLCHAIN=android-r416183b' || {
  echo "FAIL: melt auto should resolve to android-r416183b (got: ${out})" >&2
  exit 1
}

out="$(KERNEL_SOURCE=lineageos-23.2 SOURCE_REF='' TOOLCHAIN=android-r416183b bash scripts/resolve-toolchain.sh)"
echo "${out}" | grep -q 'TOOLCHAIN=android-r416183b' || {
  echo "FAIL: explicit override should stick (got: ${out})" >&2
  exit 1
}

echo "Toolchain auto tests passed"
