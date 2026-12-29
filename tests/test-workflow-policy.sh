#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

core=.github/workflows/build-core.yml
preflight=.github/workflows/preflight.yml
matrix=.github/workflows/build-matrix.yml
maintenance=.github/workflows/maintenance.yml
promote=.github/workflows/promote-release.yml
[[ -f "${core}" ]] || {
  echo "FAIL: reusable build workflow is missing" >&2
  exit 1
}

required_core_patterns=(
  'workflow_call:'
  'contents: read'
  'packages: read'
  'actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1'
  'actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9'
  'actions/cache/restore@55cc8345863c7cc4c66a329aec7e433d2d1c52a9'
  'actions/cache/save@55cc8345863c7cc4c66a329aec7e433d2d1c52a9'
  'actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9'
  'actions/download-artifact@9000827ccba6bdab643e8b6fd33ac0654aef8333'
  'persist-credentials: false'
  'git clone --filter=blob:none --no-checkout --depth=1'
  'sparse-checkout set "${ANDROID_CLANG_VERSION}"'
  'ANDROID_CLANG_REF_COMMIT'
  'LLVM_22_1_8_SHA256'
  'inputs.toolchain'
  'cache_mode:'
  'cache_mode='
  "inputs.cache_mode == 'seed'"
  'cache_backend'
  'ccache_compress'
  'prefetched_refs_json'
  'susfs_bundle_artifact'
  'oci-cache.sh'
  'Restore AnyKernel3 cache'
  'compression-level: 0'
  'retention-days: 30'
  'marble-builder-ccache-v5-'
  'Restore ThinLTO cache'
  'Save ThinLTO cache'
  'marble-builder-thinlto-v2-'
  'runner_image_version='
  'ccache_hit='
  'publish_step_summary'
  'scripts/read-manager-build-metadata.sh'
  'scripts/write-build-info-json.sh'
  'kernel-source/release/zip-audit.txt'
  'name=marble-flash-${ARTIFACT_LABEL}-${BUILD_SCOPE}-r${GITHUB_RUN_NUMBER}'
  'GIT_TERMINAL_PROMPT=0'
  'GIT_HTTP_LOW_SPEED_LIMIT=1000'
  'GIT_HTTP_LOW_SPEED_TIME=60'
  'timeout 300'
  'Telemetry:'
)

for pattern in "${required_core_patterns[@]}"; do
  grep -Fq "${pattern}" "${core}" || {
    echo "FAIL: build-core missing pattern: ${pattern}" >&2
    exit 1
  }
done

if grep -Fq 'kernel_source/release/' "${core}"; then
  echo "FAIL: build-core upload paths must use kernel-source/release/ (hyphen), not kernel_source/release/" >&2
  exit 1
fi

# Security isolation: jobs.build must stay contents:read + packages:read only (no write or OIDC perms).
build_job="$(awk '/^  build:/{f=1; next} f && /^  [a-zA-Z0-9_-]+:/{exit} f' "${core}")"
[[ -n "${build_job}" ]] || {
  echo "FAIL: build-core missing jobs.build block" >&2
  exit 1
}
for read_perm in 'contents: read' 'packages: read'; do
  grep -Fq "${read_perm}" <<<"${build_job}" || {
    echo "FAIL: jobs.build must grant ${read_perm}" >&2
    exit 1
  }
done
if grep -Eq 'contents: write|packages: write|id-token: write|attestations: write|actions/attest' < <(grep -v '^[[:space:]]*#' <<<"${build_job}"); then
  echo "FAIL: jobs.build must not hold write/OIDC/attestation permissions or run actions/attest" >&2
  exit 1
fi
build_job_env="$(awk '/^    env:/{f=1} /^    steps:/{f=0} f' <<<"${build_job}")"
if grep -Fq 'GH_TOKEN:' <<<"${build_job_env}"; then
  echo "FAIL: jobs.build.env must not expose job-wide GH_TOKEN" >&2
  exit 1
fi
grep -Fq 'GH_TOKEN: ${{ github.token }}' <<<"${build_job}" || {
  echo "FAIL: jobs.build must keep GH_TOKEN step-scoped" >&2
  exit 1
}

# Attestation moved out of build-core.yml into batched finalize job in build-matrix.yml.
if grep -Eq '^  attest:' "${core}"; then
  echo "FAIL: build-core must not define jobs.attest (moved to batched finalize in build-matrix.yml)" >&2
  exit 1
fi

# Isolated downstream save-cache job owns packages:write for ghcr-oras seed runs.
save_cache_job="$(awk '/^  save-cache:/{f=1; next} f && /^  [a-zA-Z0-9_-]+:/{exit} f' "${core}")"
[[ -n "${save_cache_job}" ]] || {
  echo "FAIL: build-core missing isolated jobs.save-cache job" >&2
  exit 1
}
for save_pattern in \
  'needs: build' \
  'contents: read' \
  'packages: write' \
  "inputs.cache_mode == 'seed'" \
  "inputs.cache_backend == 'ghcr-oras'" \
  'oci-cache.sh'
do
  grep -Fq "${save_pattern}" <<<"${save_cache_job}" || {
    echo "FAIL: jobs.save-cache missing pattern: ${save_pattern}" >&2
    exit 1
  }
done
if grep -Eq 'contents: write|id-token: write|attestations: write' < <(grep -v '^[[:space:]]*#' <<<"${save_cache_job}"); then
  echo "FAIL: jobs.save-cache must not grant contents:write, id-token:write, or attestations:write" >&2
  exit 1
fi

# Cache saves must be gated by inputs.cache_mode == 'seed'.
for save_step in 'Save ccache' 'Save ThinLTO cache'; do
  step_block="$(grep -F -A5 "name: ${save_step}" "${core}" || true)"
  grep -Fq "inputs.cache_mode == 'seed'" <<<"${step_block}" || {
    echo "FAIL: ${save_step} must require inputs.cache_mode == 'seed'" >&2
    exit 1
  }
done

