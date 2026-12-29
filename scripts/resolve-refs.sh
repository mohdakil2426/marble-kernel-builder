#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck disable=SC1091
source config/marble.env
# shellcheck disable=SC1091
source "${script_dir}/lib/git-common.sh"

MANAGER="${MANAGER:-none}"
MANAGER_REF="${MANAGER_REF:-}"
ENABLE_SUSFS="${ENABLE_SUSFS:-false}"
SUSFS_VERSION="${SUSFS_VERSION:-${SUSFS_VERSION_DEFAULT}}"
SUSFS_KERNEL_BRANCH="${SUSFS_KERNEL_BRANCH:-${SUSFS_KERNEL_BRANCH_DEFAULT}}"
SUSFS_REF="${SUSFS_REF:-}"
SUSFS_EXPECTED_VERSION="${SUSFS_EXPECTED_VERSION:-}"
KERNEL_DIR="${KERNEL_DIR:-kernel-source}"
RESOLVED_REFS_FILE="${RESOLVED_REFS_FILE:-release/resolved-refs.env}"
SUSFS_KEEP_CHECKOUT="${SUSFS_KEEP_CHECKOUT:-false}"

mkdir -p "$(dirname "${RESOLVED_REFS_FILE}")"

if [[ -n "${SOURCE_COMMIT:-}" && "${SOURCE_COMMIT}" =~ ^[0-9a-f]{40}$ ]]; then
  source_commit="${SOURCE_COMMIT}"
elif [[ -f "${KERNEL_DIR}/.marble-source-commit" ]]; then
  source_commit="$(tr -d '[:space:]' < "${KERNEL_DIR}/.marble-source-commit")"
else
  source_commit="$(git -C "${KERNEL_DIR}" rev-parse HEAD)"
fi
manager_repo=""
manager_effective_ref=""
manager_commit=""
manager_tag=""
manager_setup_path=""
susfs_effective_ref=""
susfs_commit=""
susfs_reported_version=""
susfs_url=""
susfs_dir=""

prefetched_json=""
if [[ -n "${PREFETCHED_REFS_JSON:-}" ]]; then
  prefetched_json="${PREFETCHED_REFS_JSON}"
elif [[ -n "${PREFETCHED_REFS_FILE:-}" && -f "${PREFETCHED_REFS_FILE}" ]]; then
  prefetched_json="$(cat "${PREFETCHED_REFS_FILE}")"
fi
if [[ -n "${prefetched_json}" ]]; then
  if ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"${prefetched_json}"; then
    echo "::warning::Ignoring invalid PREFETCHED_REFS_JSON/PREFETCHED_REFS_FILE; falling back to live resolution." >&2
    prefetched_json=""
  fi
fi

