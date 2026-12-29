#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PYTHON="${PYTHON:-python3}"

_caller_source="${KERNEL_SOURCE:-}"
_caller_rom="${ROM_FAMILY:-}"
_caller_pkg="${PACKAGE_FAMILY:-}"
_caller_kver="${KERNEL_VERSION:-}"

marble_pkg() {
  _caller_source="${_caller_source}" \
  _caller_rom="${_caller_rom}" \
  _caller_pkg="${_caller_pkg}" \
  _caller_kver="${_caller_kver}" \
    "${PYTHON}" "${script_dir}/marble.py" "$@"
}

if [[ "${PACKAGE_NAME_ONLY:-false}" == "true" ]]; then
  marble_pkg package-name
  exit 0
fi

if [[ "${PACKAGE_BANNER_ONLY:-false}" == "true" ]]; then
  marble_pkg banner
  exit 0
fi

# shellcheck disable=SC1091
source config/marble.env

RESOLVED_REFS_FILE="${RESOLVED_REFS_FILE:-release/resolved-refs.env}"
KERNEL_DIR="${KERNEL_DIR:-kernel-source}"
release_dir="${KERNEL_DIR}/${RELEASE_DIR}"

zip_name="$(marble_pkg package-name)"
PACKAGE_FAMILY="$(marble_pkg package-name --print-family)"

image_path="${release_dir}/Image"
if [[ ! -s "${image_path}" ]]; then
  echo "::error::Cannot package without ${image_path}"
  exit 1
fi

work_dir="$(mktemp -d)"
git init -q "${work_dir}/ak3"
git -C "${work_dir}/ak3" remote add origin "${ANYKERNEL3_REPO}"
git -C "${work_dir}/ak3" fetch --depth=1 origin "${ANYKERNEL3_REF}"
git -C "${work_dir}/ak3" checkout -q --detach FETCH_HEAD
anykernel3_commit="$(git -C "${work_dir}/ak3" rev-parse HEAD)"
mkdir -p "$(dirname "${RESOLVED_REFS_FILE}")"
echo "anykernel3_commit=${anykernel3_commit}" >> "${RESOLVED_REFS_FILE}"
rsync -a ak3/ "${work_dir}/ak3/"
marble_pkg banner > "${work_dir}/ak3/banner"
cp "${image_path}" "${work_dir}/ak3/Image"

pushd "${work_dir}/ak3" >/dev/null
zip -r9 "${OLDPWD}/${release_dir}/${zip_name}" . -x ".git/*" "README.md" "*placeholder*"
popd >/dev/null

pushd "${release_dir}" >/dev/null
sha256sum "${zip_name}" > "${zip_name}.sha256"
printf 'zip_name=%s\n' "${zip_name}" > zip-name.env
printf 'zip_sha256=%s\n' "$(sha256sum "${zip_name}" | awk '{print $1}')" >> zip-name.env
printf 'package_family=%s\n' "${PACKAGE_FAMILY}" >> zip-name.env
popd >/dev/null

rm -rf "${work_dir}"
echo "Packaged ${release_dir}/${zip_name}"
