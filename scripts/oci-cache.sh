#!/usr/bin/env bash
set -euo pipefail

subcmd="${1:-}"
if [[ -z "${subcmd}" ]]; then
  echo "::error::Usage: $0 <restore|save|pack|tag>" >&2
  exit 1
fi

CACHE_IMAGE="${CACHE_IMAGE:-}"
CACHE_IMAGE="${CACHE_IMAGE,,}"
CACHE_TAG="${CACHE_TAG:-}"
CACHE_FALLBACK_TAG="${CACHE_FALLBACK_TAG:-}"
CACHE_DIR_PATH="${CACHE_DIR_PATH:-}"
ARCHIVE_OUT="${ARCHIVE_OUT:-}"
SOURCE_URL="${SOURCE_URL:-}"
GHCR_TOKEN="${GHCR_TOKEN:-${GITHUB_TOKEN:-}}"
GHCR_USER="${GHCR_USER:-${GITHUB_ACTOR:-x-access-token}}"
SKIP_LOGIN="${SKIP_LOGIN:-false}"

sanitize_segment() {
  local raw="${1:-}"
  LC_ALL=C printf '%s' "${raw}" | LC_ALL=C tr -c 'A-Za-z0-9_.-' '-' | sed -E 's/^[.-]+//; s/[.-]+$//'
}

short_sha8() {
  printf '%s' "${1}" | sha256sum | cut -c1-8
}