if grep -Eq 'debug_artifacts|marble-debug-|Upload debug artifacts|retention-days: 7' "${core}"; then
  echo "FAIL: debug artifact upload path must stay removed" >&2
  exit 1
fi

# Object caches: save on failure too (!cancelled), not success-only — keeps partial compile work.
for cache_step in 'Save ccache (GHA)' 'Save ThinLTO cache (GHA)' 'Pack cache bundle (GHCR seed)'; do
  cache_step_block="$(grep -F -A3 "name: ${cache_step}" "${core}" || true)"
  grep -Fq 'always()' <<<"${cache_step_block}" || {
    echo "FAIL: ${cache_step} must use always() so it runs after a failed build" >&2
    exit 1
  }
  grep -Fq '!cancelled()' <<<"${cache_step_block}" || {
    echo "FAIL: ${cache_step} must guard against cancellation via !cancelled()" >&2
    exit 1
  }
done
if grep -q 'success()' < <(grep -E 'Save ccache|Save ThinLTO cache|Pack cache bundle' -A6 "${core}"); then
  echo "FAIL: object-cache save must not be success()-only (partial compiles should persist)" >&2
  exit 1
fi

grep -Fq 'CCACHE_COMPILERCHECK=content' scripts/build-kernel.sh || {
  echo "FAIL: ccache compiler validation is not content-based" >&2
  exit 1
}

grep -Fq 'ccache -M 4G' scripts/build-kernel.sh || {
  echo "FAIL: ccache maximum for Clang is not 4 GiB" >&2
  exit 1
}

grep -Fq 'ccache -M 6G' scripts/build-kernel.sh || {
  echo "FAIL: ccache maximum for LLVM is not 6 GiB" >&2
  exit 1
}

grep -Fq 'ccache -c || true' scripts/build-kernel.sh || {
  echo "FAIL: build-kernel.sh should run ccache -c to keep restored caches bounded" >&2
  exit 1
}

grep -Fq 'JOBS_CAP > 0 && JOBS > JOBS_CAP' scripts/build-kernel.sh || {
  echo "FAIL: build-kernel.sh must guard JOBS_CAP > 0 && JOBS > JOBS_CAP" >&2
  exit 1
}

grep -Fq -- '--thinlto-cache-policy=cache_size_bytes=2g:cache_size_files=100000' scripts/build-kernel.sh || {
  echo "FAIL: build-kernel.sh ThinLTO wrapper missing cache size/files policy" >&2
  exit 1
}

grep -Fq 'ENABLE_CCACHE_COMPRESS="${ENABLE_CCACHE_COMPRESS:-false}"' scripts/build-kernel.sh || {
  echo "FAIL: ENABLE_CCACHE_COMPRESS must default to false in build-kernel.sh" >&2
  exit 1
}
grep -Fq 'unset CCACHE_COMPRESS' scripts/build-kernel.sh || {
  echo "FAIL: build-kernel.sh must unset CCACHE_COMPRESS before invoking ccache" >&2
  exit 1
}
if grep -Eq '^[[:space:]]+CCACHE_COMPRESS:' "${core}"; then
  echo "FAIL: build-core.yml must not export CCACHE_COMPRESS directly (ccache rejects \"false\")" >&2
  exit 1
fi

grep -Fq 'compression_level=1' scripts/build-kernel.sh || {
  echo "FAIL: ccache compression_level=1 should be configured when supported" >&2
  exit 1
}

grep -Fq 'lto${lto_mode}' .github/workflows/build-core.yml || \
  grep -Fq -- '-lto' .github/workflows/build-core.yml || {
  echo "FAIL: ccache key must include LTO mode in its identity" >&2
  exit 1
}

grep -Fq 'echo "lto=${LTO:-thin}"' .github/workflows/build-core.yml || {
  echo "FAIL: build-info.txt must record lto mode" >&2
  exit 1
}

[[ ! -e scripts/lib/summary-common.sh ]] || {
  echo "FAIL: removed dead helper scripts/lib/summary-common.sh must not reappear" >&2
  exit 1
}

[[ -f scripts/lib/git-common.sh ]] || {
  echo "FAIL: shared git helper library scripts/lib/git-common.sh is missing" >&2
  exit 1
}

[[ -f scripts/install-oras.sh ]] || {
  echo "FAIL: shared ORAS installer scripts/install-oras.sh is missing" >&2
  exit 1
}

grep -Fq 'marble.py" build-summary' scripts/generate-build-summary.sh || {
  echo "FAIL: single summary does not delegate to scripts/marble.py" >&2
  exit 1
}

grep -Fq 'marble.py" matrix-summary' scripts/generate-matrix-summary.sh || {
  echo "FAIL: matrix summary does not delegate to scripts/marble.py" >&2
  exit 1
}

if grep -Fq 'CCACHE_COMPILERCHECK=none' scripts/build-kernel.sh; then
  echo "FAIL: unsafe ccache compiler checking remains enabled" >&2
  exit 1
fi

[[ ! -e .github/workflows/build-marble.yml ]] || {
  echo "FAIL: obsolete single-build workflow must be removed" >&2
  exit 1
}

[[ ! -e .github/workflows/release-core.yml ]] || {
  echo "FAIL: obsolete same-run release workflow must be removed" >&2
  exit 1
}

wrapper="${matrix}"
grep -Fq 'uses: ./.github/workflows/build-core.yml' "${wrapper}" || {
  echo "FAIL: ${wrapper} does not call the reusable build workflow" >&2
  exit 1
}
if grep -Eq 'apt-get|actions/cache(@|/)' "${wrapper}"; then
  echo "FAIL: ${wrapper} still duplicates core build setup" >&2
  exit 1
fi
if grep -Fq 'debug_artifacts' "${wrapper}"; then
  echo "FAIL: ${wrapper} still exposes debug artifact input" >&2
  exit 1
fi
grep -Fq 'concurrency:' "${wrapper}" || {
  echo "FAIL: ${wrapper} does not guard duplicate workflow runs with concurrency" >&2
  exit 1
}

