#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck disable=SC1091
source config/marble.env
# shellcheck disable=SC1091
source "${script_dir}/lib/git-common.sh"

UNIQUE_MANAGERS="${UNIQUE_MANAGERS:-}"
HAS_SUSFS="${HAS_SUSFS:-false}"
SUSFS_VERSION="${SUSFS_VERSION:-${SUSFS_VERSION_DEFAULT}}"
SUSFS_KERNEL_BRANCH="${SUSFS_KERNEL_BRANCH:-${SUSFS_KERNEL_BRANCH_DEFAULT}}"
SUSFS_KERNEL_BRANCHES="${SUSFS_KERNEL_BRANCHES:-}"
SUSFS_REF="${SUSFS_REF:-}"
SUSFS_EXPECTED_VERSION="${SUSFS_EXPECTED_VERSION:-}"
OUT_JSON="${OUT_JSON:-release/prefetched-refs.json}"
SUSFS_BUNDLE_OUT="${SUSFS_BUNDLE_OUT:-release/susfs4ksu-bundle.tar.gz}"

tmp_json="$(mktemp)"
checkout_dir=""
cleanup_all() {
  rm -f "${tmp_json}" 2>/dev/null || true
  if [[ -n "${checkout_dir}" ]]; then
    cleanup_dir "${checkout_dir}"
  fi
}
trap cleanup_all EXIT

printf '{"managers":{},"susfs_by_branch":{}}\n' > "${tmp_json}"

record_manager() {
  local key="$1"
  local repo="$2"
  local ref="$3"
  local commit="$4"
  local tag="$5"
  local setup_path="$6"
  local updated
  updated="$(jq -c \
    --arg key "${key}" \
    --arg repo "${repo}" \
    --arg ref "${ref}" \
    --arg commit "${commit}" \
    --arg tag "${tag}" \
    --arg setup_path "${setup_path}" \
    '.managers[$key] = {
      manager_repo: $repo,
      manager_ref: $ref,
      manager_commit: $commit,
      manager_tag: $tag,
      manager_setup_path: $setup_path
    }' "${tmp_json}")"
  printf '%s\n' "${updated}" > "${tmp_json}"
}

seen_managers=","
IFS=',' read -r -a raw_managers <<< "${UNIQUE_MANAGERS}"
for raw_mgr in "${raw_managers[@]}"; do
  manager="$(printf '%s' "${raw_mgr}" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
  [[ -z "${manager}" || "${manager}" == "none" ]] && continue
  if [[ "${seen_managers}" == *",${manager},"* ]]; then
    continue
  fi
  seen_managers+="${manager},"

  if ! jq -e --arg manager "${manager}" 'has($manager)' config/managers.json >/dev/null; then
    echo "::error::Unknown manager in UNIQUE_MANAGERS: ${manager}" >&2
    exit 1
  fi

  plain_repo="$(jq -r --arg manager "${manager}" '.[$manager].repo' config/managers.json)"
  plain_ref="$(jq -r --arg manager "${manager}" '.[$manager].default_ref' config/managers.json)"
  setup_path="$(jq -r --arg manager "${manager}" '.[$manager].setup_path' config/managers.json)"
  supports_susfs="$(jq -r --arg manager "${manager}" '.[$manager].supports_susfs // false' config/managers.json)"
  susfs_mgr_ref="$(jq -r --arg manager "${manager}" '.[$manager].susfs_ref // ""' config/managers.json)"

  if [[ "${HAS_SUSFS}" == "true" && "${supports_susfs}" == "true" && -n "${susfs_mgr_ref}" ]]; then
    # When SUSFS is enabled for a SUSFS-capable manager, matrix builds only consume <manager>:susfs.
    susfs_mgr_repo="$(jq -r --arg manager "${manager}" '.[$manager].susfs_repo // ""' config/managers.json)"
    if [[ -z "${susfs_mgr_repo}" ]]; then
      susfs_mgr_repo="${plain_repo}"
    fi
    resolved_susfs="$(resolve_commit_and_tag "${susfs_mgr_repo}" "${susfs_mgr_ref}")"
    susfs_mgr_commit="$(printf '%s\n' "${resolved_susfs}" | sed -n '1p')"
    susfs_mgr_tag="$(printf '%s\n' "${resolved_susfs}" | sed -n '2p')"
    record_manager "${manager}:susfs" "${susfs_mgr_repo}" "${susfs_mgr_ref}" "${susfs_mgr_commit}" "${susfs_mgr_tag}" "${setup_path}"
    echo "Resolved ${manager}:susfs -> ${susfs_mgr_repo}@${susfs_mgr_ref} (${susfs_mgr_commit})"
  else
    resolved_plain="$(resolve_commit_and_tag "${plain_repo}" "${plain_ref}")"
    plain_commit="$(printf '%s\n' "${resolved_plain}" | sed -n '1p')"
    plain_tag="$(printf '%s\n' "${resolved_plain}" | sed -n '2p')"
    record_manager "${manager}:plain" "${plain_repo}" "${plain_ref}" "${plain_commit}" "${plain_tag}" "${setup_path}"
    echo "Resolved ${manager}:plain -> ${plain_repo}@${plain_ref} (${plain_commit})"
  fi
done

