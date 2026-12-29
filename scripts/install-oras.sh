#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/.." && pwd)"

_caller_oras_version="${ORAS_VERSION:-}"
_caller_oras_url="${ORAS_URL:-}"
_caller_oras_sha256="${ORAS_SHA256:-}"

if [[ -z "${_caller_oras_version}" || -z "${_caller_oras_url}" || -z "${_caller_oras_sha256}" ]]; then
  if [[ -f "${repo_root}/config/marble.env" ]]; then
    # shellcheck disable=SC1091
    source "${repo_root}/config/marble.env"
  fi
fi

ORAS_VERSION="${_caller_oras_version:-${ORAS_VERSION:-}}"
ORAS_URL="${_caller_oras_url:-${ORAS_URL:-}}"
ORAS_SHA256="${_caller_oras_sha256:-${ORAS_SHA256:-}}"
ORAS_INSTALL_DIR="${ORAS_INSTALL_DIR:-/usr/local/bin}"

if [[ -z "${ORAS_VERSION}" || -z "${ORAS_URL}" || -z "${ORAS_SHA256}" ]]; then
  echo "::error::ORAS_VERSION, ORAS_URL, and ORAS_SHA256 must be set (via env or config/marble.env)" >&2
  exit 1
fi

if [[ ! "${ORAS_SHA256}" =~ ^[0-9a-fA-F]{64}$ ]]; then
  echo "::error::ORAS_SHA256 must be a 64-character hex digest, got '${ORAS_SHA256}'" >&2
  exit 1
fi

# Idempotent short-circuit if the requested version is already installed.
check_bin=""
if [[ -x "${ORAS_INSTALL_DIR}/oras" ]]; then
  check_bin="${ORAS_INSTALL_DIR}/oras"
elif [[ "${ORAS_INSTALL_DIR}" == "/usr/local/bin" ]] && command -v oras >/dev/null 2>&1; then
  check_bin="$(command -v oras)"
fi

if [[ -n "${check_bin}" ]]; then
  installed_ver="$("${check_bin}" version 2>/dev/null | awk '$1 == "Version:" { print $2; exit }' || true)"
  if [[ "${installed_ver}" == "${ORAS_VERSION}" || "${installed_ver}" == "v${ORAS_VERSION}" ]]; then
    echo "oras ${ORAS_VERSION} already installed (${check_bin})"
    exit 0
  fi
fi

tmp_dir="$(mktemp -d)"
cleanup() {
  if [[ -n "${tmp_dir:-}" && -d "${tmp_dir}" ]]; then
    rm -rf "${tmp_dir}" 2>/dev/null || true
  fi
}
trap cleanup EXIT

archive="${tmp_dir}/oras-${ORAS_VERSION}.tar.gz"
max_attempts=3
attempt=1
while true; do
  if curl --fail --location --show-error --output "${archive}" "${ORAS_URL}"; then
    break
  fi
  rm -f "${archive}"
  if (( attempt >= max_attempts )); then
    echo "::error::Failed to download ORAS ${ORAS_VERSION} from ${ORAS_URL} after ${max_attempts} attempts" >&2
    exit 1
  fi
  delay=$((attempt * 5))
  echo "::warning::ORAS download failed (attempt ${attempt}/${max_attempts}); retrying in ${delay}s" >&2
  sleep "${delay}"
  attempt=$((attempt + 1))
done

printf '%s  %s\n' "${ORAS_SHA256}" "${archive}" | sha256sum -c -
tar -xzf "${archive}" -C "${tmp_dir}" oras
if [[ ! -f "${tmp_dir}/oras" ]]; then
  echo "::error::Downloaded ORAS archive did not contain 'oras' binary" >&2
  exit 1
fi

use_sudo="false"
if [[ -d "${ORAS_INSTALL_DIR}" ]]; then
  if [[ ! -w "${ORAS_INSTALL_DIR}" ]]; then
    if command -v sudo >/dev/null 2>&1; then
      use_sudo="true"
    else
      echo "::error::ORAS_INSTALL_DIR (${ORAS_INSTALL_DIR}) is not writable and sudo is unavailable" >&2
      exit 1
    fi
  fi
else
  if ! mkdir -p "${ORAS_INSTALL_DIR}" 2>/dev/null; then
    if command -v sudo >/dev/null 2>&1; then
      use_sudo="true"
      sudo mkdir -p "${ORAS_INSTALL_DIR}"
    else
      echo "::error::Cannot create ORAS_INSTALL_DIR (${ORAS_INSTALL_DIR}) and sudo is unavailable" >&2
      exit 1
    fi
  fi
fi

if [[ "${use_sudo}" == "true" ]]; then
  sudo install -m 0755 "${tmp_dir}/oras" "${ORAS_INSTALL_DIR}/oras"
else
  install -m 0755 "${tmp_dir}/oras" "${ORAS_INSTALL_DIR}/oras"
fi

echo "Installed oras ${ORAS_VERSION} to ${ORAS_INSTALL_DIR}/oras"
