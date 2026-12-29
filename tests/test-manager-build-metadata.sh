#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

run_case() {
  local name="$1"
  local log_content="$2"
  local expected_code="$3"
  local expected_name="$4"
  local expected_tag="$5"
  local expected_sig_size="$6"
  local expected_sig_hash="$7"
  local expected_supported="$8"

  local case_dir="${tmp_dir}/${name}"
  local release_dir="${case_dir}/release"
  local refs_file="${case_dir}/resolved-refs.env"
  mkdir -p "${release_dir}"
  printf '%s\n' "${log_content}" > "${release_dir}/build.log"
  : > "${refs_file}"

  if ! KERNEL_DIR="${case_dir}" RESOLVED_REFS_FILE="${refs_file}" \
    bash scripts/read-manager-build-metadata.sh >/dev/null; then
    echo "FAIL: ${name} exited non-zero" >&2
    exit 1
  fi

  if ! source "${refs_file}"; then
    echo "FAIL: ${name}: resolved refs file is not source-safe" >&2
    exit 1
  fi

  local actual_code actual_name actual_tag actual_sig_size actual_sig_hash actual_supported
  actual_code="${manager_build_version_code:-}"
  actual_name="${manager_build_version_name:-}"
  actual_tag="${manager_build_tag:-}"
  actual_sig_size="${manager_signature_size:-}"
  actual_sig_hash="${manager_signature_hash:-}"
  actual_supported="${manager_supported_line:-}"
  unset manager_build_version_code manager_build_version_name manager_build_tag \
    manager_signature_size manager_signature_hash manager_supported_line

  [[ "${actual_code}" == "${expected_code}" ]] || {
    echo "FAIL: ${name}: code expected '${expected_code}', got '${actual_code}'" >&2
    exit 1
  }
  [[ "${actual_name}" == "${expected_name}" ]] || {
    echo "FAIL: ${name}: name expected '${expected_name}', got '${actual_name}'" >&2
    exit 1
  }
  [[ "${actual_tag}" == "${expected_tag}" ]] || {
    echo "FAIL: ${name}: tag expected '${expected_tag}', got '${actual_tag}'" >&2
    exit 1
  }
  [[ "${actual_sig_size}" == "${expected_sig_size}" ]] || {
    echo "FAIL: ${name}: signature size expected '${expected_sig_size}', got '${actual_sig_size}'" >&2
    exit 1
  }
  [[ "${actual_sig_hash}" == "${expected_sig_hash}" ]] || {
    echo "FAIL: ${name}: signature hash expected '${expected_sig_hash}', got '${actual_sig_hash}'" >&2
    exit 1
  }
  [[ "${actual_supported}" == "${expected_supported}" ]] || {
    echo "FAIL: ${name}: supported line expected '${expected_supported}', got '${actual_supported}'" >&2
    exit 1
  }
}

run_case kernelsu \
  $'-- KernelSU version: 32523\n-- KernelSU Manager signature size: 0x033b\n-- KernelSU Manager signature hash: c371061b19d8c7d7d6133c6a9bafe198fa944e50c1b31c9d8daa8d7f1fc2d2d6' \
  '32523' '' '' '0x033b' 'c371061b19d8c7d7d6133c6a9bafe198fa944e50c1b31c9d8daa8d7f1fc2d2d6' ''

run_case kernelsu_next \
  $'-- KernelSU-Next version: 33201\n-- KernelSU-Next tag: v3.2.0\n-- KernelSU-Next Manager signature size: 0x3e6\n-- KernelSU-Next Manager signature hash: 79e590113c4c4c0c222978e413a5faa801666957b1212a328e46c00c69821bf7' \
  '33201' '' 'v3.2.0' '0x3e6' '79e590113c4c4c0c222978e413a5faa801666957b1212a328e46c00c69821bf7' ''

run_case kernelsu_next_plural_sigs \
  $'-- KernelSU-Next version: 33500\n-- KernelSU-Next tag: v3.4.2\n-- KernelSU-Next Manager signatures: 0x3e6:79e590113c4c4c0c222978e413a5faa801666957b1212a328e46c00c69821bf7,0x338:f26471a28031130362bce7eebffb9a0b8afc3095f163ce0c75a309f03b644a1f' \
  '33500' '' 'v3.4.2' '0x3e6' '79e590113c4c4c0c222978e413a5faa801666957b1212a328e46c00c69821bf7' ''

run_case sukisu_ultra \
  $'-- SukiSU-Ultra version: 40813 [v4.1.3-b88403d2@HEAD]\n-- SukiSU-Ultra: using SUSFS_INLINE_HOOK' \
  '40813' 'v4.1.3-b88403d2@HEAD' '' '' '' ''

run_case resukisu \
  $'-- ReSukiSU version code: 34989\n-- ReSukiSU version name: v4.1.0-d0f59d06@ReSukiSU\n-- Supported Unofficial Manager: MKSU, RKSU, KOWSU, SukiSU-Ultra, ReSukiSU' \
  '34989' 'v4.1.0-d0f59d06@ReSukiSU' '' '' '' 'MKSU,RKSU,KOWSU,SukiSU-Ultra,ReSukiSU'

run_case no_metadata \
  $'CC drivers/example.o' \
  '' '' '' '' '' ''