for preset in melt evolution_x synkaeon_6_6; do
  grep -Fq "build_source_${preset}:" "${matrix}" || {
    echo "FAIL: matrix workflow missing kernel source checkbox: build_source_${preset}" >&2
    exit 1
  }
done
if ! awk '
  /^      build_source_melt:/ { in_block=1 }
  in_block && /^      build_source_lineageos_branch:/ { exit }
  in_block && /default: false/ { ok=1 }
  END { exit(ok ? 0 : 1) }
' "${matrix}"; then
  echo "FAIL: build_source_melt must default to false in the workflow UI" >&2
  exit 1
fi
grep -Fq 'build_source_lineageos_branch:' "${matrix}" || {
  echo "FAIL: matrix workflow missing lineageos branch selector" >&2
  exit 1
}
for branch_opt in none lineage-23.2 lineage-24.0 both; do
  grep -Fq -- "- ${branch_opt}" "${matrix}" || {
    echo "FAIL: lineageos branch selector missing option: ${branch_opt}" >&2
    exit 1
  }
done
if grep -Eq '^      build_source_lineageos:' "${matrix}"; then
  echo "FAIL: lineageos should use the branch selector, not a checkbox" >&2
  exit 1
fi
grep -Fq 'build_source_aosp_pablo_branch:' "${matrix}" || {
  echo "FAIL: matrix workflow missing aosp-pablo branch selector" >&2
  exit 1
}
synk_input_block="$(awk '/^      build_source_synkaeon_6_6:/{f=1; next} f && /^      [a-z]/{exit} f' "${matrix}")"
grep -Fq 'type: choice' <<<"${synk_input_block}" || {
  echo "FAIL: build_source_synkaeon_6_6 must be a choice dropdown" >&2
  exit 1
}
for synk_opt in 'none' 'latest' '"6.6.164"' '"6.6.144"' 'all'; do
  grep -Fq -- "- ${synk_opt}" <<<"${synk_input_block}" || {
    echo "FAIL: synkaeon version selector missing option: ${synk_opt}" >&2
    exit 1
  }
done
for branch_opt in 'none' '"16"' '"17"' 'both'; do
  grep -Fq -- "- ${branch_opt}" "${matrix}" || {
    echo "FAIL: aosp-pablo branch selector missing option: ${branch_opt}" >&2
    exit 1
  }
done
if grep -Eq '^      build_source_aosp_pablo:' "${matrix}"; then
  echo "FAIL: aosp-pablo should use the branch selector, not a checkbox" >&2
  exit 1
fi
if grep -Eq 'build_source_pa_gr_branch|BUILD_SOURCE_PA_GR_BRANCH' "${matrix}"; then
  echo "FAIL: removed pa-gr branch selector must not remain in build-matrix.yml" >&2
  exit 1
fi
if grep -Eq '^      kernel_source:$|inputs\.kernel_source' "${matrix}"; then
  echo "FAIL: obsolete kernel_source preset shortcut input remains" >&2
  exit 1
fi
grep -Fq 'build_source_all:' "${matrix}" || {
  echo "FAIL: matrix workflow missing build_source_all checkbox" >&2
  exit 1
}
grep -Fq 'src. ALL · 7 presets' "${matrix}" || {
  echo "FAIL: build_source_all description should say 'src. ALL · 7 presets'" >&2
  exit 1
}
for mgr_input in build_sukisu_nova build_bakasu build_finasu; do
  grep -Fq "${mgr_input}:" "${matrix}" || {
    echo "FAIL: matrix workflow missing manager input: ${mgr_input}" >&2
    exit 1
  }
done
if grep -Eq '^      build_sukisu_ultra:|^      build_resukisu:' "${matrix}"; then
  echo "FAIL: obsolete sukisu-ultra/resukisu inputs remain in build-matrix.yml" >&2
  exit 1
fi
grep -Fq -- '- v2.4.0' "${matrix}" || {
  echo "FAIL: matrix workflow susfs_version missing option: v2.4.0" >&2
  exit 1
}
if grep -Eq 'ui_separator_manager_fake_button|ui_separator_config_fake_button|inputs\.ui_separator_|UI_SEPARATOR_' "${matrix}"; then
  echo "FAIL: fake UI separator inputs must be removed from build-matrix.yml" >&2
  exit 1
fi

for out_key in \
  'seed_melt_matrix:' \
  'has_seed_melt:' \
  'fanout_melt_matrix:' \
  'has_fanout_melt:' \
  'seed_los_matrix:' \
  'has_seed_los:' \
  'fanout_los_matrix:' \
  'has_fanout_los:' \
  'prefetched_refs_json:' \
  'susfs_bundle_artifact:'
do
  grep -Fq "${out_key}" "${matrix}" || {
    echo "FAIL: matrix setup missing output: ${out_key}" >&2
    exit 1
  }
done

for seed_fanout_pattern in \
  '  seed-melt:' \
  '  fanout-melt:' \
  '  seed-los:' \
  '  fanout-los:' \
  '  finalize:' \
  'needs.setup.outputs.seed_melt_matrix' \
  'needs.setup.outputs.fanout_melt_matrix' \
  'needs.setup.outputs.seed_los_matrix' \
  'needs.setup.outputs.fanout_los_matrix' \
  "needs.setup.outputs.has_seed_melt == 'true'" \
  "needs.setup.outputs.has_fanout_melt == 'true'" \
  "needs.setup.outputs.has_seed_los == 'true'" \
  "needs.setup.outputs.has_fanout_los == 'true'" \
  'max-parallel: 16' \
  'cache_mode: seed' \
  'cache_mode: restore-only' \
  'resolve-shared-refs.sh' \
  'cache_backend' \
  'ccache_compress' \
  'prefetched_refs_json' \
  'susfs_bundle_artifact' \
  'susfs4ksu-bundle'
do
  grep -Fq "${seed_fanout_pattern}" "${matrix}" || {
    echo "FAIL: matrix workflow missing seed/fanout/lane pattern: ${seed_fanout_pattern}" >&2
    exit 1
  }
done

