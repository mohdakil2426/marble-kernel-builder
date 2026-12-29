#!/usr/bin/env bash
# Shared git/retry/cleanup helpers for ref resolution and SUSFS scripts.

retry() {
  local max_attempts=3
  local attempt=1
  local err_file=""
  local rc=0

  while true; do
    err_file="$(mktemp)"
    if "$@" 2>"${err_file}"; then
      cat "${err_file}" >&2
      rm -f "${err_file}"
      return 0
    else
      rc=$?
    fi
    cat "${err_file}" >&2
    if grep -Eqi 'HTTP[[:space:]]+(404|422)|status[[:space:]]+(404|422)|repository not found|not found|could not read username|pathspec .* did not match|invalid reference|not a valid object name|did not match any file' "${err_file}"; then
      rm -f "${err_file}"
      return "${rc}"
    fi
    rm -f "${err_file}"
    if (( attempt >= max_attempts )); then
      return "${rc}"
    fi
    local delay=$((attempt * 5))
    echo "::warning::Command failed (attempt ${attempt}/${max_attempts}); retrying in ${delay}s: $*" >&2
    sleep "${delay}"
    attempt=$((attempt + 1))
  done
}

cleanup_dir() {
  local dir="${1:-}"
  [[ -n "${dir}" && -d "${dir}" ]] || return 0
  chmod -R u+w "${dir}" 2>/dev/null || true
  rm -rf "${dir}" 2>/dev/null || true
}

validate_git_ref() {
  local ref="${1:-}"
  local label="${2:-git ref}"
  if [[ -z "${ref}" ]]; then
    echo "::error::${label} is empty" >&2
    return 1
  fi
  if [[ "${ref}" == *$'\n'* || "${ref}" == *$'\r'* ]]; then
    echo "::error::${label} contains newline characters" >&2
    return 1
  fi
  if [[ "${ref}" == -* ]]; then
    echo "::error::${label} must not start with '-': ${ref}" >&2
    return 1
  fi
  if [[ "${ref}" == *".."* || "${ref}" == *"//"* || "${ref}" == *"@{"* || "${ref}" == /* || "${ref}" == */ || "${ref}" == *.lock ]]; then
    echo "::error::${label} contains invalid git ref sequence: ${ref}" >&2
    return 1
  fi
  if [[ ! "${ref}" =~ ^[A-Za-z0-9._/-]+$ ]]; then
    echo "::error::${label} contains invalid characters: ${ref}" >&2
    return 1
  fi
  return 0
}

resolve_commit_and_tag() {
  local repo="$1"
  local ref="$2"
  local commit=""
  local tag=""
  local ls_out=""
  local all_tags=""

  validate_git_ref "${ref}" "ref for ${repo}" || return 1

  if command -v gh >/dev/null 2>&1; then
    commit="$(retry gh api "repos/${repo}/commits/${ref}" --jq .sha)"
  else
    ls_out="$(retry git ls-remote "https://github.com/${repo}.git" \
      "refs/heads/${ref}" "refs/tags/${ref}^{}" "refs/tags/${ref}")"
    # Deterministic priority regardless of git ls-remote output order:
    # refs/heads/<ref> > refs/tags/<ref>^{} > refs/tags/<ref>
    commit="$(printf '%s\n' "${ls_out}" | awk -v ref="${ref}" '
      $2 == ("refs/heads/" ref)      { head = $1 }
      $2 == ("refs/tags/" ref "^{}") { peeled = $1 }
      $2 == ("refs/tags/" ref)       { tag_obj = $1 }
      END {
        if (head != "")         print head
        else if (peeled != "")  print peeled
        else if (tag_obj != "") print tag_obj
      }
    ')"
    if [[ -z "${commit}" && "${ref}" =~ ^[0-9a-fA-F]{40}$ ]]; then
      commit="${ref}"
    fi
  fi

  if [[ -z "${commit}" ]]; then
    echo "::error::Could not resolve manager ref ${repo}@${ref}" >&2
    return 1
  fi

  # Resolve the nearest git tag for this commit (for human-readable version display).
  # Match dereferenced annotated tags (^{}) before lightweight tags.
  all_tags="$(retry git ls-remote --tags "https://github.com/${repo}.git" 2>/dev/null || true)"
  tag="$(printf '%s\n' "${all_tags}" | awk -v sha="${commit}" \
    '$1==sha && /\^\{\}$/ { sub(/.*refs\/tags\//, "", $2); sub(/\^\{\}/, "", $2); print $2; exit }')"
  if [[ -z "${tag}" ]]; then
    tag="$(printf '%s\n' "${all_tags}" | awk -v sha="${commit}" \
      '$1==sha { sub(/.*refs\/tags\//, "", $2); print $2; exit }')"
  fi

  printf '%s\n%s\n' "${commit}" "${tag}"
}

clone_susfs_checkout() {
  local repo_url="$1"
  local dest="$2"
  local ref="$3"

  validate_git_ref "${ref}" "SUSFS ref" || return 1

  # shellcheck disable=SC2329
  _do_susfs_clone() {
    cleanup_dir "${dest}"
    mkdir -p "${dest}"
    git clone --filter=blob:none --no-checkout "${repo_url}" "${dest}" &&
      git -C "${dest}" checkout "${ref}" --
  }

  retry _do_susfs_clone || return 1

  if [[ ! -d "${dest}/kernel_patches" ]]; then
    echo "::error::Missing kernel_patches directory in SUSFS checkout (${ref})" >&2
    return 1
  fi
}