run_case sukisu_plain \
  $'-- SukiSU version: 40820 [v4.1.4-deadbeef@HEAD]' \
  '40820' 'v4.1.4-deadbeef@HEAD' '' '' '' ''

run_case sukisu_nova \
  $'-- SukiSU-Nova version: 30201 [v3.0.0-4bec532d@builtin]' \
  '30201' 'v3.0.0-4bec532d@builtin' '' '' '' ''

run_case bakasu \
  $'-- BakaSU version code: 35354\n-- BakaSU version name: v1.0.0-177b0144@main\n-- Supported Managers: KernelSU Official, KOWSU, BakaSU \n-- Custom KernelSU Manager signature size: 0x377\n-- Custom KernelSU Manager signature hash: d3469712b6214462764a1d8d3e5cbe1d6819a0b629791b9f4101867821f1df64' \
  '35354' 'v1.0.0-177b0144@main' '' '0x377' 'd3469712b6214462764a1d8d3e5cbe1d6819a0b629791b9f4101867821f1df64' 'KernelSU Official,KOWSU,BakaSU'

run_case finasu \
  $'-- KernelSU version: 33467\n-- KernelSU version full: v2.2.2-28f435b1@master\n-- KernelSU Manager signature size: 0x033b\n-- KernelSU Manager signature hash: c371061b19d8c7d7d6133c6a9bafe198fa944e50c1b31c9d8daa8d7f1fc2d2d6' \
  '33467' 'v2.2.2-28f435b1@master' '' '0x033b' 'c371061b19d8c7d7d6133c6a9bafe198fa944e50c1b31c9d8daa8d7f1fc2d2d6' ''

# MANAGER=none must exit 0 silently without warnings or writes
none_dir="${tmp_dir}/manager_none"
mkdir -p "${none_dir}/release"
none_refs="${none_dir}/resolved-refs.env"
none_out="$(
  MANAGER=none KERNEL_DIR="${none_dir}" RESOLVED_REFS_FILE="${none_refs}" \
    bash scripts/read-manager-build-metadata.sh 2>&1
)"
[[ -z "${none_out}" ]] || {
  echo "FAIL: MANAGER=none should be silent, got: ${none_out}" >&2
  exit 1
}
[[ ! -e "${none_refs}" ]] || {
  echo "FAIL: MANAGER=none should not create or write ${none_refs}" >&2
  exit 1
}

# Pre-seeded metadata must survive an empty parse without being clobbered
seeded_dir="${tmp_dir}/seeded_code_preserved"
mkdir -p "${seeded_dir}/release"
printf 'CC drivers/example.o\n' > "${seeded_dir}/release/build.log"
seeded_refs="${seeded_dir}/resolved-refs.env"
printf 'source_commit=abc123\nmanager_build_version_code=33203\n' > "${seeded_refs}"
KERNEL_DIR="${seeded_dir}" RESOLVED_REFS_FILE="${seeded_refs}" \
  bash scripts/read-manager-build-metadata.sh >/dev/null
grep -Fxq 'source_commit=abc123' "${seeded_refs}" || {
  echo "FAIL: seeded_code_preserved lost source_commit" >&2
  exit 1
}
grep -Fxq 'manager_build_version_code=33203' "${seeded_refs}" || {
  echo "FAIL: seeded_code_preserved clobbered manager_build_version_code" >&2
  exit 1
}

# Missing build.log warns and preserves pre-seeded values without appending blank keys
missing_dir="${tmp_dir}/missing_log"
mkdir -p "${missing_dir}/release"
missing_refs="${missing_dir}/resolved-refs.env"
printf 'manager_build_version_code=33203\n' > "${missing_refs}"
missing_out="$(
  KERNEL_DIR="${missing_dir}" RESOLVED_REFS_FILE="${missing_refs}" \
    bash scripts/read-manager-build-metadata.sh 2>&1
)"
echo "${missing_out}" | grep -q '::warning::' || {
  echo "FAIL: missing build.log should emit ::warning::" >&2
  exit 1
}
[[ "$(cat "${missing_refs}")" == "manager_build_version_code=33203" ]] || {
  echo "FAIL: missing build.log modified ${missing_refs}" >&2
  exit 1
}

# Quoting safety: spaces, parens, $(...), and single quotes must source literally
quote_dir="${tmp_dir}/quoting_safety"
mkdir -p "${quote_dir}/release"
marker="${tmp_dir}/pwned"
expected_tricky="v4.1.0 (test) \$(touch ${marker}) it's"
printf -- '-- ReSukiSU version name: %s\n' "${expected_tricky}" > "${quote_dir}/release/build.log"
quote_refs="${quote_dir}/resolved-refs.env"
: > "${quote_refs}"
KERNEL_DIR="${quote_dir}" RESOLVED_REFS_FILE="${quote_refs}" \
  bash scripts/read-manager-build-metadata.sh >/dev/null
manager_build_version_name=""
# shellcheck disable=SC1090
source "${quote_refs}"
[[ ! -e "${marker}" ]] || {
  echo "FAIL: quoting_safety executed command substitution from build.log" >&2
  exit 1
}
[[ "${manager_build_version_name}" == "${expected_tricky}" ]] || {
  echo "FAIL: quoting_safety expected '${expected_tricky}', got '${manager_build_version_name}'" >&2
  exit 1
}

echo "Manager build metadata tests passed"