grep -Fq 'apply-kernel-source-patches.sh' "${core}" || {
  echo "FAIL: build-core does not apply optional kernel source-local patches" >&2
  exit 1
}

grep -Fq 'BUILD_SOURCE_SYNKAEON_6_6: ${{ inputs.build_source_synkaeon_6_6 }}' "${matrix}" || {
  echo "FAIL: matrix workflow does not wire build_source_synkaeon_6_6 to the generator" >&2
  exit 1
}
grep -Fq 'SOURCE_REF: ${{ inputs.source_ref }}' "${matrix}" || {
  echo "FAIL: matrix workflow does not wire source_ref to the generator" >&2
  exit 1
}
grep -Fq 'source_ref: ${{ matrix.source_ref }}' "${matrix}" || {
  echo "FAIL: matrix workflow does not pass matrix.source_ref to build-core" >&2
  exit 1
}
grep -Fq 'BUILD_SOURCE_LINEAGEOS_BRANCH: ${{ inputs.build_source_lineageos_branch }}' "${matrix}" || {
  echo "FAIL: matrix workflow does not wire the lineageos branch selector to the generator" >&2
  exit 1
}
grep -Fq "find matrix-artifacts -type f -name build-info.txt" "${matrix}" || {
  echo "FAIL: draft release must derive kernel source(s) from build artifacts" >&2
  exit 1
}

[[ -f scripts/apply-kernel-source-patches.sh ]] || {
  echo "FAIL: apply-kernel-source-patches.sh missing" >&2
  exit 1
}

grep -Fq 'kernel_source: ${{ matrix.kernel_source }}' "${matrix}" || {
  echo "FAIL: matrix workflow does not pass matrix.kernel_source to build-core" >&2
  exit 1
}

grep -Fq 'scripts/resolve-kernel-source.sh' "${core}" || {
  echo "FAIL: build-core does not resolve kernel source presets" >&2
  exit 1
}

[[ -f config/kernel-sources.json ]] || {
  echo "FAIL: config/kernel-sources.json is missing" >&2
  exit 1
}

grep -Fq 'toolchain:' "${matrix}" || {
  echo "FAIL: matrix workflow does not expose the toolchain selector" >&2
  exit 1
}

grep -Fq 'default: auto' "${matrix}" || {
  echo "FAIL: matrix workflow must default toolchain to auto" >&2
  exit 1
}

grep -Fq -- '- auto' "${matrix}" || {
  echo "FAIL: matrix workflow must expose auto toolchain option" >&2
  exit 1
}

grep -Fq 'llvm-22.1.8' "${matrix}" || {
  echo "FAIL: matrix workflow does not expose LLVM 22.1.8 as an option" >&2
  exit 1
}

grep -Fq 'inputs.toolchain' "${wrapper}" || {
  echo "FAIL: matrix concurrency or wiring must reference inputs.toolchain" >&2
  exit 1
}

grep -Fq 'resolve-toolchain.sh' "${core}" || {
  echo "FAIL: build-core must call scripts/resolve-toolchain.sh" >&2
  exit 1
}

grep -Fq 'toolchain: ${{ inputs.toolchain }}' "${matrix}" || {
  echo "FAIL: matrix workflow does not pass the selected toolchain to build-core" >&2
  exit 1
}

grep -Fq 'lto:' "${matrix}" || {
  echo "FAIL: matrix workflow does not expose the lto input" >&2
  exit 1
}

grep -Fq 'default: thin' "${matrix}" || {
  echo "FAIL: matrix workflow must default lto to thin" >&2
  exit 1
}

for lto_opt in none thin full; do
  grep -Fq -- "- ${lto_opt}" "${matrix}" || {
    echo "FAIL: matrix workflow missing lto option: ${lto_opt}" >&2
    exit 1
  }
done

grep -Fq 'lto: ${{ inputs.lto }}' "${matrix}" || {
  echo "FAIL: matrix workflow does not pass lto to build-core" >&2
  exit 1
}

grep -Fq 'inputs.lto' "${wrapper}" || {
  echo "FAIL: matrix concurrency or wiring must reference inputs.lto" >&2
  exit 1
}

if ! grep -Eq 'LTO: \$\{\{ inputs\.lto \}\}|inputs\.lto' "${core}"; then
  echo "FAIL: build-core must wire LTO env or inputs.lto" >&2
  exit 1
fi

if ! grep -Fq 'Setup swap for LTO' "${core}" || ! grep -Fq 'swap_file="/swapfile"' "${core}"; then
  echo "FAIL: build-core must set up explicit /swapfile swap for LTO builds" >&2
  exit 1
fi

if grep -Fq 'pierotofy/set-swap-space' "${core}"; then
  echo "FAIL: build-core must not use pierotofy/set-swap-space (breaks /dev/zram0 on AWS runners)" >&2
  exit 1
fi

required_toolchain_patterns=(
  'Prepare build environment'
  'sha256sum -c -'
  'LLVM_22_1_8_URL'
  'LLVM_22_1_8_SHA256'
  'ACTIVE_TOOLCHAIN_VERSION'
  'ACTIVE_TOOLCHAIN_ID'
  'ACTIVE_TOOLCHAIN_DIGEST'
)
for pattern in "${required_toolchain_patterns[@]}"; do
  grep -Fq -- "${pattern}" "${core}" || {
    echo "FAIL: build-core missing toolchain pattern: ${pattern}" >&2
    exit 1
  }
done

grep -Fq 'create_draft_release:' "${matrix}" || {
  echo "FAIL: matrix workflow does not expose the draft release input" >&2
  exit 1
}

grep -Fq 'create_draft_release: true' "${matrix}" && {
  echo "FAIL: draft release input must default to false" >&2
  exit 1
}

