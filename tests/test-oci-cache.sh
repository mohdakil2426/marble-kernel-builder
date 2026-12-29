#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

mock_bin="${tmp_dir}/bin"
mkdir -p "${mock_bin}"

# No-op sleep so retry tests finish instantly.
cat > "${mock_bin}/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "${mock_bin}/sleep"

# 1. tag subcommand
tag_los23="$(
  CACHE_KIND=ccache TOOLCHAIN_ID=llvm-22.1.8 LTO_MODE=thin \
  KERNEL_SOURCE=lineageos-23.2 SOURCE_REPO_SLUG=lineageos-android_kernel_xiaomi_sm8450 \
  SOURCE_REF=lineage-23.2 DEFAULT_REF=lineage-23.2 DEFCONFIG_HASH=0123456789abcdef \
  bash scripts/oci-cache.sh tag
)"
tag_los24="$(
  CACHE_KIND=ccache TOOLCHAIN_ID=llvm-22.1.8 LTO_MODE=thin \
  KERNEL_SOURCE=lineageos-24.0 SOURCE_REPO_SLUG=lineageos-android_kernel_xiaomi_sm8450 \
  SOURCE_REF=lineage-24.0 DEFAULT_REF=lineage-24.0 DEFCONFIG_HASH=0123456789abcdef \
  bash scripts/oci-cache.sh tag
)"
[[ "${tag_los23}" != "${tag_los24}" ]] || {
  echo "FAIL: lineageos-23.2 and 24.0 produced identical tags: ${tag_los23}" >&2
  exit 1
}

tag_p16="$(
  CACHE_KIND=ccache TOOLCHAIN_ID=llvm-22.1.8 LTO_MODE=thin \
  KERNEL_SOURCE=aosp-pablo-16 SOURCE_REPO_SLUG=aosp-pablo-android_kernel_xiaomi_sm8450 \
  SOURCE_REF=16 DEFAULT_REF=16 DEFCONFIG_HASH=0123456789abcdef \
  bash scripts/oci-cache.sh tag
)"
tag_p17="$(
  CACHE_KIND=ccache TOOLCHAIN_ID=llvm-22.1.8 LTO_MODE=thin \
  KERNEL_SOURCE=aosp-pablo-17 SOURCE_REPO_SLUG=aosp-pablo-android_kernel_xiaomi_sm8450 \
  SOURCE_REF=17 DEFAULT_REF=17 DEFCONFIG_HASH=0123456789abcdef \
  bash scripts/oci-cache.sh tag
)"
[[ "${tag_p16}" != "${tag_p17}" ]] || {
  echo "FAIL: aosp-pablo-16 and 17 produced identical tags: ${tag_p16}" >&2
  exit 1
}

tag_custom_ref="$(
  CACHE_KIND=ccache TOOLCHAIN_ID=llvm-22.1.8 LTO_MODE=thin \
  KERNEL_SOURCE=lineageos-23.2 SOURCE_REPO_SLUG=lineageos-android_kernel_xiaomi_sm8450 \
  SOURCE_REF=custom-branch DEFAULT_REF=lineage-23.2 DEFCONFIG_HASH=0123456789abcdef \
  bash scripts/oci-cache.sh tag
)"
[[ "${tag_custom_ref}" != "${tag_los23}" && "${tag_custom_ref}" == *"custom-branch"* ]] || {
  echo "FAIL: non-default SOURCE_REF should alter tag (${tag_custom_ref} vs ${tag_los23})" >&2
  exit 1
}

