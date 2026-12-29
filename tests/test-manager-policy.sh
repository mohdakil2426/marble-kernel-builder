#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

expect_validation_failure() {
  local manager="$1"
  local enable_susfs="$2"

  if SOURCE_REPO=owner/repo \
     SOURCE_REF=main \
     MANAGER="${manager}" \
     ENABLE_SUSFS="${enable_susfs}" \
     bash scripts/validate-inputs.sh >/dev/null 2>&1; then
    fail "validation accepted manager=${manager} enable_susfs=${enable_susfs}"
  fi
}

expect_validation_success() {
  local manager="$1"
  local enable_susfs="$2"

  SOURCE_REPO=owner/repo \
  SOURCE_REF=main \
  MANAGER="${manager}" \
  ENABLE_SUSFS="${enable_susfs}" \
  bash scripts/validate-inputs.sh >/dev/null
}

if grep -q 'kernelsu-next-susfs\|"custom"' config/managers.json; then
  fail "legacy fork/custom manager choices remain selectable"
fi

if grep -q 'custom_manager_' .github/workflows/build-matrix.yml; then
  fail "custom manager workflow inputs remain selectable"
fi
PYTHON="${PYTHON:-python3}"
"${PYTHON}" - <<'PY'
import json

with open("config/managers.json", encoding="utf-8") as handle:
    managers = json.load(handle)

expected = {
    "none": "",
    "kernelsu": "tiann/KernelSU",
    "kernelsu-next": "KernelSU-Next/KernelSU-Next",
    "sukisu-nova": "SukiSU-Nova/SukiSU-Nova",
    "bakasu": "Baka-SU/BakaSU",
    "finasu": "LyraVoid/FinaSU",
}
actual = {name: entry["repo"] for name, entry in managers.items()}
if actual != expected:
    raise SystemExit(f"FAIL: manager allowlist mismatch: {actual!r}")

for name, entry in managers.items():
    if entry["repo"] == "pershoot/KernelSU-Next":
        raise SystemExit(f"FAIL: forked manager source is selectable as {name}")
PY

expect_validation_failure kernelsu-next-susfs true
expect_validation_failure custom false
expect_validation_failure sukisu-ultra true
expect_validation_failure resukisu true
expect_validation_failure kernelsu true
expect_validation_success none false
expect_validation_success kernelsu false
expect_validation_success kernelsu-next true
SOURCE_REPO=owner/repo \
SOURCE_REF=main \
MANAGER=kernelsu-next \
MANAGER_REF=dev-susfs \
ENABLE_SUSFS=true \
bash scripts/validate-inputs.sh >/dev/null
if SOURCE_REPO=owner/repo SOURCE_REF=main MANAGER=kernelsu-next MANAGER_REF=dev ENABLE_SUSFS=true \
   bash scripts/validate-inputs.sh >/dev/null 2>&1; then
  fail "validation accepted official KernelSU-Next dev with SUSFS"
fi
expect_validation_success sukisu-nova true
expect_validation_success bakasu true
expect_validation_success finasu true

for susfs_mgr in kernelsu-next sukisu-nova bakasu finasu; do
  SOURCE_REPO=owner/repo \
  SOURCE_REF=main \
  MANAGER="${susfs_mgr}" \
  ENABLE_SUSFS=true \
  SUSFS_VERSION=v2.4.0 \
  bash scripts/validate-inputs.sh >/dev/null

  v220_out="$(
    SOURCE_REPO=owner/repo \
    SOURCE_REF=main \
    MANAGER="${susfs_mgr}" \
    ENABLE_SUSFS=true \
    SUSFS_VERSION=v2.2.0 \
    bash scripts/validate-inputs.sh 2>&1
  )"
  if ! grep -q '::warning::' <<<"${v220_out}"; then
    fail "validation for ${susfs_mgr} with SUSFS_VERSION=v2.2.0 should emit ::warning::"
  fi
done

if SOURCE_REPO=owner/repo SOURCE_REF=main MANAGER=kernelsu-next ENABLE_SUSFS=true \
   MANAGER_REF=dev-susfs \
   SUSFS_KERNEL_BRANCH=gki-android14-6.1 bash scripts/validate-inputs.sh >/dev/null 2>&1; then
  fail "validation accepted a non-Marble SUSFS patch family"
fi

if ! KERNEL_SOURCE=synkaeon-6.6 SOURCE_REPO=Synkaeon-Devices/kernel_xiaomi_sm8450 SOURCE_REF=cnb-6.6 \
     MANAGER=kernelsu-next MANAGER_REF=dev-susfs ENABLE_SUSFS=true \
     SUSFS_VERSION=v2.4.0 SUSFS_KERNEL_BRANCH=gki-android15-6.6 \
     ALLOW_IN_TREE_KSU_CONFLICTS=true bash scripts/validate-inputs.sh >/dev/null 2>&1; then
  fail "validation rejected synkaeon-6.6 with gki-android15-6.6 SUSFS"
fi

if KERNEL_SOURCE=synkaeon-6.6 SOURCE_REPO=Synkaeon-Devices/kernel_xiaomi_sm8450 SOURCE_REF=cnb-6.6 \
   MANAGER=kernelsu-next MANAGER_REF=dev-susfs ENABLE_SUSFS=true \
   SUSFS_VERSION=v2.4.0 SUSFS_KERNEL_BRANCH=gki-android12-5.10 \
   ALLOW_IN_TREE_KSU_CONFLICTS=true bash scripts/validate-inputs.sh >/dev/null 2>&1; then
  fail "validation accepted mismatched gki-android12-5.10 SUSFS branch on synkaeon-6.6"
fi
"${PYTHON}" - <<'PY'
import json

with open("config/managers.json", encoding="utf-8") as handle:
    managers = json.load(handle)

ksun = managers["kernelsu-next"]
if ksun.get("susfs_repo") != "pershoot/KernelSU-Next":
    raise SystemExit("FAIL: KernelSU-Next SUSFS repo must be pershoot/KernelSU-Next")
if ksun.get("susfs_ref") != "dev-susfs":
    raise SystemExit("FAIL: KernelSU-Next SUSFS ref must be dev-susfs")
PY

if ! grep -q 'manager-setup.sh "${manager_commit}"' scripts/patch-manager.sh; then
  fail "manager setup is not pinned to the resolved official commit"
fi

if ! grep -q 'rev-parse HEAD' scripts/patch-manager.sh; then
  fail "patch-manager.sh does not verify cloned manager HEAD against resolved commit"
fi

if ! grep -Eq 'SukiSU-Nova/SukiSU-Nova.*manager_ref.*main' scripts/patch-manager.sh; then
  fail "patch-manager.sh missing direct GitHub clone path for SukiSU-Nova/SukiSU-Nova main"
fi

if ! grep -Fq 'ALLOW_IN_TREE_KSU_CONFLICTS' scripts/patch-manager.sh; then
  fail "patch-manager.sh missing ALLOW_IN_TREE_KSU_CONFLICTS guard for in-tree drivers/kernelsu"
fi

if ! grep -Fq 'mv "${driver_dir}/kernelsu" "${driver_dir}/kernelsu.intree"' scripts/patch-manager.sh; then
  fail "patch-manager.sh does not move real in-tree drivers/kernelsu aside to kernelsu.intree"
fi

if ! grep -Fq '[[ ! -L "${driver_dir}/kernelsu" || ! -e "${driver_dir}/kernelsu/Kconfig" ]]' scripts/patch-manager.sh; then
  fail "patch-manager.sh does not assert a valid symlink at drivers/kernelsu after setup"
fi

echo "Manager source policy tests passed"