if [[ "${MANAGER}" != "none" ]]; then
  manager_repo="$(jq -r --arg manager "${MANAGER}" '.[$manager].repo' config/managers.json)"
  manager_default_ref="$(jq -r --arg manager "${MANAGER}" '.[$manager].default_ref' config/managers.json)"
  if [[ "${ENABLE_SUSFS}" == "true" ]]; then
    manager_susfs_repo="$(jq -r --arg manager "${MANAGER}" '.[$manager].susfs_repo // empty' config/managers.json)"
    if [[ -n "${manager_susfs_repo}" ]]; then
      manager_repo="${manager_susfs_repo}"
    fi
    manager_default_ref="$(jq -r --arg manager "${MANAGER}" '.[$manager].susfs_ref' config/managers.json)"
  fi
  manager_effective_ref="${MANAGER_REF:-${manager_default_ref}}"
  manager_setup_path="$(jq -r --arg manager "${MANAGER}" '.[$manager].setup_path' config/managers.json)"

  manager_prefetched="false"
  if [[ -n "${prefetched_json}" ]]; then
    mgr_key="${MANAGER}:plain"
    if [[ "${ENABLE_SUSFS}" == "true" ]]; then
      mgr_key="${MANAGER}:susfs"
    fi
    pf_repo="$(jq -r --arg k "${mgr_key}" 'if (.managers | type) == "object" and (.managers[$k] | type) == "object" then .managers[$k].manager_repo // "" else "" end' <<<"${prefetched_json}" 2>/dev/null || true)"
    pf_ref="$(jq -r --arg k "${mgr_key}" 'if (.managers | type) == "object" and (.managers[$k] | type) == "object" then .managers[$k].manager_ref // "" else "" end' <<<"${prefetched_json}" 2>/dev/null || true)"
    pf_commit="$(jq -r --arg k "${mgr_key}" 'if (.managers | type) == "object" and (.managers[$k] | type) == "object" then .managers[$k].manager_commit // "" else "" end' <<<"${prefetched_json}" 2>/dev/null || true)"
    pf_tag="$(jq -r --arg k "${mgr_key}" 'if (.managers | type) == "object" and (.managers[$k] | type) == "object" then .managers[$k].manager_tag // "" else "" end' <<<"${prefetched_json}" 2>/dev/null || true)"
    pf_setup_path="$(jq -r --arg k "${mgr_key}" 'if (.managers | type) == "object" and (.managers[$k] | type) == "object" then .managers[$k].manager_setup_path // "" else "" end' <<<"${prefetched_json}" 2>/dev/null || true)"

    if [[ -n "${pf_commit}" \
      && ( -z "${pf_repo}" || "${pf_repo}" == "${manager_repo}" ) \
      && ( -z "${pf_ref}" || "${pf_ref}" == "${manager_effective_ref}" ) ]]; then
      [[ -n "${pf_repo}" ]] && manager_repo="${pf_repo}"
      [[ -n "${pf_ref}" ]] && manager_effective_ref="${pf_ref}"
      manager_commit="${pf_commit}"
      manager_tag="${pf_tag}"
      [[ -n "${pf_setup_path}" ]] && manager_setup_path="${pf_setup_path}"
      manager_prefetched="true"
      echo "Reusing prefetched ref for ${mgr_key}: ${manager_repo}@${manager_effective_ref} (${manager_commit})"
    fi
  fi

  if [[ "${manager_prefetched}" != "true" ]]; then
    resolved_mgr="$(resolve_commit_and_tag "${manager_repo}" "${manager_effective_ref}")"
    manager_commit="$(printf '%s\n' "${resolved_mgr}" | sed -n '1p')"
    manager_tag="$(printf '%s\n' "${resolved_mgr}" | sed -n '2p')"
  fi
fi