long_tag="$(
  CACHE_KIND=ccache TOOLCHAIN_ID=llvm-22.1.8 LTO_MODE=thin \
  KERNEL_SOURCE=very-long-kernel-source-name-exceeding-limit \
  SOURCE_REPO_SLUG="$(printf 'a%.0s' {1..90})" \
  SOURCE_REF=custom-very-long-branch-name \
  DEFAULT_REF=main \
  DEFCONFIG_HASH=deadbeefcafebabe \
  bash scripts/oci-cache.sh tag
)"
[[ "${#long_tag}" -le 120 && "${long_tag}" == *-deadbeefcafebabe ]] || {
  echo "FAIL: long tag must be <=120 chars and preserve -DEFCONFIG_HASH (got len=${#long_tag}: ${long_tag})" >&2
  exit 1
}

# 2. pack subcommand
empty_dir="${tmp_dir}/empty-cache"
mkdir -p "${empty_dir}"
stale_archive="${tmp_dir}/stale.tar.zst"
printf 'stale\n' > "${stale_archive}"
CACHE_DIR_PATH="${empty_dir}" ARCHIVE_OUT="${stale_archive}" bash scripts/oci-cache.sh pack >/dev/null
[[ ! -e "${stale_archive}" ]] || {
  echo "FAIL: packing empty dir must remove stale archive" >&2
  exit 1
}

src_dir="${tmp_dir}/cache-src"
mkdir -p "${src_dir}"
printf 'hello-cache\n' > "${src_dir}/entry.txt"

fail_tar_bin="${tmp_dir}/fail-tar-bin"
mkdir -p "${fail_tar_bin}"
cat > "${fail_tar_bin}/tar" <<'EOF'
#!/usr/bin/env bash
echo "simulated tar failure" >&2
exit 2
EOF
chmod +x "${fail_tar_bin}/tar"

fail_out="${tmp_dir}/fail.tar.zst"
printf 'old\n' > "${fail_out}"
if PATH="${fail_tar_bin}:${PATH}" CACHE_DIR_PATH="${src_dir}" ARCHIVE_OUT="${fail_out}" \
  bash scripts/oci-cache.sh pack >/dev/null 2>&1; then
  echo "FAIL: pack must fail when tar fails" >&2
  exit 1
fi
[[ ! -e "${fail_out}" ]] || {
  echo "FAIL: pack failure must remove destination archive" >&2
  exit 1
}

good_archive="${tmp_dir}/good.tar.zst"
CACHE_DIR_PATH="${src_dir}" ARCHIVE_OUT="${good_archive}" bash scripts/oci-cache.sh pack >/dev/null
[[ -s "${good_archive}" ]] || {
  echo "FAIL: pack did not create non-empty archive" >&2
  exit 1
}
grep -q 'entry\.txt' < <(tar --zstd -tf "${good_archive}") || {
  echo "FAIL: packed archive missing entry.txt" >&2
  exit 1
}

# Build a second valid archive for multi-archive rejection test.
good_archive_2="${tmp_dir}/good2.tar.zst"
cp "${good_archive}" "${good_archive_2}"

# Corrupt archive fixture
corrupt_archive="${tmp_dir}/corrupt.tar.zst"
printf 'not-zstd-data\n' > "${corrupt_archive}"

# Mock oras CLI
cat > "${mock_bin}/oras" <<'MOCKORAS'
#!/usr/bin/env bash
set -euo pipefail
sub="${1:-}"
shift || true
if [[ -n "${MOCK_ORAS_LOG:-}" ]]; then
  printf '%s %s\n' "${sub}" "$*" >> "${MOCK_ORAS_LOG}"