susfs_bundle_ready="false"
susfs_bundle_branches=""
if [[ "${HAS_SUSFS}" == "true" ]]; then
  branch_csv="${SUSFS_KERNEL_BRANCHES:-${SUSFS_KERNEL_BRANCH}}"
  declare -a branches=()
  seen_branches=","
  IFS=',' read -r -a raw_branches <<< "${branch_csv}"
  for raw_branch in "${raw_branches[@]}"; do
    branch="$(printf '%s' "${raw_branch}" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
    [[ -z "${branch}" ]] && continue
    if [[ "${seen_branches}" == *",${branch},"* ]]; then
      continue
    fi
    seen_branches+="${branch},"
    branches+=("${branch}")
  done
  if [[ "${#branches[@]}" -eq 0 ]]; then
    branches=("${SUSFS_KERNEL_BRANCH}")
  fi
  if [[ "${SUSFS_VERSION}" == "custom" && "${#branches[@]}" -gt 1 ]]; then
    echo "::error::custom SUSFS_VERSION requires a single SUSFS_KERNEL_BRANCH (got ${branch_csv})" >&2
    exit 1
  fi

  bundle_dir="$(dirname "${SUSFS_BUNDLE_OUT}")"
  mkdir -p "${bundle_dir}"
  default_susfs_branch=""

  for branch in "${branches[@]}"; do
    if [[ "${SUSFS_VERSION}" == "latest" ]]; then
      susfs_effective_ref="${branch}"
    elif [[ "${SUSFS_VERSION}" == "custom" ]]; then
      susfs_effective_ref="${SUSFS_REF}"
    else
      susfs_effective_ref="$(jq -r --arg branch "${branch}" --arg version "${SUSFS_VERSION}" '.[$branch][$version].ref // empty' config/susfs-refs.json)"
      if [[ -z "${susfs_effective_ref}" ]]; then
        echo "::error::No SUSFS preset for ${branch} ${SUSFS_VERSION}" >&2
        exit 1
      fi
    fi

    validate_git_ref "${susfs_effective_ref}" "SUSFS_REF"

    checkout_dir="$(mktemp -d)"
    clone_susfs_checkout "${SUSFS_REPO}" "${checkout_dir}" "${susfs_effective_ref}"
    susfs_commit="$(git -C "${checkout_dir}" rev-parse HEAD)"
    susfs_reported_version="$(
      find "${checkout_dir}/kernel_patches" -path '*/include/linux/susfs.h' -type f -print0 2>/dev/null |
        xargs -0 -r grep -hoE 'SUSFS_VERSION[[:space:]]+"v[0-9]+\.[0-9]+\.[0-9]+"' 2>/dev/null |
        head -n1 |
        sed -E 's/.*"(v[^"]+)".*/\1/' || true
    )"

    expected="${SUSFS_EXPECTED_VERSION}"
    if [[ -z "${expected}" && "${SUSFS_VERSION}" != "custom" && "${SUSFS_VERSION}" != "latest" ]]; then
      expected="${SUSFS_VERSION}"
    fi
    if [[ -n "${expected}" && "${susfs_reported_version}" != "${expected}" ]]; then
      echo "::error::SUSFS version mismatch for ${branch}. Expected ${expected}, got ${susfs_reported_version:-unknown}" >&2
      exit 1
    fi

    printf '%s\n' "${susfs_commit}" > "${checkout_dir}/.susfs-commit"
    branch_bundle="${bundle_dir}/susfs4ksu-bundle-${branch}.tar.gz"
    tar -czf "${branch_bundle}" -C "${checkout_dir}" kernel_patches .susfs-commit
    if [[ "${#branches[@]}" -eq 1 && "${branch_bundle}" != "${SUSFS_BUNDLE_OUT}" ]]; then
      cp -f "${branch_bundle}" "${SUSFS_BUNDLE_OUT}"
    fi
    susfs_bundle_ready="true"
    if [[ -n "${susfs_bundle_branches}" ]]; then
      susfs_bundle_branches+=","
    fi
    susfs_bundle_branches+="${branch}"

    cleanup_dir "${checkout_dir}"
    checkout_dir=""

    susfs_url="https://gitlab.com/simonpunk/susfs4ksu/-/commit/${susfs_commit}"
    updated="$(jq -c \
      --arg version "${SUSFS_VERSION}" \
      --arg branch "${branch}" \
      --arg ref "${susfs_effective_ref}" \
      --arg commit "${susfs_commit}" \
      --arg reported "${susfs_reported_version}" \
      --arg url "${susfs_url}" \
      '.susfs_by_branch[$branch] = {
        susfs_version: $version,
        susfs_kernel_branch: $branch,
        susfs_ref: $ref,
        susfs_commit: $commit,
        susfs_reported_version: $reported,
        susfs_url: $url
      }' "${tmp_json}")"
    printf '%s\n' "${updated}" > "${tmp_json}"

    if [[ -z "${default_susfs_branch}" || "${branch}" == "${SUSFS_KERNEL_BRANCH}" ]]; then
      default_susfs_branch="${branch}"
    fi
    echo "Resolved SUSFS [${branch}] ${susfs_effective_ref} (${susfs_commit}, version=${susfs_reported_version:-unknown}) -> ${branch_bundle}"
  done

  if [[ -n "${default_susfs_branch}" ]]; then
    updated="$(jq -c --arg branch "${default_susfs_branch}" '.susfs = .susfs_by_branch[$branch]' "${tmp_json}")"
    printf '%s\n' "${updated}" > "${tmp_json}"
  fi
fi

mkdir -p "$(dirname "${OUT_JSON}")"
compact_json="$(jq -c . "${tmp_json}")"
printf '%s\n' "${compact_json}" > "${OUT_JSON}"

if [[ -n "${GITHUB_OUTPUT:-}" && "${GITHUB_OUTPUT}" != "/dev/null" && -e "${GITHUB_OUTPUT}" ]]; then
  {
    echo "prefetched_refs_json=${compact_json}"
    echo "susfs_bundle_ready=${susfs_bundle_ready}"
    echo "susfs_bundle_branches=${susfs_bundle_branches}"
  } >> "${GITHUB_OUTPUT}"
fi

echo "Wrote ${OUT_JSON} (susfs_bundle_ready=${susfs_bundle_ready})"