if [[ "${ENABLE_SUSFS}" == "true" ]]; then
  if [[ "${SUSFS_VERSION}" == "latest" ]]; then
    susfs_effective_ref="${SUSFS_KERNEL_BRANCH}"
  elif [[ "${SUSFS_VERSION}" == "custom" ]]; then
    susfs_effective_ref="${SUSFS_REF}"
  else
    susfs_effective_ref="$(jq -r --arg branch "${SUSFS_KERNEL_BRANCH}" --arg version "${SUSFS_VERSION}" '.[$branch][$version].ref // empty' config/susfs-refs.json)"
    if [[ -z "${susfs_effective_ref}" ]]; then
      echo "::error::No SUSFS preset for ${SUSFS_KERNEL_BRANCH} ${SUSFS_VERSION}" >&2
      exit 1
    fi
  fi

  validate_git_ref "${susfs_effective_ref}" "SUSFS_REF"

  susfs_prefetched="false"
  if [[ -n "${prefetched_json}" ]]; then
    pf_susfs_ref="$(jq -r 'if (.susfs | type) == "object" then .susfs.susfs_ref // "" else "" end' <<<"${prefetched_json}" 2>/dev/null || true)"
    pf_susfs_commit="$(jq -r 'if (.susfs | type) == "object" then .susfs.susfs_commit // "" else "" end' <<<"${prefetched_json}" 2>/dev/null || true)"
    pf_susfs_reported_version="$(jq -r 'if (.susfs | type) == "object" then .susfs.susfs_reported_version // "" else "" end' <<<"${prefetched_json}" 2>/dev/null || true)"
    pf_susfs_url="$(jq -r 'if (.susfs | type) == "object" then .susfs.susfs_url // "" else "" end' <<<"${prefetched_json}" 2>/dev/null || true)"
    pf_susfs_dir="$(jq -r 'if (.susfs | type) == "object" then .susfs.susfs_dir // "" else "" end' <<<"${prefetched_json}" 2>/dev/null || true)"
    pf_susfs_branch="$(jq -r 'if (.susfs | type) == "object" then .susfs.susfs_kernel_branch // "" else "" end' <<<"${prefetched_json}" 2>/dev/null || true)"
    pf_susfs_version="$(jq -r 'if (.susfs | type) == "object" then .susfs.susfs_version // "" else "" end' <<<"${prefetched_json}" 2>/dev/null || true)"

    if [[ -n "${pf_susfs_commit}" && -n "${pf_susfs_ref}" && "${pf_susfs_ref}" == "${susfs_effective_ref}" \
      && ( -z "${pf_susfs_branch}" || "${pf_susfs_branch}" == "${SUSFS_KERNEL_BRANCH}" ) \
      && ( -z "${pf_susfs_version}" || "${pf_susfs_version}" == "${SUSFS_VERSION}" ) ]]; then
      susfs_effective_ref="${pf_susfs_ref}"
      susfs_commit="${pf_susfs_commit}"
      susfs_reported_version="${pf_susfs_reported_version}"
      susfs_url="${pf_susfs_url:-https://gitlab.com/simonpunk/susfs4ksu/-/commit/${susfs_commit}}"
      if [[ -n "${pf_susfs_dir}" ]]; then
        susfs_dir="${pf_susfs_dir}"
      elif [[ -n "${SUSFS_DIR:-}" && -d "${SUSFS_DIR}" ]]; then
        susfs_dir="${SUSFS_DIR}"
      fi
      if [[ -n "${susfs_dir}" && -n "${GITHUB_ENV:-}" && -f "${GITHUB_ENV}" ]]; then
        echo "susfs_dir=${susfs_dir}" >> "${GITHUB_ENV}"
      fi
      susfs_prefetched="true"
      echo "Reusing prefetched SUSFS ref: ${susfs_effective_ref} (${susfs_commit})"
    fi
  fi

  if [[ "${susfs_prefetched}" != "true" ]]; then
    if [[ "${SUSFS_KEEP_CHECKOUT}" == "true" ]]; then
      checkout_dir="${SUSFS_CHECKOUT_DIR:-${RUNNER_TEMP:-/tmp}/susfs4ksu-${GITHUB_RUN_ID:-$$}}"
    else
      checkout_dir="$(mktemp -d)"
      trap 'cleanup_dir "${checkout_dir}"' EXIT
    fi

    clone_susfs_checkout "${SUSFS_REPO}" "${checkout_dir}" "${susfs_effective_ref}"
    susfs_commit="$(git -C "${checkout_dir}" rev-parse HEAD)"
    susfs_reported_version="$(
      find "${checkout_dir}/kernel_patches" -path '*/include/linux/susfs.h' -type f -print0 2>/dev/null |
        xargs -0 -r grep -hoE 'SUSFS_VERSION[[:space:]]+"v[0-9]+\.[0-9]+\.[0-9]+"' 2>/dev/null |
        head -n1 |
        sed -E 's/.*"(v[^"]+)".*/\1/' || true
    )"

    if [[ "${SUSFS_KEEP_CHECKOUT}" == "true" ]]; then
      susfs_dir="${checkout_dir}"
      if [[ -n "${GITHUB_ENV:-}" && -f "${GITHUB_ENV}" ]]; then
        echo "susfs_dir=${susfs_dir}" >> "${GITHUB_ENV}"
      fi
    else
      cleanup_dir "${checkout_dir}"
      trap - EXIT
      checkout_dir=""
    fi

    susfs_url="https://gitlab.com/simonpunk/susfs4ksu/-/commit/${susfs_commit}"
  fi

  expected="${SUSFS_EXPECTED_VERSION}"
  if [[ -z "${expected}" && "${SUSFS_VERSION}" != "custom" && "${SUSFS_VERSION}" != "latest" ]]; then
    expected="${SUSFS_VERSION}"
  fi
  if [[ -n "${expected}" && "${susfs_reported_version}" != "${expected}" ]]; then
    echo "::error::SUSFS version mismatch. Expected ${expected}, got ${susfs_reported_version:-unknown}" >&2
    exit 1
  fi
fi

{
  echo "source_commit=${source_commit}"
  echo "manager=${MANAGER}"
  echo "manager_repo=${manager_repo}"
  echo "manager_ref=${manager_effective_ref}"
  echo "manager_commit=${manager_commit}"
  echo "manager_tag=${manager_tag}"
  echo "manager_setup_path=${manager_setup_path}"
  echo "enable_susfs=${ENABLE_SUSFS}"
  echo "susfs_version=${SUSFS_VERSION}"
  echo "susfs_kernel_branch=${SUSFS_KERNEL_BRANCH}"
  echo "susfs_ref=${susfs_effective_ref}"
  echo "susfs_commit=${susfs_commit}"
  echo "susfs_reported_version=${susfs_reported_version}"
  echo "susfs_url=${susfs_url}"
  echo "susfs_dir=${susfs_dir}"
} | tee "${RESOLVED_REFS_FILE}"
