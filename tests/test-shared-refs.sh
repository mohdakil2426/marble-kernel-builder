#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

mock_bin="${tmp_dir}/bin"
mkdir -p "${mock_bin}"

cat > "${mock_bin}/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "${mock_bin}/sleep"

# Clean PATH helper excluding real gh so resolve_commit_and_tag exercises git ls-remote.
no_gh_bin="${tmp_dir}/no-gh-bin"
mkdir -p "${no_gh_bin}"
for tool in bash env awk cat chmod cp find grep jq mkdir mktemp rm sed sort tar tr wc xargs dirname basename head; do
  if real_path="$(command -v "${tool}" 2>/dev/null)"; then
    ln -sf "${real_path}" "${no_gh_bin}/${tool}"
  fi
done
ln -sf "${mock_bin}/sleep" "${no_gh_bin}/sleep"

# 1. scripts/lib/git-common.sh unit checks
(
  # shellcheck disable=SC1091
  source scripts/lib/git-common.sh

  for good in main v1.2.3 feat/x_y-1; do
    validate_git_ref "${good}" "test"
  done

  for bad in "" "-flag" "a..b" "a//b" "a@{b}" "/lead" "trail/" "foo.lock" "bad ref"; do
    if validate_git_ref "${bad}" "test" 2>/dev/null; then
      echo "FAIL: validate_git_ref accepted invalid ref: '${bad}'" >&2
      exit 1
    fi
  done

  # retry skips permanent 404 after 1 attempt
  count_file="${tmp_dir}/retry.count"
  : > "${count_file}"
  fail_404() {
    local n=0
    [[ -s "${count_file}" ]] && n="$(cat "${count_file}")"
    printf '%s\n' "$((n + 1))" > "${count_file}"
    echo "HTTP 404 Not Found" >&2
    return 1
  }
  if PATH="${mock_bin}:${PATH}" retry fail_404 2>/dev/null; then
    echo "FAIL: retry should fail on 404" >&2
    exit 1
  fi
  [[ "$(cat "${count_file}")" == "1" ]] || {
    echo "FAIL: retry should stop after 1 attempt on 404 (got $(cat "${count_file}"))" >&2
    exit 1
  }

  # resolve_commit_and_tag priority: refs/heads > refs/tags^{} > refs/tags
  cat > "${no_gh_bin}/git" <<'MOCKGIT'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "ls-remote" && "${2:-}" == "--tags" ]]; then
  printf '%s\trefs/tags/v1.0.0\n' "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  printf '%s\trefs/tags/v1.0.0^{}\n' "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  exit 0
fi
if [[ "${1:-}" == "ls-remote" ]]; then
  # Output in reverse priority order to prove sorting/selection logic.
  printf '%s\trefs/tags/myref\n' "3333333333333333333333333333333333333333"
  printf '%s\trefs/tags/myref^{}\n' "2222222222222222222222222222222222222222"
  if [[ "${MOCK_INCLUDE_HEAD:-true}" == "true" ]]; then
    printf '%s\trefs/heads/myref\n' "1111111111111111111111111111111111111111"
  fi
  exit 0
fi
exit 99
MOCKGIT
  chmod +x "${no_gh_bin}/git"

  res_head="$(PATH="${no_gh_bin}" MOCK_INCLUDE_HEAD=true resolve_commit_and_tag owner/repo myref)"
  [[ "$(printf '%s\n' "${res_head}" | sed -n '1p')" == "1111111111111111111111111111111111111111" ]] || {
    echo "FAIL: refs/heads must beat refs/tags^{} and refs/tags (got: ${res_head})" >&2
    exit 1
  }

  res_peeled="$(PATH="${no_gh_bin}" MOCK_INCLUDE_HEAD=false resolve_commit_and_tag owner/repo myref)"
  [[ "$(printf '%s\n' "${res_peeled}" | sed -n '1p')" == "2222222222222222222222222222222222222222" ]] || {
    echo "FAIL: refs/tags^{} must beat lightweight refs/tags (got: ${res_peeled})" >&2
    exit 1
  }
)

# 2. scripts/install-oras.sh idempotent matching version skips download
# shellcheck disable=SC1091
source config/marble.env
oras_dir="${tmp_dir}/oras-bin"
mkdir -p "${oras_dir}"
cat > "${oras_dir}/oras" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "version" ]]; then
  echo "Version: ${ORAS_VERSION}"
  exit 0
fi
exit 1
EOF
chmod +x "${oras_dir}/oras"
fail_curl_bin="${tmp_dir}/fail-curl"
mkdir -p "${fail_curl_bin}"
cat > "${fail_curl_bin}/curl" <<'EOF'
#!/usr/bin/env bash
echo "FAIL: curl must not be called when matching oras is installed" >&2
exit 99
EOF
chmod +x "${fail_curl_bin}/curl"
PATH="${fail_curl_bin}:${PATH}" ORAS_INSTALL_DIR="${oras_dir}" bash scripts/install-oras.sh |
  grep -Fq "already installed" || {
  echo "FAIL: install-oras.sh did not short-circuit on matching installed version" >&2
  exit 1
}

# 3. scripts/resolve-shared-refs.sh empty / none makes zero network calls
no_net_bin="${tmp_dir}/no-net"
mkdir -p "${no_net_bin}"
for net_cmd in git gh curl; do
  cat > "${no_net_bin}/${net_cmd}" <<EOF