sanitize_tag() {
  local raw="${1:-}"
  local cleaned
  cleaned="$(sanitize_segment "${raw}")"
  if (( ${#cleaned} <= 120 )); then
    printf '%s' "${cleaned}"
    return 0
  fi

  local hash_tail
  hash_tail="$(short_sha8 "${cleaned}")"
  local suffix=""
  if [[ "${cleaned}" == *-* ]]; then
    local last_seg="${cleaned##*-}"
    if [[ -n "${last_seg}" && ${#last_seg} -le 40 ]]; then
      suffix="-${last_seg}"
    fi
  fi

  local prefix_budget=$((120 - 1 - ${#hash_tail} - ${#suffix}))
  if (( prefix_budget < 1 )); then
    prefix_budget=$((120 - 1 - ${#hash_tail}))
    suffix=""
  fi
  local prefix="${cleaned:0:${prefix_budget}}"
  prefix="$(printf '%s' "${prefix}" | sed -E 's/[.-]+$//')"
  printf '%s' "${prefix}-${hash_tail}${suffix}"
}

build_oci_tag() {
  local kind toolchain lto kernel_source repo_slug source_ref default_ref defconfig_hash
  kind="$(sanitize_segment "${CACHE_KIND:-cache}")"
  toolchain="$(sanitize_segment "${TOOLCHAIN_ID:-}")"
  lto="$(sanitize_segment "${LTO_MODE:-}")"
  kernel_source="$(sanitize_segment "${KERNEL_SOURCE:-}")"
  repo_slug="$(sanitize_segment "${SOURCE_REPO_SLUG:-}")"
  source_ref="${SOURCE_REF:-}"
  default_ref="${DEFAULT_REF:-}"
  defconfig_hash="$(sanitize_segment "${DEFCONFIG_HASH:-}")"

  local ref_seg=""
  if [[ -n "${source_ref}" && "${source_ref}" != "${default_ref}" ]]; then
    ref_seg="$(sanitize_segment "${source_ref}")"
  fi

  local parts=()
  [[ -n "${kind}" ]] && parts+=("${kind}")
  [[ -n "${toolchain}" ]] && parts+=("${toolchain}")
  [[ -n "${lto}" ]] && parts+=("lto-${lto}")
  [[ -n "${kernel_source}" ]] && parts+=("${kernel_source}")
  [[ -n "${ref_seg}" ]] && parts+=("${ref_seg}")
  [[ -n "${repo_slug}" ]] && parts+=("${repo_slug}")

  local body=""
  local part
  for part in "${parts[@]}"; do
    if [[ -z "${body}" ]]; then
      body="${part}"
    else
      body+="-${part}"
    fi
  done

  if [[ -z "${body}" && -z "${defconfig_hash}" ]]; then
    echo "::error::tag subcommand produced an empty tag (provide CACHE_KIND/KERNEL_SOURCE/DEFCONFIG_HASH)" >&2
    return 1
  fi

  if [[ -z "${defconfig_hash}" ]]; then
    sanitize_tag "${body}"
    printf '\n'
    return 0
  fi

  local suffix="-${defconfig_hash}"
  local full="${body:+${body}}${suffix}"
  if [[ -z "${body}" ]]; then
    sanitize_tag "${defconfig_hash}"
    printf '\n'
    return 0
  fi

  if (( ${#full} <= 120 )); then
    printf '%s\n' "${full}"
    return 0
  fi

  local max_body=$((120 - ${#suffix}))
  if (( max_body < 10 )); then
    echo "::error::DEFCONFIG_HASH is too long to fit inside a 120-char OCI tag" >&2
    return 1
  fi

  local body_hash
  body_hash="$(short_sha8 "${body}")"
  local keep=$((max_body - 1 - ${#body_hash}))
  local trimmed=""
  if (( keep > 0 )); then
    trimmed="${body:0:${keep}}"
    trimmed="$(printf '%s' "${trimmed}" | sed -E 's/[.-]+$//')"
  fi
  if [[ -n "${trimmed}" ]]; then
    printf '%s\n' "${trimmed}-${body_hash}${suffix}"
  else
    printf '%s\n' "${body_hash}${suffix}"
  fi
}

emit_outputs() {
  local hit="$1"
  local tier="$2"
  echo "cache_hit=${hit}"
  echo "cache_restore_tier=${tier}"
  if [[ -n "${GITHUB_OUTPUT:-}" && "${GITHUB_OUTPUT}" != "/dev/null" ]]; then
    if [[ -e "${GITHUB_OUTPUT}" || -d "$(dirname "${GITHUB_OUTPUT}")" ]]; then
      {
        echo "cache_hit=${hit}"
        echo "cache_restore_tier=${tier}"
      } >> "${GITHUB_OUTPUT}"
    fi
  fi
}

dir_has_entries() {
  local dir="$1"
  [[ -d "${dir}" && -n "$(find "${dir}" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null || true)" ]]
}

is_transient_oras_error() {
  local err_file="$1"
  grep -Eqi '(^|[^0-9])(429|500|502|503|504)([^0-9]|$)|too many requests|internal server error|bad gateway|service unavailable|gateway timeout|timeout|timed out|deadline exceeded|connection reset|connection refused|broken pipe|unexpected eof|\beof\b|temporary failure|network is unreachable|no such host|tls|x509|handshake' "${err_file}"
}

is_not_found_oras_error() {
  local err_file="$1"
  grep -Eqi 'not found|manifest unknown|name unknown|(^|[^0-9])404([^0-9]|$)' "${err_file}"
}

pack_dir() {
  local src_dir="$1"
  local dest_archive="$2"
  if ! dir_has_entries "${src_dir}"; then
    rm -f "${dest_archive}"
    echo "Cache directory is missing or empty (${src_dir}); skipping pack."
    return 0
  fi
  mkdir -p "$(dirname "${dest_archive}")"
  local tmp_archive
  tmp_archive="$(mktemp "$(dirname "${dest_archive}")/.pack.XXXXXX")"
  # Use -I 'zstd -1 -T0' for multi-threaded zstd compression (GNU tar -T means --files-from).
  if ! tar -I 'zstd -1 -T0' -cf "${tmp_archive}" -C "${src_dir}" .; then
    rm -f "${tmp_archive}" "${dest_archive}"
    echo "::error::Failed to pack ${src_dir} into ${dest_archive}" >&2
    return 1
  fi
  mv -f "${tmp_archive}" "${dest_archive}"
  echo "Packed ${src_dir} -> ${dest_archive}"
  return 0
}

logged_in="false"
login_registry=""
tmp_dir=""

cleanup() {
  if [[ "${logged_in}" == "true" && -n "${login_registry}" ]]; then
    oras logout "${login_registry}" >/dev/null 2>&1 || true
  fi
  if [[ -n "${tmp_dir}" && -d "${tmp_dir}" ]]; then
    rm -rf "${tmp_dir}" 2>/dev/null || true
  fi
}
trap cleanup EXIT

ghcr_login() {
  local required="${1:-true}"
  [[ "${SKIP_LOGIN}" == "true" ]] && return 0
  [[ -n "${GHCR_TOKEN}" ]] || return 0
  local registry="ghcr.io"
  if [[ "${CACHE_IMAGE}" == */* ]]; then
    registry="${CACHE_IMAGE%%/*}"
  fi
  if printf '%s' "${GHCR_TOKEN}" | oras login "${registry}" -u "${GHCR_USER}" --password-stdin >/dev/null; then
    logged_in="true"
    login_registry="${registry}"
    return 0
  fi
  if [[ "${required}" == "true" ]]; then
    echo "::error::Failed to authenticate to ${registry} with ORAS" >&2
    return 1
  fi
  echo "::warning::ORAS login to ${registry} failed; attempting anonymous pull." >&2
  return 0
}

oras_push_with_retry() {
  local max_attempts=3
  local attempt=1
  local err_file="${tmp_dir}/push.err"
  local rc=0

  while true; do
    : > "${err_file}"
    if oras push "$@" 2>"${err_file}"; then
      cat "${err_file}" >&2
      return 0
    else
      rc=$?
    fi
    cat "${err_file}" >&2
    if (( attempt >= max_attempts )) || ! is_transient_oras_error "${err_file}"; then
      return "${rc}"
    fi
    local delay=$((attempt * 5))
    echo "::warning::ORAS push failed transiently (attempt ${attempt}/${max_attempts}); retrying in ${delay}s" >&2
    sleep "${delay}"
    attempt=$((attempt + 1))
  done
}

install_extracted_dir() {
  local extract_dir="$1"
  local target_dir="${2%/}"
  if [[ -z "${target_dir}" ]]; then
    echo "::error::Refusing to extract cache into root or empty path" >&2
    return 1
  fi

  local parent_dir
  parent_dir="$(dirname "${target_dir}")"
  mkdir -p "${parent_dir}"

  local staged_dest="${parent_dir}/.marble-cache-stage.$$"
  local old_dest="${parent_dir}/.marble-cache-old.$$"
  rm -rf "${staged_dest}" "${old_dest}"

  if ! mv "${extract_dir}" "${staged_dest}" 2>/dev/null; then
    mkdir -p "${staged_dest}"
    if ! cp -a "${extract_dir}/." "${staged_dest}/"; then
      rm -rf "${staged_dest}"
      echo "::warning::Failed to stage extracted cache into ${staged_dest}." >&2
      return 1
    fi
  fi

  if [[ -e "${target_dir}" ]]; then
    if ! mv "${target_dir}" "${old_dest}"; then
      rm -rf "${staged_dest}"
      echo "::warning::Failed to swap existing cache directory ${target_dir}." >&2
      return 1
    fi
  fi

  if mv "${staged_dest}" "${target_dir}"; then
    rm -rf "${old_dest}"
    return 0
  fi

  if [[ -e "${old_dest}" && ! -e "${target_dir}" ]]; then
    mv "${old_dest}" "${target_dir}" || true
  fi
  rm -rf "${staged_dest}"
  echo "::warning::Failed to move extracted cache into ${target_dir}." >&2
  return 1
}

exact_tag="$(sanitize_tag "${CACHE_TAG}")"
fallback_tag="$(sanitize_tag "${CACHE_FALLBACK_TAG}")"

case "${subcmd}" in
  tag)
    build_oci_tag
    ;;

  pack)
    if [[ -z "${CACHE_DIR_PATH}" || -z "${ARCHIVE_OUT}" ]]; then
      echo "::error::pack requires CACHE_DIR_PATH and ARCHIVE_OUT" >&2
      exit 1
    fi
    pack_dir "${CACHE_DIR_PATH}" "${ARCHIVE_OUT}"
    ;;

  restore)
    if ! command -v oras >/dev/null 2>&1; then
      echo "::warning::oras CLI not found; treating OCI cache as miss." >&2
      emit_outputs "false" "miss"
      exit 0
    fi
    if [[ -z "${CACHE_IMAGE}" || -z "${exact_tag}" || -z "${CACHE_DIR_PATH}" ]]; then
      echo "::warning::CACHE_IMAGE, CACHE_TAG, or CACHE_DIR_PATH missing; treating OCI cache as miss." >&2
      emit_outputs "false" "miss"
      exit 0
    fi

    ghcr_login "false" || true
    tmp_dir="$(mktemp -d)"

    try_pull_and_extract() {
      local tag="$1"
      local pull_dir="${tmp_dir}/pull"
      local extract_dir="${tmp_dir}/extract"
      local err_file="${tmp_dir}/pull.err"
      local max_attempts=3
      local attempt=1

      while true; do
        rm -rf "${pull_dir}"
        mkdir -p "${pull_dir}"
        : > "${err_file}"
        if oras pull "${CACHE_IMAGE}:${tag}" -o "${pull_dir}" >/dev/null 2>"${err_file}"; then
          break
        fi
        if is_not_found_oras_error "${err_file}"; then
          return 1
        fi
        if (( attempt < max_attempts )) && is_transient_oras_error "${err_file}"; then
          local delay=$((attempt * 5))
          echo "::warning::ORAS pull transient failure for ${CACHE_IMAGE}:${tag} (attempt ${attempt}/${max_attempts}); retrying in ${delay}s" >&2
          sleep "${delay}"
          attempt=$((attempt + 1))
          continue
        fi
        local err_summary
        err_summary="$(tr '\n' ' ' < "${err_file}" | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//' | cut -c1-400)"
        echo "::warning::ORAS pull failed for ${CACHE_IMAGE}:${tag}: ${err_summary:-unknown error}" >&2
        return 1
      done

      local archives=()
      mapfile -t archives < <(find "${pull_dir}" -maxdepth 2 -type f -name '*.tar.zst' | sort)
      if (( ${#archives[@]} == 0 )); then
        echo "::warning::OCI artifact ${CACHE_IMAGE}:${tag} contained no *.tar.zst archive." >&2
        return 1
      fi
      if (( ${#archives[@]} > 1 )); then
        echo "::warning::OCI artifact ${CACHE_IMAGE}:${tag} contained ${#archives[@]} *.tar.zst archives; refusing ambiguous extract." >&2
        return 1
      fi

      local archive="${archives[0]}"
      rm -rf "${extract_dir}"
      mkdir -p "${extract_dir}"
      if ! tar --zstd -xf "${archive}" -C "${extract_dir}"; then
        echo "::warning::Failed to extract ${archive} into staging directory." >&2
        rm -rf "${extract_dir}"
        return 1
      fi
      if ! install_extracted_dir "${extract_dir}" "${CACHE_DIR_PATH}"; then
        rm -rf "${extract_dir}"
        return 1
      fi
      return 0
    }

    if try_pull_and_extract "${exact_tag}"; then
      emit_outputs "true" "exact"
    elif [[ -n "${fallback_tag}" && "${fallback_tag}" != "${exact_tag}" ]] && try_pull_and_extract "${fallback_tag}"; then
      emit_outputs "false" "fallback"
    else
      emit_outputs "false" "miss"
    fi
    ;;

  save)
    if ! command -v oras >/dev/null 2>&1; then
      echo "::error::oras CLI not found; cannot push OCI cache." >&2
      exit 1
    fi
    if [[ -z "${CACHE_IMAGE}" || -z "${exact_tag}" ]]; then
      echo "::error::save requires CACHE_IMAGE and CACHE_TAG" >&2
      exit 1
    fi

    tmp_dir="$(mktemp -d)"
    archive=""
    if [[ -n "${ARCHIVE_OUT}" && -s "${ARCHIVE_OUT}" ]]; then
      archive="${ARCHIVE_OUT}"
    elif [[ -n "${CACHE_DIR_PATH}" ]]; then
      candidate="${tmp_dir}/cache.tar.zst"
      pack_dir "${CACHE_DIR_PATH}" "${candidate}"
      if [[ -s "${candidate}" ]]; then
        archive="${candidate}"
      fi
    fi

    if [[ -z "${archive}" || ! -s "${archive}" ]]; then
      echo "No cache archive or non-empty directory to save; skipping OCI push."
      exit 0
    fi

    ghcr_login "true"

    push_dir="$(dirname "${archive}")"
    push_file="$(basename "${archive}")"
    push_args=("${CACHE_IMAGE}:${exact_tag}")
    if [[ -n "${SOURCE_URL}" ]]; then
      push_args+=(--annotation "org.opencontainers.image.source=${SOURCE_URL}")
    fi
    push_args+=("${push_file}:application/vnd.oci.image.layer.v1.tar+zstd")

    pushd "${push_dir}" >/dev/null
    oras_push_with_retry "${push_args[@]}"
    popd >/dev/null
    echo "Pushed ${CACHE_IMAGE}:${exact_tag}"
    ;;

  *)
    echo "::error::Unsupported subcommand '${subcmd}' (expected restore, save, pack, or tag)" >&2
    exit 1
    ;;
esac
