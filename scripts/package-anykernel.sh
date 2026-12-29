#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PYTHON="${PYTHON:-python3}"

_caller_source="${KERNEL_SOURCE:-}"
_caller_rom="${ROM_FAMILY:-}"
_caller_pkg="${PACKAGE_FAMILY:-}"
_caller_kver="${KERNEL_VERSION:-}"
_caller_kbase="${KERNEL_BASE:-}"

marble_pkg() {
  _caller_source="${_caller_source}" \
  _caller_rom="${_caller_rom}" \
  _caller_pkg="${_caller_pkg}" \
  _caller_kver="${_caller_kver}" \
  _caller_kbase="${_caller_kbase}" \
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

_caller_release_dir="${RELEASE_DIR:-}"
# shellcheck disable=SC1091
source config/marble.env
if [[ -n "${_caller_release_dir}" ]]; then
  RELEASE_DIR="${_caller_release_dir}"
fi

RESOLVED_REFS_FILE="${RESOLVED_REFS_FILE:-release/resolved-refs.env}"
KERNEL_DIR="${KERNEL_DIR:-kernel-source}"
if [[ "${RELEASE_DIR}" = /* ]]; then
  release_dir="${RELEASE_DIR}"
else
  release_dir="${KERNEL_DIR}/${RELEASE_DIR}"
fi

zip_name="$(marble_pkg package-name)"
PACKAGE_FAMILY="$(marble_pkg package-name --print-family)"

image_path="${release_dir}/Image"
if [[ ! -s "${image_path}" ]]; then
  echo "::error::Cannot package without ${image_path}" >&2
  exit 1
fi

release_dir_abs="$(cd "${release_dir}" && pwd)"
image_path_abs="${release_dir_abs}/Image"

work_dir="$(mktemp -d)"
cleanup() {
  if [[ -n "${work_dir:-}" && -d "${work_dir}" ]]; then
    rm -rf "${work_dir}" 2>/dev/null || true
  fi
}
trap cleanup EXIT

copy_tree() {
  local src="$1"
  local dest="$2"
  shift 2
  mkdir -p "${dest}"
  if command -v rsync >/dev/null 2>&1; then
    rsync -a "$@" "${src}/" "${dest}/"
  else
    cp -a "${src}/." "${dest}/"
    if [[ " $* " == *" --exclude=.git "* ]]; then
      rm -rf "${dest}/.git"
    fi
  fi
}

anykernel3_commit=""
if [[ -n "${ANYKERNEL3_DIR:-}" && -d "${ANYKERNEL3_DIR}" && -e "${ANYKERNEL3_DIR}/.git" ]] &&
  git -C "${ANYKERNEL3_DIR}" rev-parse --is-inside-work-tree >/dev/null 2>&1 &&
  [[ "$(git -C "${ANYKERNEL3_DIR}" rev-parse HEAD 2>/dev/null || true)" == "${ANYKERNEL3_REF}" ]] &&
  [[ -z "$(git -C "${ANYKERNEL3_DIR}" status --porcelain 2>/dev/null || true)" ]]; then
  copy_tree "${ANYKERNEL3_DIR}" "${work_dir}/ak3" --exclude='.git'
  anykernel3_commit="${ANYKERNEL3_REF}"
  echo "Reusing pre-baked AnyKernel3 at ${ANYKERNEL3_DIR} (${anykernel3_commit})"
else
  git init -q "${work_dir}/ak3"
  git -C "${work_dir}/ak3" remote add origin "${ANYKERNEL3_REPO}"
  git -C "${work_dir}/ak3" fetch --depth=1 origin "${ANYKERNEL3_REF}"
  git -C "${work_dir}/ak3" checkout -q --detach FETCH_HEAD
  anykernel3_commit="$(git -C "${work_dir}/ak3" rev-parse HEAD)"
fi
mkdir -p "$(dirname "${RESOLVED_REFS_FILE}")"
echo "anykernel3_commit=${anykernel3_commit}" >> "${RESOLVED_REFS_FILE}"
copy_tree ak3 "${work_dir}/ak3"
marble_pkg banner > "${work_dir}/ak3/banner"
cp "${image_path_abs}" "${work_dir}/ak3/Image"

pushd "${work_dir}/ak3" >/dev/null
zip -r9 "${release_dir_abs}/${zip_name}" . -x ".git/*" "README.md" "*placeholder*"
popd >/dev/null

pushd "${release_dir_abs}" >/dev/null
zip_sha_line="$(sha256sum "${zip_name}")"
zip_sha256="${zip_sha_line%% *}"
printf '%s\n' "${zip_sha_line}" > "${zip_name}.sha256"
printf 'zip_name=%s\n' "${zip_name}" > zip-name.env
printf 'zip_sha256=%s\n' "${zip_sha256}" >> zip-name.env
printf 'package_family=%s\n' "${PACKAGE_FAMILY}" >> zip-name.env
zip_size_bytes="$(stat -c%s "${zip_name}" 2>/dev/null || wc -c < "${zip_name}" | tr -d '[:space:]')"
printf 'zip_size_bytes=%s\n' "${zip_size_bytes}" >> zip-name.env
popd >/dev/null

echo "Packaged ${release_dir}/${zip_name}"
