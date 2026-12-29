#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

PYTHON="${PYTHON:-python3}"

matrix="$(
  BUILD_SOURCE_MELT=true \
  BUILD_SOURCE_LINEAGEOS_BRANCH=lineage-23.2 \
  BUILD_KERNELSU_NEXT=true \
  BUILD_SUKISU_NOVA=true \
  BUILD_BAKASU=true \
  ENABLE_SUSFS=true \
  GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh
)"

"${PYTHON}" - "${matrix}" <<'PY'
import json
import sys

data = json.loads(sys.argv[1])
items = data["include"]
assert len(items) == 6
assert [item["kernel_source"] for item in items] == [
    "melt", "melt", "melt",
    "lineageos-23.2", "lineageos-23.2", "lineageos-23.2",
]
assert [item["manager"] for item in items] == [
    "kernelsu-next", "sukisu-nova", "bakasu",
    "kernelsu-next", "sukisu-nova", "bakasu",
]
assert all(item["enable_susfs"] == "true" for item in items)
assert [item["label"] for item in items] == [
    "melt-kernelsu-next-susfs", "melt-sukisu-nova-susfs", "melt-bakasu-susfs",
    "lineageos-23.2-kernelsu-next-susfs", "lineageos-23.2-sukisu-nova-susfs", "lineageos-23.2-bakasu-susfs",
]
PY

# Test BUILD_SOURCE_ALL
all_matrix="$(
  BUILD_SOURCE_ALL=true \
  BUILD_KERNELSU_NEXT=true \
  ENABLE_SUSFS=true \
  GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh
)"
"${PYTHON}" - "${all_matrix}" <<'PY'
import json
import sys
data = json.loads(sys.argv[1])
sources = [item["kernel_source"] for item in data["include"]]
assert sources == ["melt", "lineageos-23.2", "lineageos-24.0", "evolution-x", "aosp-pablo-16", "aosp-pablo-17", "pa-gr-calcite", "pa-gr-vauxite"]
PY

# Test lineageos branch selector (lineage-23.2 / lineage-24.0 / both)
for branch_spec in \
  "lineage-23.2|lineageos-23.2" \
  "lineage-24.0|lineageos-24.0" \
  "both|lineageos-23.2 lineageos-24.0"
do
  IFS='|' read -r branch expected_sources <<<"${branch_spec}"
  branch_matrix="$(
    BUILD_SOURCE_LINEAGEOS_BRANCH="${branch}" \
    BUILD_NONE=true \
    GITHUB_OUTPUT=/dev/null \
    PYTHON="${PYTHON}" \
    bash scripts/generate-build-matrix.sh
  )"
  "${PYTHON}" - "${branch_matrix}" "${expected_sources}" <<'PY'
import json
import sys
data = json.loads(sys.argv[1])
expected = sys.argv[2].split()
assert [item["kernel_source"] for item in data["include"]] == expected
assert all(item["manager"] == "none" for item in data["include"])
PY
done

# Invalid lineageos branch must fail
if BUILD_SOURCE_LINEAGEOS_BRANCH=broken BUILD_NONE=true GITHUB_OUTPUT=/dev/null \
  bash scripts/generate-build-matrix.sh >/dev/null 2>&1; then
  echo "FAIL: invalid lineageos branch should be rejected" >&2
  exit 1
fi

# Test aosp-pablo branch selector (16 / 17 / both)
for branch_spec in \
  "16|aosp-pablo-16" \
  "17|aosp-pablo-17" \
  "both|aosp-pablo-16 aosp-pablo-17"
do
  IFS='|' read -r branch expected_sources <<<"${branch_spec}"
  branch_matrix="$(
    BUILD_SOURCE_AOSP_PABLO_BRANCH="${branch}" \
    BUILD_NONE=true \
    GITHUB_OUTPUT=/dev/null \
    PYTHON="${PYTHON}" \
    bash scripts/generate-build-matrix.sh
  )"
  "${PYTHON}" - "${branch_matrix}" "${expected_sources}" <<'PY'
import json
import sys
data = json.loads(sys.argv[1])
expected = sys.argv[2].split()
assert [item["kernel_source"] for item in data["include"]] == expected
assert all(item["manager"] == "none" for item in data["include"])
PY
done

