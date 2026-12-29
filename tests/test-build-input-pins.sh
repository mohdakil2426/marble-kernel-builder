#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

source config/marble.env

[[ "${ANYKERNEL3_REF:-}" =~ ^[0-9a-f]{40}$ ]] || {
  echo "FAIL: ANYKERNEL3_REF must be a full commit SHA" >&2
  exit 1
}

[[ "${ANDROID_CLANG_REF_COMMIT:-}" =~ ^[0-9a-f]{40}$ ]] || {
  echo "FAIL: ANDROID_CLANG_REF_COMMIT must be a full commit SHA" >&2
  exit 1
}

[[ "${LLVM_22_1_8_SHA256:-}" =~ ^[0-9a-f]{64}$ ]] || {
  echo "FAIL: LLVM_22_1_8_SHA256 must be a full SHA-256 digest" >&2
  exit 1
}

[[ "${LLVM_22_1_8_URL:-}" == https://mirrors.edge.kernel.org/pub/tools/llvm/files/llvm-22.1.8-x86_64.tar.xz ]] || {
  echo "FAIL: LLVM 22.1.8 URL must point at the official kernel.org slim x86_64 release asset" >&2
  exit 1
}

[[ "${ORAS_VERSION:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
  echo "FAIL: ORAS_VERSION must be a semantic version (got '${ORAS_VERSION:-}')" >&2
  exit 1
}

expected_oras_url="https://github.com/oras-project/oras/releases/download/v${ORAS_VERSION}/oras_${ORAS_VERSION}_linux_amd64.tar.gz"
[[ "${ORAS_URL:-}" == "${expected_oras_url}" ]] || {
  echo "FAIL: ORAS_URL must match official ORAS release URL (${expected_oras_url})" >&2
  exit 1
}

[[ "${ORAS_SHA256:-}" =~ ^[0-9a-f]{64}$ ]] || {
  echo "FAIL: ORAS_SHA256 must be a full SHA-256 digest" >&2
  exit 1
}

build_env_wf=".github/workflows/build-env-images.yml"
[[ -f "${build_env_wf}" ]] || {
  echo "FAIL: ${build_env_wf} is missing" >&2
  exit 1
}
for pin_var in \
  ANYKERNEL3_REF \
  ORAS_VERSION \
  ORAS_URL \
  ORAS_SHA256 \
  LLVM_22_1_8_URL \
  LLVM_22_1_8_SHA256 \
  ANDROID_CLANG_REPO \
  ANDROID_CLANG_REF \
  ANDROID_CLANG_REF_COMMIT \
  ANDROID_CLANG_VERSION
do
  grep -Fq -- "--build-arg \"${pin_var}=\${${pin_var}}\"" "${build_env_wf}" || {
    echo "FAIL: ${build_env_wf} does not pass ${pin_var} from config/marble.env" >&2
    exit 1
  }
done

grep -q 'fetch --depth=1 origin "${ANYKERNEL3_REF}"' scripts/package-anykernel.sh || {
  echo "FAIL: AnyKernel3 fetch is not pinned to ANYKERNEL3_REF" >&2
  exit 1
}

grep -q 'anykernel3_commit=' scripts/package-anykernel.sh || {
  echo "FAIL: AnyKernel3 commit is not recorded in metadata" >&2
  exit 1
}

echo "Build input pin tests passed"