#!/usr/bin/env bash
echo "FAIL: ${net_cmd} must not be called for empty/none UNIQUE_MANAGERS" >&2
exit 99
EOF
  chmod +x "${no_net_bin}/${net_cmd}"
done
if ! command -v jq >/dev/null 2>&1; then
  # Minimal local fallback when jq is absent (CI ubuntu-24.04 provides real jq).
  cat > "${no_net_bin}/jq" <<'MOCKJQ'
#!/usr/bin/env bash
if [[ "${1:-}" == "-c" && "${2:-}" == "." && -n "${3:-}" ]]; then
  python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1], encoding="utf-8")), separators=(",", ":")))' "$3"
  exit 0
fi
echo "FAIL: unexpected jq invocation without jq installed: $*" >&2
exit 99
MOCKJQ
  chmod +x "${no_net_bin}/jq"
fi
for mgr_val in "" "none"; do
  out_json="${tmp_dir}/refs-${mgr_val:-empty}.json"
  PATH="${no_net_bin}:${PATH}" UNIQUE_MANAGERS="${mgr_val}" HAS_SUSFS=false \
    OUT_JSON="${out_json}" SUSFS_BUNDLE_OUT="${tmp_dir}/unused.tar.gz" \
    bash scripts/resolve-shared-refs.sh >/dev/null
  python3 -c 'import json,sys; data=json.load(open(sys.argv[1], encoding="utf-8")); assert data == {"managers": {}}, data' "${out_json}"
done

# 4. scripts/apply-susfs.sh non-.git bundle .susfs-commit match vs mismatch
kernel_dir="${tmp_dir}/kernel"
bundle_dir="${tmp_dir}/susfs-bundle"
mkdir -p "${kernel_dir}/KernelSU-Next/kernel" \
  "${bundle_dir}/kernel_patches/fs" \
  "${bundle_dir}/kernel_patches/include"
printf 'config KSU_SUSFS\n' > "${kernel_dir}/KernelSU-Next/kernel/Kconfig"
printf 'dummy-target\n' > "${kernel_dir}/target.txt"
cat > "${bundle_dir}/kernel_patches/50_add_susfs_in_gki-android12-5.10.patch" <<'PATCH'
--- a/target.txt
+++ b/target.txt
@@ -1 +1 @@
-dummy-target
+patched-target
PATCH
printf 'fs-marker\n' > "${bundle_dir}/kernel_patches/fs/susfs.c"
printf 'inc-marker\n' > "${bundle_dir}/kernel_patches/include/susfs.h"

expected_commit="4003ecf2d01c6d13fa8edf6c4f2607365738dc3d"
refs_file="${tmp_dir}/resolved-refs.env"
cat > "${refs_file}" <<EOF
susfs_commit=${expected_commit}
susfs_kernel_branch=gki-android12-5.10
manager_repo=pershoot/KernelSU-Next
manager_ref=dev-susfs
EOF

# 4a. Matching .susfs-commit reuses extracted bundle cleanly without git
printf '%s\n' "${expected_commit}" > "${bundle_dir}/.susfs-commit"
apply_out="$(
  PATH="${no_net_bin}:${PATH}" \
  KERNEL_DIR="${kernel_dir}" ENABLE_SUSFS=true \
  RESOLVED_REFS_FILE="${refs_file}" SUSFS_DIR="${bundle_dir}" \
  bash scripts/apply-susfs.sh
)"
grep -Fq "Reusing extracted SUSFS bundle" <<<"${apply_out}" || {
  echo "FAIL: apply-susfs.sh should reuse extracted bundle with matching .susfs-commit" >&2
  exit 1
}
grep -Fq "patched-target" "${kernel_dir}/target.txt" || {
  echo "FAIL: apply-susfs.sh did not apply bundle patch" >&2
  exit 1
}

# 4b. Mismatched .susfs-commit warns and falls back to clone_susfs_checkout
printf '0000000000000000000000000000000000000000\n' > "${bundle_dir}/.susfs-commit"
mkdir -p "${tmp_dir}/clone-mock" "${tmp_dir}/config"
cp "${repo_root}/config/marble.env" "${tmp_dir}/config/marble.env"
cat > "${tmp_dir}/clone-mock/git" <<'EOF'
#!/usr/bin/env bash
echo "MOCK_CLONE_FALLBACK" >&2
exit 42
EOF
chmod +x "${tmp_dir}/clone-mock/git"
mismatch_err="${tmp_dir}/mismatch.err"
if (
  cd "${tmp_dir}"
  PATH="${tmp_dir}/clone-mock:${mock_bin}:${PATH}" \
  KERNEL_DIR="${kernel_dir}" ENABLE_SUSFS=true \
  RESOLVED_REFS_FILE="${refs_file}" SUSFS_DIR="${bundle_dir}" \
  bash "${repo_root}/scripts/apply-susfs.sh"
) >/dev/null 2>"${mismatch_err}"; then
  echo "FAIL: mismatched .susfs-commit must not reuse bundle" >&2
  exit 1
fi
grep -Fq "Ignoring extracted SUSFS bundle" "${mismatch_err}" || {
  echo "FAIL: mismatched .susfs-commit should emit warning" >&2
  cat "${mismatch_err}" >&2
  exit 1
}
grep -Fq "MOCK_CLONE_FALLBACK" "${mismatch_err}" || {
  echo "FAIL: mismatched .susfs-commit should fall back to clone_susfs_checkout" >&2
  cat "${mismatch_err}" >&2
  exit 1
}

echo "Shared refs tests passed"