# Batched finalize job owns summary generation + single-VM actions/attest.
finalize_job="$(awk '/^  finalize:/{f=1; next} f && /^  [a-zA-Z0-9_-]+:/{exit} f' "${matrix}")"
[[ -n "${finalize_job}" ]] || {
  echo "FAIL: matrix workflow missing jobs.finalize block" >&2
  exit 1
}
for finalize_pattern in \
  'contents: read' \
  'actions: read' \
  'id-token: write' \
  'attestations: write' \
  'actions/attest@1e69f48acb82d1966a394da916b4c1698aa569d6' \
  'matrix-artifacts/*/*.zip' \
  'scripts/generate-matrix-summary.sh' \
  'seed-melt' \
  'fanout-melt' \
  'seed-los' \
  'fanout-los'
do
  grep -Fq -- "${finalize_pattern}" <<<"${finalize_job}" || {
    echo "FAIL: jobs.finalize missing pattern: ${finalize_pattern}" >&2
    exit 1
  }
done
if grep -Eq 'contents: write|packages: write' < <(grep -v '^[[:space:]]*#' <<<"${finalize_job}"); then
  echo "FAIL: jobs.finalize must not grant contents:write or packages:write" >&2
  exit 1
fi

grep -Fq 'name: Create ZIP-only draft release' "${matrix}" || {
  echo "FAIL: matrix workflow does not create releases from successful same-run artifacts" >&2
  exit 1
}

release_job="$(awk '/^  release:/{f=1; next} f && /^  [a-zA-Z0-9_-]+:/{exit} f' "${matrix}")"
[[ -n "${release_job}" ]] || {
  echo "FAIL: matrix workflow missing jobs.release block" >&2
  exit 1
}
if grep -Eq 'id-token: write|attestations: write|packages: write' < <(grep -v '^[[:space:]]*#' <<<"${release_job}"); then
  echo "FAIL: jobs.release must stay isolated to contents:write only (plus actions:read)" >&2
  exit 1
fi

required_matrix_release_patterns=(
  'inputs.create_draft_release == true'
  'finalize'
  "needs.finalize.result == 'success'"
  'marble-all-r'
  'marble-multi-'
  'contents: write'
  'bash scripts/prepare-promoted-release.sh'
  'mapfile -t release_assets < release-assets.txt'
  'gh release create "${tag}" "${release_assets[@]}"'
  '--draft'
  '--target "${GITHUB_SHA}"'
)
for pattern in "${required_matrix_release_patterns[@]}"; do
  grep -Fq -- "${pattern}" <<<"${release_job}" || {
    echo "FAIL: matrix release job missing pattern: ${pattern}" >&2
    exit 1
  }
done

if grep -Eq 'make_release|environment: release-approval|build_run_id|run-id:|github-token:' "${matrix}"; then
  echo "FAIL: matrix release flow must not use old promotion inputs or environment deployments" >&2
  exit 1
fi

grep -Fq 'bash scripts/generate-build-matrix.sh' .github/workflows/build-matrix.yml || {
  echo "FAIL: matrix workflow is not using the data-driven matrix generator" >&2
  exit 1
}

grep -Fq 'actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1' \
  .github/workflows/build-matrix.yml || {
  echo "FAIL: matrix setup checkout is not pinned" >&2
  exit 1
}

# Matrix setup runs a fast policy subset; full suite stays in preflight.
required_matrix_setup_tests=(
  'tests/test-workflow-policy.sh'
  'tests/test-lto-policy.sh'
  'tests/test-manager-policy.sh'
  'tests/test-matrix-generator.sh'
  'tests/test-susfs-presets.sh'
)
for setup_test in "${required_matrix_setup_tests[@]}"; do
  grep -Fq "${setup_test}" .github/workflows/build-matrix.yml || {
    echo "FAIL: matrix setup missing fast policy test: ${setup_test}" >&2
    exit 1
  }
done

if grep -Fq 'for test_script in tests/test-*.sh' .github/workflows/build-matrix.yml; then
  echo "FAIL: matrix setup should run a fast subset, not all tests/test-*.sh" >&2
  exit 1
fi

grep -Fq 'marble-matrix-summary-r${{ github.run_number }}' .github/workflows/build-matrix.yml || {
  echo "FAIL: matrix workflow must upload combined summary artifact" >&2
  exit 1
}

grep -Fq 'actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9' .github/workflows/build-matrix.yml || {
  echo "FAIL: matrix summary upload must use the pinned upload-artifact action" >&2
  exit 1
}

grep -Fq 'matrix-summary-release.md' .github/workflows/build-matrix.yml || {
  echo "FAIL: draft release must prefer matrix-summary-release.md (no CI cache section)" >&2
  exit 1
}

grep -Fq 'publish_step_summary: false' .github/workflows/build-matrix.yml || {
  echo "FAIL: matrix child jobs should not publish separate job summaries" >&2
  exit 1
}

grep -Fq 'scripts/generate-matrix-summary.sh' .github/workflows/build-matrix.yml || {
  echo "FAIL: matrix workflow does not generate a combined summary" >&2
  exit 1
}

grep -Fq 'pattern: marble-flash-*-r${{ github.run_number }}' .github/workflows/build-matrix.yml || {
  echo "FAIL: matrix workflow does not download all matrix flash artifacts by pattern" >&2
  exit 1
}

[[ -f .github/dependabot.yml ]] || {
  echo "FAIL: Dependabot configuration is missing" >&2
  exit 1
}
grep -Fq 'package-ecosystem: github-actions' .github/dependabot.yml || {
  echo "FAIL: Dependabot does not track GitHub Actions" >&2
  exit 1
}
grep -Fq 'package-ecosystem: docker' .github/dependabot.yml || {
  echo "FAIL: Dependabot does not track Docker images" >&2
  exit 1
}
grep -Fq 'directory: /docker' .github/dependabot.yml || {
  echo "FAIL: Dependabot docker ecosystem must target /docker" >&2
  exit 1
}

[[ -f .github/workflows/build-env-images.yml ]] || {
  echo "FAIL: optional GHCR builder image workflow is missing" >&2
  exit 1
}
[[ -f docker/Dockerfile.marble-env ]] || {
  echo "FAIL: Dockerfile.marble-env is missing" >&2
  exit 1
}
for docker_pattern in ANYKERNEL3_REF ORAS_VERSION; do
  grep -Fq "${docker_pattern}" docker/Dockerfile.marble-env || {
    echo "FAIL: Dockerfile.marble-env missing pattern: ${docker_pattern}" >&2
    exit 1
  }
