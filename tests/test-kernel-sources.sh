#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"
PYTHON="${PYTHON:-python3}"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

assert_contains() {
  local haystack="$1"
  local needle="$2"
  if [[ "${haystack}" != *"${needle}"* ]]; then
    echo "FAIL: expected to find '${needle}' in output" >&2
    echo "${haystack}" >&2
    exit 1
  fi
}

# Exactly 7 presets (no pa-gr)
"${PYTHON}" - <<'PY'
import json
from pathlib import Path

presets = json.loads(Path("config/kernel-sources.json").read_text(encoding="utf-8"))
expected = {
    "melt",
    "lineageos-23.2",
    "lineageos-24.0",
    "evolution-x",
    "synkaeon-6.6",
    "aosp-pablo-16",
    "aosp-pablo-17",
}
assert set(presets) == expected, f"unexpected presets: {sorted(presets)}"
assert len(presets) == 7, len(presets)
assert "pa-gr-calcite" not in presets and "pa-gr-vauxite" not in presets
assert presets["synkaeon-6.6"]["in_tree_ksu"] is True
assert presets["synkaeon-6.6"]["kernel_base"] == "android15-6.6"
assert "vendor/waipio_perf.config" in presets["synkaeon-6.6"]["config_fragments"]
PY

# Default melt preset
out="$(
  cd "${tmp_dir}"
  mkdir -p config scripts release
  cp "${repo_root}/config/kernel-sources.json" config/
  cp "${repo_root}/scripts/marble.py" scripts/
  cp -R "${repo_root}/scripts/marble_lib" scripts/
  cp "${repo_root}/scripts/resolve-kernel-source.sh" scripts/
  KERNEL_SOURCE=melt SOURCE_REF='' PYTHON="${PYTHON}" bash scripts/resolve-kernel-source.sh
  cat release/kernel-source.env
)"
assert_contains "${out}" "SOURCE_REPO=mohdakil2426/android_kernel_xiaomi_marble"
assert_contains "${out}" "SOURCE_REF=melt-rebase"
assert_contains "${out}" "DEFCONFIG_MODE=single"
assert_contains "${out}" "DEFCONFIG=marble_defconfig"
assert_contains "${out}" "SUPPORTED_ROM_LABEL=HyperOS"
assert_contains "${out}" "KERNEL_SOURCE_AUTHOR=Melt"

# LOS multi-fragment presets
for preset_repo in \
  "lineageos-23.2|LineageOS/android_kernel_xiaomi_sm8450|lineage-23.2|LineageOS" \
  "lineageos-24.0|LineageOS/android_kernel_xiaomi_sm8450|lineage-24.0|LineageOS" \
  "evolution-x|Evolution-X-Devices/kernel_xiaomi_sm8450|cnb|Evolution-X" \
  "synkaeon-6.6|Synkaeon-Devices/kernel_xiaomi_sm8450|cnb-6.6|Synkaeon" \
  "aosp-pablo-16|aosp-pablo/android_kernel_xiaomi_sm8450|16|aosp-pablo" \
  "aosp-pablo-17|aosp-pablo/android_kernel_xiaomi_sm8450|17|aosp-pablo"
do
  IFS='|' read -r preset repo ref author <<<"${preset_repo}"
  out="$(
    cd "${tmp_dir}"
    rm -rf release
    mkdir -p release
    KERNEL_SOURCE="${preset}" SOURCE_REF='' PYTHON="${PYTHON}" bash scripts/resolve-kernel-source.sh >/dev/null
    cat release/kernel-source.env
  )"
  assert_contains "${out}" "SOURCE_REPO=${repo}"
  assert_contains "${out}" "SOURCE_REF=${ref}"
  assert_contains "${out}" "DEFCONFIG_MODE=gki_fragments"
  assert_contains "${out}" "BASE_DEFCONFIG=gki_defconfig"
  assert_contains "${out}" "vendor/marble_GKI.config"
  assert_contains "${out}" "KERNEL_SOURCE_AUTHOR=${author}"
  assert_contains "${out}" "ROM_FAMILY=los"
done

# synkaeon-6.6 resolves kernel_base=android15-6.6 and vendor/waipio_perf.config
out="$(
  cd "${tmp_dir}"
  rm -rf release
  mkdir -p release
  KERNEL_SOURCE=synkaeon-6.6 SOURCE_REF='' PYTHON="${PYTHON}" bash scripts/resolve-kernel-source.sh >/dev/null
  cat release/kernel-source.env
)"
assert_contains "${out}" "KERNEL_BASE=android15-6.6"
assert_contains "${out}" "vendor/waipio_perf.config"

# Optional source_ref override
out="$(
  cd "${tmp_dir}"
  rm -rf release
  mkdir -p release
  KERNEL_SOURCE=lineageos-23.2 SOURCE_REF=lineage-23.1 PYTHON="${PYTHON}" bash scripts/resolve-kernel-source.sh >/dev/null
  cat release/kernel-source.env
)"
assert_contains "${out}" "SOURCE_REF=lineage-23.1"