fi
case "${sub}" in
  login|logout)
    if [[ "${MOCK_FORBID_LOGIN:-false}" == "true" ]]; then
      echo "login/logout forbidden when SKIP_LOGIN=true" >&2
      exit 99
    fi
    exit 0
    ;;
  pull)
    out_dir=""
    while (( $# > 0 )); do
      if [[ "$1" == "-o" ]]; then
        out_dir="$2"
        shift 2
      else
        shift
      fi
    done
    count_file="${MOCK_ORAS_COUNT_FILE:-}"
    n=1
    if [[ -n "${count_file}" ]]; then
      if [[ -f "${count_file}" ]]; then
        n=$(( $(cat "${count_file}") + 1 ))
      fi
      printf '%s\n' "${n}" > "${count_file}"
    fi
    case "${MOCK_ORAS_MODE:-}" in
      404)
        echo "Error: manifest unknown (HTTP 404)" >&2
        exit 1
        ;;
      403)
        echo "Error: HTTP 403 Forbidden" >&2
        exit 1
        ;;
      corrupt)
        cp "${MOCK_CORRUPT_ARCHIVE}" "${out_dir}/cache.tar.zst"
        exit 0
        ;;
      multi)
        cp "${MOCK_GOOD_ARCHIVE}" "${out_dir}/a.tar.zst"
        cp "${MOCK_GOOD_ARCHIVE_2}" "${out_dir}/b.tar.zst"
        exit 0
        ;;
      retry502)
        if (( n == 1 )); then
          echo "Error: 502 Bad Gateway" >&2
          exit 1
        fi
        cp "${MOCK_GOOD_ARCHIVE}" "${out_dir}/cache.tar.zst"
        exit 0
        ;;
    esac
    exit 98
    ;;
  push)
    count_file="${MOCK_ORAS_COUNT_FILE:-}"
    n=1
    if [[ -n "${count_file}" ]]; then
      if [[ -f "${count_file}" ]]; then
        n=$(( $(cat "${count_file}") + 1 ))
      fi
      printf '%s\n' "${n}" > "${count_file}"
    fi
    if [[ "${MOCK_ORAS_MODE:-}" == "retry503" && "${n}" -eq 1 ]]; then
      echo "Error: 503 Service Unavailable" >&2
      exit 1
    fi
    exit 0
    ;;
esac
exit 97
MOCKORAS
chmod +x "${mock_bin}/oras"

# 3. restore subcommand cases
target_dir="${tmp_dir}/restore-target"
mkdir -p "${target_dir}"
printf 'keep-me\n' > "${target_dir}/existing.txt"

# 404 -> silent miss
err_404="${tmp_dir}/404.err"
out_404="${tmp_dir}/404.out"
: > "${out_404}"
PATH="${mock_bin}:${PATH}" MOCK_ORAS_MODE=404 \
  CACHE_IMAGE=ghcr.io/owner/marble-cache CACHE_TAG=test-tag CACHE_DIR_PATH="${target_dir}" \
  GITHUB_OUTPUT="${out_404}" \
  bash scripts/oci-cache.sh restore >/dev/null 2>"${err_404}"
if ! { grep -Fq 'cache_hit=false' "${out_404}" && grep -Fq 'cache_restore_tier=miss' "${out_404}"; }; then
  echo "FAIL: 404 should emit miss outputs" >&2
  exit 1
fi
if grep -Fq '::warning::' "${err_404}"; then
  echo "FAIL: 404 miss should be silent (no ::warning::)" >&2
  cat "${err_404}" >&2
  exit 1
fi

# Non-404 (403) -> warns
err_403="${tmp_dir}/403.err"
PATH="${mock_bin}:${PATH}" MOCK_ORAS_MODE=403 \
  CACHE_IMAGE=ghcr.io/owner/marble-cache CACHE_TAG=test-tag CACHE_DIR_PATH="${target_dir}" \
  bash scripts/oci-cache.sh restore >/dev/null 2>"${err_403}"
grep -Fq '::warning::' "${err_403}" || {
  echo "FAIL: non-404 pull error should emit ::warning::" >&2
  exit 1
}

# Corrupt archive -> warns and preserves existing dir
err_corrupt="${tmp_dir}/corrupt.err"
PATH="${mock_bin}:${PATH}" MOCK_ORAS_MODE=corrupt MOCK_CORRUPT_ARCHIVE="${corrupt_archive}" \
  CACHE_IMAGE=ghcr.io/owner/marble-cache CACHE_TAG=test-tag CACHE_DIR_PATH="${target_dir}" \
  bash scripts/oci-cache.sh restore >/dev/null 2>"${err_corrupt}"