done

[[ -f "${maintenance}" ]] || {
  echo "FAIL: maintenance workflow is missing" >&2
  exit 1
}
for maint_pattern in 'schedule:' 'dry_run' 'marble-cache'; do
  grep -Fq "${maint_pattern}" "${maintenance}" || {
    echo "FAIL: maintenance workflow missing pattern: ${maint_pattern}" >&2
    exit 1
  }
done

[[ -f "${preflight}" ]] || {
  echo "FAIL: preflight workflow is missing" >&2
  exit 1
}

for pattern in \
  'for test_script in tests/test-*.sh' \
  'bash -n scripts/*.sh scripts/lib/*.sh tests/*.sh' \
  'python3 -m unittest discover' \
  'actionlint' \
  'shellcheck -e SC1090,SC1091,SC2016,SC2153,SC2154'
do
  grep -Fq "${pattern}" "${preflight}" || {
    echo "FAIL: preflight workflow missing pattern: ${pattern}" >&2
    exit 1
  }
done

for pattern in \
  "needs.setup.result == 'success'" \
  'timeout-minutes: 10'
do
  grep -Fq "${pattern}" "${matrix}" || {
    echo "FAIL: matrix workflow missing safety pattern: ${pattern}" >&2
    exit 1
  }
done

for pattern in "steps.cache-context.outputs.key != ''" "steps.cache-context.outputs.thinlto_key != ''" 'find "${patch_dir}" -type f -print0'; do
  grep -Fq "${pattern}" "${core}" || {
    echo "FAIL: build-core missing Phase 0/1 pattern: ${pattern}" >&2
    exit 1
  }
done

grep -Fq 'timeout-minutes: 10' "${preflight}" || {
  echo "FAIL: preflight workflow missing timeout-minutes: 10" >&2
  exit 1
}

[[ ! -e "${promote}" ]] || {
  echo "FAIL: separate promote workflow must be removed for same-run draft releases" >&2
  exit 1
}

if grep -Fq 'contents: write' "${core}"; then
  echo "FAIL: build-core.yml should stay read-only; release writes belong in build-matrix.yml release job" >&2
  exit 1
fi

# Additional workflow, Docker, maintenance, and preflight invariants
for dead_core_sym in flash_artifact_name sanitize_oci_tag; do
  if grep -Fq "${dead_core_sym}" "${core}"; then
    echo "FAIL: build-core.yml must not contain removed symbol: ${dead_core_sym}" >&2
    exit 1
  fi
done

for core_inv in \
  'allow_in_tree_ksu_conflicts:' \
  'CACHE_BACKEND' \
  'CACHE_MODE' \
  'bash scripts/oci-cache.sh tag' \
  'scripts/install-oras.sh' \
  'SKIP_LOGIN="true"' \
  'trap '\''oras logout ghcr.io' \
  'cache_restore_tier="disabled"' \
  'GHA_THINLTO_HIT' \
  'all_caches_exact_hit' \
  'rm -rf kernel-source/out' \
  'in_tree_ksu'
do
  grep -Fq "${core_inv}" "${core}" || {
    echo "FAIL: build-core.yml missing invariant: ${core_inv}" >&2
    exit 1
  }
done

if ! awk '
  /^      susfs_kernel_branch:/ { in_block=1; next }
  in_block && /^      [a-z_]+:/ { exit }
  in_block && /default: gki-android12-5.10/ { ok=1 }
  END { exit(ok ? 0 : 1) }
' "${core}"; then
  echo "FAIL: build-core.yml susfs_kernel_branch must default to gki-android12-5.10" >&2
  exit 1
fi

cfg_step="$(awk '/name: Resolve & validate config/{f=1; next} f && /- name:/{exit} f' "${core}")"
val_line="$(grep -n 'CACHE_BACKEND\|CACHE_MODE\|SOURCE_REF' <<<"${cfg_step}" | head -n1 | cut -d: -f1 || true)"
res_line="$(grep -n 'resolve-kernel-source.sh' <<<"${cfg_step}" | head -n1 | cut -d: -f1 || true)"
if [[ -z "${val_line}" || -z "${res_line}" || "${val_line}" -ge "${res_line}" ]]; then
  echo "FAIL: build-core.yml must validate raw SOURCE_REF/CACHE_BACKEND/CACHE_MODE before resolve-kernel-source.sh" >&2
  exit 1
fi
src_env_line="$(grep -n '^          source release/kernel-source.env$' <<<"${cfg_step}" | head -n1 | cut -d: -f1 || true)"
tc_exp_line="$(grep -n '^          export TOOLCHAIN=' <<<"${cfg_step}" | head -n1 | cut -d: -f1 || true)"
vi_line="$(grep -n '^          bash scripts/validate-inputs.sh$' <<<"${cfg_step}" | head -n1 | cut -d: -f1 || true)"
if [[ -z "${src_env_line}" || -z "${tc_exp_line}" || -z "${vi_line}" || "${src_env_line}" -ge "${vi_line}" || "${tc_exp_line}" -ge "${vi_line}" ]]; then
  echo "FAIL: build-core.yml must source release/kernel-source.env and export TOOLCHAIN before validate-inputs.sh" >&2
  exit 1
fi

grep -Fq 'scripts/install-oras.sh' <<<"${build_job}" || {
  echo "FAIL: jobs.build must install ORAS via scripts/install-oras.sh" >&2
  exit 1
}
for save_inv in \
  'scripts/install-oras.sh' \
  'SKIP_LOGIN="true"' \
  'Warn on cache bundle download failure' \
  'continue-on-error: true'
do
  grep -Fq "${save_inv}" <<<"${save_cache_job}" || {
    echo "FAIL: jobs.save-cache missing invariant: ${save_inv}" >&2
    exit 1
  }