# Invalid aosp-pablo branch must fail
if BUILD_SOURCE_AOSP_PABLO_BRANCH=broken BUILD_NONE=true GITHUB_OUTPUT=/dev/null \
  bash scripts/generate-build-matrix.sh >/dev/null 2>&1; then
  echo "FAIL: invalid aosp-pablo branch should be rejected" >&2
  exit 1
fi

# Test pa-gr branch selector (calcite / vauxite / both)
for branch_spec in \
  "calcite|pa-gr-calcite" \
  "vauxite|pa-gr-vauxite" \
  "both|pa-gr-calcite pa-gr-vauxite"
do
  IFS='|' read -r branch expected_sources <<<"${branch_spec}"
  branch_matrix="$(
    BUILD_SOURCE_PA_GR_BRANCH="${branch}" \
    BUILD_NONE=true \
    GITHUB_OUTPUT=/dev/null \
    PYTHON="${PYTHON}" \
    bash scripts/generate-build-matrix.sh
  )"
  "${PYTHON}" - "${branch_matrix}" "${expected_sources}" <<'PY'
import json
import sys
data = json.loads(sys.argv[1])
expected = sys.argv[2].split()
assert [item["kernel_source"] for item in data["include"]] == expected
assert all(item["manager"] == "none" for item in data["include"])
PY
done

# Invalid pa-gr branch must fail
if BUILD_SOURCE_PA_GR_BRANCH=broken BUILD_NONE=true GITHUB_OUTPUT=/dev/null \
  bash scripts/generate-build-matrix.sh >/dev/null 2>&1; then
  echo "FAIL: invalid pa-gr branch should be rejected" >&2
  exit 1
fi

# The old KERNEL_SOURCE shortcut env must no longer select sources
if KERNEL_SOURCE=pa-gr-calcite BUILD_NONE=true GITHUB_OUTPUT=/dev/null \
  bash scripts/generate-build-matrix.sh >/dev/null 2>&1; then
  echo "FAIL: removed KERNEL_SOURCE shortcut should not select a source" >&2
  exit 1
fi

ksun_err="${TMPDIR:-/tmp}/matrix-gen-ksun-err.$$"
trap 'rm -f "${ksun_err}"' EXIT
ksun_matrix="$(
  BUILD_SOURCE_MELT=true \
  BUILD_KERNELSU=true \
  ENABLE_SUSFS=true \
  GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh 2>"${ksun_err}"
)"
grep -q '::warning::kernelsu does not support SUSFS in config/managers.json; building without SUSFS.' "${ksun_err}" || {
  echo "FAIL: KernelSU + SUSFS should emit ::warning:: on stderr" >&2
  cat "${ksun_err}" >&2
  exit 1
}
"${PYTHON}" - "${ksun_matrix}" <<'PY'
import json
import sys
data = json.loads(sys.argv[1])
items = data["include"]
assert len(items) == 1
assert items[0]["manager"] == "kernelsu"
assert items[0]["enable_susfs"] == "false"
assert items[0]["label"] == "melt-kernelsu"
PY

# All 8 sources x all 5 managers with ENABLE_SUSFS=true -> 40 entries
all_mgr_err="${TMPDIR:-/tmp}/matrix-gen-all-err.$$"
trap 'rm -f "${ksun_err}" "${all_mgr_err}"' EXIT
all_mgr_matrix="$(
  BUILD_SOURCE_ALL=true \
  BUILD_NONE=true \
  BUILD_KERNELSU=true \
  BUILD_KERNELSU_NEXT=true \
  BUILD_SUKISU_NOVA=true \
  BUILD_BAKASU=true \
  ENABLE_SUSFS=true \
  GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh 2>"${all_mgr_err}"
)"
grep -q '::warning::none does not support SUSFS in config/managers.json; building without SUSFS.' "${all_mgr_err}" || {
  echo "FAIL: all-managers + SUSFS should warn for none" >&2
  exit 1
}
grep -q '::warning::kernelsu does not support SUSFS in config/managers.json; building without SUSFS.' "${all_mgr_err}" || {
  echo "FAIL: all-managers + SUSFS should warn for kernelsu" >&2
  exit 1
}
"${PYTHON}" - "${all_mgr_matrix}" <<'PY'
import json
import sys
data = json.loads(sys.argv[1])
items = data["include"]
assert len(items) == 40, f"expected 40 entries, got {len(items)}"
for item in items:
    if item["manager"] in ("none", "kernelsu"):
        assert item["enable_susfs"] == "false", item
    else:
        assert item["enable_susfs"] == "true", item
PY

echo "Matrix generator tests passed"
