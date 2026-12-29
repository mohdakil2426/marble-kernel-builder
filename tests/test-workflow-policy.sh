#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

core=.github/workflows/build-core.yml
preflight=.github/workflows/preflight.yml
matrix=.github/workflows/build-matrix.yml
promote=.github/workflows/promote-release.yml
[[ -f "${core}" ]] || {
  echo "FAIL: reusable build workflow is missing" >&2
  exit 1
}

required_core_patterns=(
  'workflow_call:'
  'contents: read'
  'actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1'
  'actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9'
  'actions/cache/restore@55cc8345863c7cc4c66a329aec7e433d2d1c52a9'
  'actions/cache/save@55cc8345863c7cc4c66a329aec7e433d2d1c52a9'
  'actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9'
  'actions/download-artifact@9000827ccba6bdab643e8b6fd33ac0654aef8333'
  'actions/attest@1e69f48acb82d1966a394da916b4c1698aa569d6'
  'persist-credentials: false'
  'git clone --filter=blob:none --no-checkout --depth=1'
  'sparse-checkout set "${ANDROID_CLANG_VERSION}"'
  'ANDROID_CLANG_REF_COMMIT'
  'LLVM_22_1_8_SHA256'
  'inputs.toolchain'
  'cache_mode:'
  'cache_mode='
  "inputs.cache_mode == 'seed'"
  'compression-level: 0'
  'retention-days: 30'
  'marble-builder-ccache-v5-'
  'Restore ThinLTO cache'
  'Save ThinLTO cache'
  'marble-builder-thinlto-v2-'
  'runner_image_version='
  'ccache_hit='
  'publish_step_summary'
  'Read manager build metadata'
  'Write build-info JSON'
  'kernel-source/release/zip-audit.txt'
  'Generate artifact attestation'
  'name=marble-flash-${{ inputs.artifact_label }}-${BUILD_SCOPE}-r${GITHUB_RUN_NUMBER}'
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

# Security isolation: jobs.build must stay contents:read only with no job-wide GH_TOKEN or OIDC attestation.
build_job="$(awk '/^  build:/{f=1} /^  attest:/{f=0} f' "${core}")"
[[ -n "${build_job}" ]] || {
  echo "FAIL: build-core missing jobs.build block" >&2
  exit 1
}
grep -Fq 'contents: read' <<<"${build_job}" || {
  echo "FAIL: jobs.build must grant contents: read" >&2
  exit 1
}
if grep -Eq 'id-token: write|attestations: write|actions/attest' <<<"${build_job}"; then
  echo "FAIL: jobs.build must not hold OIDC/attestation permissions or run actions/attest" >&2
  exit 1
fi
build_job_env="$(awk '/^    env:/{f=1} /^    steps:/{f=0} f' <<<"${build_job}")"
if grep -Fq 'GH_TOKEN:' <<<"${build_job_env}"; then
  echo "FAIL: jobs.build.env must not expose job-wide GH_TOKEN" >&2
  exit 1
fi
resolve_refs_step="$(awk '/^      - name: Resolve refs$/{f=1; next} f && /^      - name:/{exit} f' <<<"${build_job}")"
grep -Fq 'GH_TOKEN: ${{ github.token }}' <<<"${resolve_refs_step}" || {
  echo "FAIL: Resolve refs step must receive step-scoped GH_TOKEN" >&2
  exit 1
}

# Isolated downstream attest job owns OIDC and attestation permissions.
attest_job="$(awk '/^  attest:/{f=1} f' "${core}")"
[[ -n "${attest_job}" ]] || {
  echo "FAIL: build-core missing isolated jobs.attest job" >&2
  exit 1
}
for attest_pattern in \
  'needs: build' \
  'contents: read' \
  'id-token: write' \
  'attestations: write' \
  'actions/download-artifact@9000827ccba6bdab643e8b6fd33ac0654aef8333' \
  'actions/attest@1e69f48acb82d1966a394da916b4c1698aa569d6'
do
  grep -Fq "${attest_pattern}" <<<"${attest_job}" || {
    echo "FAIL: jobs.attest missing pattern: ${attest_pattern}" >&2
    exit 1
  }
done
if grep -Fq 'contents: write' <<<"${attest_job}"; then
  echo "FAIL: jobs.attest must not grant contents: write" >&2
  exit 1
fi

# Cache saves must be gated by inputs.cache_mode == 'seed'.
for save_step in 'Save ccache' 'Check ThinLTO cache before save' 'Save ThinLTO cache'; do
  step_block="$(grep -F -A3 "name: ${save_step}" "${core}" || true)"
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
grep -Fq '!cancelled()' "${core}" || {
  echo "FAIL: ccache/ThinLTO save must allow failed builds via !cancelled()" >&2
  exit 1
}
if grep -E 'Save ccache|Save ThinLTO cache' -A6 "${core}" | grep -q 'success()'; then
  echo "FAIL: object-cache save must not be success()-only (partial compiles should persist)" >&2
  exit 1
fi
grep -Fq 'always()' "${core}" || {
  echo "FAIL: object-cache save steps should use always() so they run after a failed build" >&2
  exit 1
}

grep -Fq 'CCACHE_COMPILERCHECK=content' scripts/build-kernel.sh || {
  echo "FAIL: ccache compiler validation is not content-based" >&2
  exit 1
}

grep -Fq 'ccache -M 4G' scripts/build-kernel.sh || {
  echo "FAIL: ccache maximum is not 4 GiB" >&2
  exit 1
}

grep -Fq 'compression=true' scripts/build-kernel.sh || {
  echo "FAIL: ccache compression must stay enabled" >&2
  exit 1
}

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

[[ -f scripts/lib/summary-common.sh ]] || {
  echo "FAIL: shared summary helper library is missing" >&2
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

for preset in melt evolution_x; do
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
grep -Fq 'build_source_pa_gr_branch:' "${matrix}" || {
  echo "FAIL: matrix workflow missing pa-gr branch selector" >&2
  exit 1
}
for branch_opt in none calcite vauxite both; do
  grep -Fq -- "- ${branch_opt}" "${matrix}" || {
    echo "FAIL: pa-gr branch selector missing option: ${branch_opt}" >&2
    exit 1
  }
done
if grep -Eq '^      build_source_pa_gr:|^      build_source_pa_gr_vauxite:' "${matrix}"; then
  echo "FAIL: pa-gr should use the branch selector, not separate checkboxes" >&2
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
for mgr_input in build_sukisu_nova build_bakasu; do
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

for out_key in 'matrix:' 'seed_matrix:' 'fanout_matrix:' 'has_fanout:'; do
  grep -Fq "${out_key}" "${matrix}" || {
    echo "FAIL: matrix setup missing output: ${out_key}" >&2
    exit 1
  }
done

for seed_fanout_pattern in \
  '  seed:' \
  '  fanout:' \
  'needs.setup.outputs.seed_matrix' \
  'needs.setup.outputs.fanout_matrix' \
  "needs.setup.outputs.has_fanout == 'true'" \
  'max-parallel: 16' \
  'cache_mode: seed' \
  'cache_mode: restore-only'
do
  grep -Fq "${seed_fanout_pattern}" "${matrix}" || {
    echo "FAIL: matrix workflow missing seed/fanout pattern: ${seed_fanout_pattern}" >&2
    exit 1
  }
done

grep -Fq 'apply-kernel-source-patches.sh' "${core}" || {
  echo "FAIL: build-core does not apply optional kernel source-local patches" >&2
  exit 1
}

[[ -f patches/kernel-sources/pa-gr/shared/series ]] || {
  echo "FAIL: pa-gr shared patch series missing" >&2
  exit 1
}

grep -Fq 'BUILD_SOURCE_PA_GR_BRANCH: ${{ inputs.build_source_pa_gr_branch }}' "${matrix}" || {
  echo "FAIL: matrix workflow does not wire the pa-gr branch selector to the generator" >&2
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

grep -Fq 'Resolve toolchain' "${core}" || {
  echo "FAIL: build-core must resolve toolchain=auto after kernel preset" >&2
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
  'Restore LLVM 22.1.8'
  'Fetch LLVM 22.1.8'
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

grep -Fq 'name: Create ZIP-only draft release' "${matrix}" || {
  echo "FAIL: matrix workflow does not create releases from successful same-run artifacts" >&2
  exit 1
}

required_matrix_release_patterns=(
  'inputs.create_draft_release == true'
  'needs: [seed, fanout, aggregate-summary]'
  "needs.seed.result == 'success' || needs.seed.result == 'skipped'"
  "needs.fanout.result == 'success' || needs.fanout.result == 'skipped'"
  "needs.aggregate-summary.result == 'success'"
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
  grep -Fq -- "${pattern}" "${matrix}" || {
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

grep -Fq 'Generate combined matrix summary' .github/workflows/build-matrix.yml || {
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
  'needs: [setup, seed, fanout]' \
  "needs.setup.result == 'success'" \
  "needs.seed.result != 'skipped' || needs.fanout.result != 'skipped'" \
  'timeout-minutes: 10'
do
  grep -Fq "${pattern}" "${matrix}" || {
    echo "FAIL: matrix workflow missing safety pattern: ${pattern}" >&2
    exit 1
  }
done

for pattern in "steps.cache-context.outputs.key != ''" "steps.cache-context.outputs.thinlto_key != ''" 'find "${patch_dir}" -type f -print0' 'marble-builder-llvm-v2-'; do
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

echo "Workflow policy tests passed"