done
for upload_name in 'Upload flashable artifact' 'Upload cache bundle (GHCR seed)'; do
  upload_block="$(awk -v t="name: ${upload_name}" 'index($0,t){f=1; next} f && (/^[[:space:]]*- name:/ || /^  [a-zA-Z0-9_-]+:/){exit} f' "${core}")"
  grep -Fq 'overwrite: true' <<<"${upload_block}" || {
    echo "FAIL: ${upload_name} must set overwrite: true" >&2
    exit 1
  }
done

# build-matrix.yml invariants
grep -Fq 'allow_in_tree_ksu_conflicts:' "${matrix}" || {
  echo "FAIL: build-matrix.yml missing allow_in_tree_ksu_conflicts input" >&2
  exit 1
}
grep -Fq 'use_env_container:' "${matrix}" || {
  echo "FAIL: build-matrix.yml missing use_env_container input" >&2
  exit 1
}
grep -Fq 'env_container_image:' "${core}" || {
  echo "FAIL: build-core.yml missing env_container_image input" >&2
  exit 1
}
grep -Fq "fromJSON(inputs.env_container_image == '' && 'null'" "${core}" || {
  echo "FAIL: build-core.yml missing conditional container fromJSON null fallback" >&2
  exit 1
}
grep -Fq 'shell: bash' <<<"${build_job}" || {
  echo "FAIL: jobs.build must set defaults.run.shell: bash for container runs" >&2
  exit 1
}
grep -Fq '/etc/marble-env-image' "${core}" || {
  echo "FAIL: build-core.yml missing prebaked_env marker check" >&2
  exit 1
}
grep -Fq '/etc/marble-env-image' docker/Dockerfile.marble-env || {
  echo "FAIL: Dockerfile.marble-env missing /etc/marble-env-image marker" >&2
  exit 1
}
grep -Fq 'include_file_mtime,include_file_ctime,time_macros,file_macro' scripts/build-kernel.sh || {
  echo "FAIL: build-kernel.sh missing include_file_ctime in CCACHE_SLOPPINESS" >&2
  exit 1
}
grep -Fq 'ccache --show-stats -v' scripts/build-kernel.sh || {
  echo "FAIL: build-kernel.sh missing verbose ccache stats stdout diagnostics" >&2
  exit 1
}
input_count="$(awk '
  /^    inputs:/ { in_inputs=1; next }
  in_inputs && /^permissions:/ { exit }
  in_inputs && /^      [a-z0-9_]+:/ { count++ }
  END { print count+0 }
' "${matrix}")"
[[ "${input_count}" -eq 25 ]] || {
  echo "FAIL: expected 25 workflow_dispatch inputs in build-matrix.yml (got ${input_count})" >&2
  exit 1
}
concurrency_block="$(awk '/^concurrency:/{f=1; next} f && /^[a-z]/{exit} f' "${matrix}")"
for conc_key in \
  inputs.build_source_synkaeon_6_6 \
  inputs.susfs_version \
  inputs.susfs_ref \
  inputs.source_ref \
  inputs.enable_ccache \
  inputs.cache_backend \
  inputs.ccache_compress \
  inputs.create_draft_release \
  inputs.allow_in_tree_ksu_conflicts \
  inputs.use_env_container \
  inputs.build_finasu
do
  grep -Fq "${conc_key}" <<<"${concurrency_block}" || {
    echo "FAIL: build-matrix.yml concurrency.group missing ${conc_key}" >&2
    exit 1
  }
done

setup_outputs="$(awk '
  /^  setup:/ { in_setup=1; next }
  in_setup && /^    outputs:/ { in_out=1; next }
  in_out && /^    steps:/ { exit }
  in_out { print }
' "${matrix}")"
for removed_out in 'matrix:' 'seed_matrix:' 'fanout_matrix:' 'has_fanout:'; do
  if grep -Eq "^      ${removed_out}" <<<"${setup_outputs}"; then
    echo "FAIL: build-matrix.yml setup.outputs must not expose unused output ${removed_out}" >&2
    exit 1
  fi
done
grep -Eq '^      total_jobs:' <<<"${setup_outputs}" || {
  echo "FAIL: build-matrix.yml setup.outputs must expose total_jobs" >&2
  exit 1
}

fanout_melt_job="$(awk '/^  fanout-melt:/{f=1; next} f && /^  [a-zA-Z0-9_-]+:/{exit} f' "${matrix}")"
grep -Fq "needs.seed-melt.result != 'skipped'" <<<"${fanout_melt_job}" || {
  echo "FAIL: fanout-melt must check needs.seed-melt.result != 'skipped'" >&2
  exit 1
}
fanout_los_job="$(awk '/^  fanout-los:/{f=1; next} f && /^  [a-zA-Z0-9_-]+:/{exit} f' "${matrix}")"
grep -Fq "needs.seed-los.result != 'skipped'" <<<"${fanout_los_job}" || {
  echo "FAIL: fanout-los must check needs.seed-los.result != 'skipped'" >&2
  exit 1
}

for upload_name in 'Upload shared SUSFS bundle' 'Upload combined summary'; do
  upload_block="$(awk -v t="name: ${upload_name}" 'index($0,t){f=1; next} f && (/^[[:space:]]*- name:/ || /^  [a-zA-Z0-9_-]+:/){exit} f' "${matrix}")"
  grep -Fq 'overwrite: true' <<<"${upload_block}" || {
    echo "FAIL: ${upload_name} must set overwrite: true" >&2
    exit 1
  }
done

for fin_inv in \
  'continue-on-error: true' \
  'EXPECTED_JOBS: ${{ needs.setup.outputs.total_jobs }}' \
  'ALLOW_EMPTY: "true"' \
  "steps.summary.outputs.has_summary == 'true'"
do
  grep -Fq "${fin_inv}" <<<"${finalize_job}" || {
    echo "FAIL: jobs.finalize missing invariant: ${fin_inv}" >&2
    exit 1
  }
done

# build-env-images.yml + Dockerfile invariants
build_env_wf=.github/workflows/build-env-images.yml
for env_inv in \
  'docker/setup-buildx-action@f87e5991a6d7451dcb8d9637bfbc97413f497069' \
  '--provenance=false' \
  '--cache-from' \
  '--cache-to'