grep -Fq '::warning::' "${err_corrupt}" || {
  echo "FAIL: corrupt archive should emit ::warning::" >&2
  exit 1
}
[[ -f "${target_dir}/existing.txt" ]] || {
  echo "FAIL: corrupt archive must preserve existing cache directory" >&2
  exit 1
}

# >1 archive -> warns and refuses extract
err_multi="${tmp_dir}/multi.err"
PATH="${mock_bin}:${PATH}" MOCK_ORAS_MODE=multi \
  MOCK_GOOD_ARCHIVE="${good_archive}" MOCK_GOOD_ARCHIVE_2="${good_archive_2}" \
  CACHE_IMAGE=ghcr.io/owner/marble-cache CACHE_TAG=test-tag CACHE_DIR_PATH="${target_dir}" \
  bash scripts/oci-cache.sh restore >/dev/null 2>"${err_multi}"
grep -Fq 'refusing ambiguous extract' "${err_multi}" || {
  echo "FAIL: >1 archive should warn and refuse ambiguous extract" >&2
  cat "${err_multi}" >&2
  exit 1
}
[[ -f "${target_dir}/existing.txt" ]] || {
  echo "FAIL: multi-archive refusal must preserve existing cache directory" >&2
  exit 1
}

# Transient 502 retry + atomic swap + SKIP_LOGIN=true
retry_count="${tmp_dir}/pull.count"
oras_log="${tmp_dir}/oras.log"
out_502="${tmp_dir}/502.out"
: > "${out_502}"
PATH="${mock_bin}:${PATH}" MOCK_ORAS_MODE=retry502 \
  MOCK_GOOD_ARCHIVE="${good_archive}" MOCK_ORAS_COUNT_FILE="${retry_count}" \
  MOCK_ORAS_LOG="${oras_log}" MOCK_FORBID_LOGIN=true \
  SKIP_LOGIN=true GHCR_TOKEN=dummy-token \
  CACHE_IMAGE=ghcr.io/owner/marble-cache CACHE_TAG=test-tag CACHE_DIR_PATH="${target_dir}" \
  GITHUB_OUTPUT="${out_502}" \
  bash scripts/oci-cache.sh restore >/dev/null 2>/dev/null
[[ "$(cat "${retry_count}")" == "2" ]] || {
  echo "FAIL: transient 502 restore should retry and succeed on attempt 2" >&2
  exit 1
}
if ! { grep -Fq 'cache_hit=true' "${out_502}" && grep -Fq 'cache_restore_tier=exact' "${out_502}"; }; then
  echo "FAIL: retried restore should emit exact hit outputs" >&2
  exit 1
fi
[[ -f "${target_dir}/entry.txt" && ! -e "${target_dir}/existing.txt" ]] || {
  echo "FAIL: atomic swap did not replace target contents with extracted archive" >&2
  exit 1
}
if grep -Eq '^(login|logout) ' "${oras_log}"; then
  echo "FAIL: SKIP_LOGIN=true must skip oras login/logout" >&2
  exit 1
fi

# 4. save subcommand: transient 503 retry succeeds
save_count="${tmp_dir}/push.count"
PATH="${mock_bin}:${PATH}" MOCK_ORAS_MODE=retry503 MOCK_ORAS_COUNT_FILE="${save_count}" \
  SKIP_LOGIN=true CACHE_IMAGE=ghcr.io/owner/marble-cache CACHE_TAG=test-tag \
  ARCHIVE_OUT="${good_archive}" \
  bash scripts/oci-cache.sh save >/dev/null 2>/dev/null
[[ "$(cat "${save_count}")" == "2" ]] || {
  echo "FAIL: transient 503 save should retry and succeed on attempt 2" >&2
  exit 1
}

echo "OCI cache tests passed"