# Unknown preset must fail (run in tmp_dir so repo release/ is untouched)
if (
  cd "${tmp_dir}"
  rm -rf release
  mkdir -p release
  KERNEL_SOURCE=not-a-real-preset SOURCE_REF='' PYTHON="${PYTHON}" bash scripts/resolve-kernel-source.sh
) >/dev/null 2>&1; then
  echo "FAIL: unknown kernel_source should be rejected" >&2
  exit 1
fi

# Explicit PACKAGE_FAMILY must override stale release/kernel-source.env
pkg_tmp="${tmp_dir}/pkg-override"
mkdir -p "${pkg_tmp}/config" "${pkg_tmp}/scripts" "${pkg_tmp}/release"
cp "${repo_root}/config/marble.env" "${repo_root}/config/kernel-sources.json" "${repo_root}/config/managers.json" "${pkg_tmp}/config/"
cp "${repo_root}/scripts/marble.py" "${repo_root}/scripts/package-anykernel.sh" "${pkg_tmp}/scripts/"
cp -R "${repo_root}/scripts/marble_lib" "${pkg_tmp}/scripts/"
printf 'PACKAGE_FAMILY=LOS\nKERNEL_SOURCE=lineageos-23.2\nROM_FAMILY=los\n' > "${pkg_tmp}/release/kernel-source.env"
override_melt="$(
  cd "${pkg_tmp}"
  env PACKAGE_NAME_ONLY=true GITHUB_RUN_NUMBER=9 PACKAGE_FAMILY=MELT KERNEL_SOURCE=melt MANAGER=none ENABLE_SUSFS=false \
    bash scripts/package-anykernel.sh
)"
assert_contains "${override_melt}" "AK3_marble_MELT_melt_noroot_r9.zip"

printf 'PACKAGE_FAMILY=MELT\nKERNEL_SOURCE=melt\nROM_FAMILY=hyperos\n' > "${pkg_tmp}/release/kernel-source.env"
override_los="$(
  cd "${pkg_tmp}"
  env PACKAGE_NAME_ONLY=true GITHUB_RUN_NUMBER=9 PACKAGE_FAMILY=LOS KERNEL_SOURCE=lineageos-23.2 MANAGER=none ENABLE_SUSFS=false \
    bash scripts/package-anykernel.sh
)"
assert_contains "${override_los}" "AK3_marble_LOS_lineageos-23.2_noroot_r9.zip"

# Package naming uses author/ROM labels
assert_name() {
  local expected="$1"
  shift
  local actual
  actual="$(env PACKAGE_NAME_ONLY=true GITHUB_RUN_NUMBER=9 "$@" bash scripts/package-anykernel.sh)"
  if [[ "${actual}" != "${expected}" ]]; then
    echo "FAIL: expected ${expected}, got ${actual}" >&2
    exit 1
  fi
}

assert_name \
  'AK3_marble_LOS_lineageos-23.2_android12-5.10-269_ksunext-v3.2.0-code33203_susfs-v2.2.0_r9.zip' \
  KERNEL_SOURCE=lineageos-23.2 ROM_FAMILY=los KERNEL_VERSION=5.10.269 \
  MANAGER=kernelsu-next ENABLE_SUSFS=true \
  manager_build_version_name='v3.2.0' manager_build_version_code=33203 \
  susfs_reported_version=v2.2.0

assert_name \
  'AK3_marble_LOS_lineageos-24.0_android12-5.10-276_noroot_r9.zip' \
  KERNEL_SOURCE=lineageos-24.0 ROM_FAMILY=los KERNEL_VERSION=5.10.276 \
  MANAGER=none ENABLE_SUSFS=false

assert_name \
  'AK3_marble_LOS_evolution-x_android12-5.10-269_noroot_r9.zip' \
  KERNEL_SOURCE=evolution-x ROM_FAMILY=los KERNEL_VERSION=5.10.269 \
  MANAGER=none ENABLE_SUSFS=false

assert_name \
  'AK3_marble_LOS_synkaeon-6.6_android15-6.6-166_noroot_r9.zip' \
  KERNEL_SOURCE=synkaeon-6.6 ROM_FAMILY=los KERNEL_VERSION=6.6.166 \
  MANAGER=none ENABLE_SUSFS=false

assert_name \
  'AK3_marble_LOS_aosp-pablo-16_android12-5.10-260_bakasu-v1.0.0-code35354_r9.zip' \
  KERNEL_SOURCE=aosp-pablo-16 ROM_FAMILY=los KERNEL_VERSION=5.10.260 \
  MANAGER=bakasu ENABLE_SUSFS=false \
  manager_build_version_name=v1.0.0 manager_build_version_code=35354

assert_name \
  'AK3_marble_LOS_aosp-pablo-17_android12-5.10-269_noroot_r9.zip' \
  KERNEL_SOURCE=aosp-pablo-17 ROM_FAMILY=los KERNEL_VERSION=5.10.269 \
  MANAGER=none ENABLE_SUSFS=false

echo "Kernel source preset tests passed"