do
  grep -Fq -- "${env_inv}" "${build_env_wf}" || {
    echo "FAIL: build-env-images.yml missing invariant: ${env_inv}" >&2
    exit 1
  }
done
for df_inv in \
  'COPY scripts/install-oras.sh' \
  'git config --system --add safe.directory /opt/marble-anykernel3'
do
  grep -Fq "${df_inv}" docker/Dockerfile.marble-env || {
    echo "FAIL: Dockerfile.marble-env missing invariant: ${df_inv}" >&2
    exit 1
  }
done

# maintenance.yml invariants
for maint_inv in \
  "cron: '0 6 * * 0'" \
  'prune_stale_tagged:' \
  'tagged_retention_days:' \
  'default: "90"' \
  'collect_referenced_digests' \
  'always() && !cancelled()' \
  'HTTP 404'
do
  grep -Fq "${maint_inv}" "${maintenance}" || {
    echo "FAIL: maintenance.yml missing invariant: ${maint_inv}" >&2
    exit 1
  }
done

# preflight.yml embedded Python AST check
for pf_inv in \
  'Validate embedded Python syntax in workflows' \
  'ast.parse'
do
  grep -Fq "${pf_inv}" "${preflight}" || {
    echo "FAIL: preflight.yml missing invariant: ${pf_inv}" >&2
    exit 1
  }
done

# Run #62 efficiency & artifact cleanup invariants
for r62_inv in \
  'https://codeload.github.com/${SOURCE_REPO}/tar.gz/${resolved_commit}' \
  '.marble-source-commit' \
  'Skipping ${swap_size_gib}G /swapfile setup' \
  'ccache_pid=' \
  'thinlto_pid=' \
  'active_defconfig_mode="${DEFCONFIG_MODE:-}"' \
  'Deleted temporary cache bundle artifact'
do
  grep -Fq "${r62_inv}" "${core}" || {
    echo "FAIL: build-core.yml missing Run #62 optimization invariant: ${r62_inv}" >&2
    exit 1
  }
done
grep -Fq 'THINLTO_JOBS="${THINLTO_JOBS:-${JOBS}}"' scripts/build-kernel.sh || {
  echo "FAIL: build-kernel.sh should default THINLTO_JOBS to JOBS" >&2
  exit 1
}
grep -Fq '.marble-source-commit' scripts/resolve-refs.sh || {
  echo "FAIL: resolve-refs.sh should read .marble-source-commit when kernel-source has no .git" >&2
  exit 1
}

# Companion assets, diagnostics, reproducibility, and recovery workflow invariants
for comp_inv in \
  'fetch-companions:' \
  "contains(format(',{0},', needs.setup.outputs.unique_managers), ',finasu,')" \
  '--managers finasu' \
  'marble-companion-apks-r' \
  'marble-companion-susfs-r' \
  'COMPANION_ARTIFACTS_DIR: companion-artifacts' \
  'source_date_epoch' \
  'kbuild_build_timestamp'
do
  grep -Fq -- "${comp_inv}" "${matrix}" || {
    echo "FAIL: build-matrix.yml missing companion/timestamp invariant: ${comp_inv}" >&2
    exit 1
  }
done
fetch_comp_job="$(awk '/^  fetch-companions:/{f=1; next} f && /^  [a-zA-Z0-9_-]+:/{exit} f' "${matrix}")"
if grep -Fq 'upload-artifact' <<<"${fetch_comp_job}"; then
  echo "FAIL: pre-build fetch-companions job must not upload artifacts (moved to post-build finalize)" >&2
  exit 1
fi
for fin_comp_inv in \
  'id: fetch-companions' \
  "steps.check-zips.outputs.has_zips == 'true' && steps.fetch-companions.outputs.has_apks == 'true'" \
  "steps.check-zips.outputs.has_zips == 'true' && steps.fetch-companions.outputs.has_susfs_module == 'true'"
do
  grep -Fq "${fin_comp_inv}" <<<"${finalize_job}" || {
    echo "FAIL: jobs.finalize missing post-build companion invariant: ${fin_comp_inv}" >&2
    exit 1
  }
done

for core_inv in \
  'fragment-check.txt' \
  'id: upload-flash' \
  'artifact-url' \
  'artifact-digest' \
  'Collect failure diagnostics' \
  'marble-diag-' \
  'FINASU_CERT_SIZE' \
  'SOURCE_DATE_EPOCH'
do
  grep -Fq "${core_inv}" "${core}" || {
    echo "FAIL: build-core.yml missing diagnostics/companion invariant: ${core_inv}" >&2
    exit 1
  }
done

release_from_run=".github/workflows/release-from-run.yml"
[[ -f "${release_from_run}" ]] || {
  echo "FAIL: release-from-run.yml is missing" >&2
  exit 1
}
for rfr_inv in \
  'run_id:' \
  'include_companions:' \
  'actions/download-artifact@9000827ccba6bdab643e8b6fd33ac0654aef8333' \
  'prepare-promoted-release.sh' \
  'gh release create'
do
  grep -Fq "${rfr_inv}" "${release_from_run}" || {
    echo "FAIL: release-from-run.yml missing invariant: ${rfr_inv}" >&2
    exit 1
  }
done

grep -Fq 'check_susfs_inline.sh' scripts/build-kernel.sh || {
  echo "FAIL: build-kernel.sh should run FinaSU check_susfs_inline.sh after SUSFS patching" >&2
  exit 1
}
if grep -Fq 'check_susfs_inline.sh' scripts/patch-manager.sh; then
  echo "FAIL: patch-manager.sh must not run check_susfs_inline.sh before apply-susfs.sh" >&2
  exit 1
fi
if grep -Fq 'WildKernels-style' scripts/build-kernel.sh; then
  echo "FAIL: stale WildKernels-style comment should be removed from build-kernel.sh" >&2
  exit 1
fi

echo "Workflow policy tests passed"
