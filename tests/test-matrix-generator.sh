#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

PYTHON="${PYTHON:-python3}"

matrix="$(
  BUILD_SOURCE_MELT=true \
  BUILD_SOURCE_LINEAGEOS_BRANCH=lineage-23.2 \
  BUILD_KERNELSU_NEXT=true \
  BUILD_SUKISU_ULTRA=true \
  BUILD_RESUKISU=true \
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
    "kernelsu-next", "sukisu-ultra", "resukisu",
    "kernelsu-next", "sukisu-ultra", "resukisu",
]
assert all(item["enable_susfs"] == "true" for item in items)
assert [item["label"] for item in items] == [
    "melt-kernelsu-next-susfs", "melt-sukisu-ultra-susfs", "melt-resukisu-susfs",
    "lineageos-23.2-kernelsu-next-susfs", "lineageos-23.2-sukisu-ultra-susfs", "lineageos-23.2-resukisu-susfs",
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

if BUILD_SOURCE_MELT=true BUILD_KERNELSU=true ENABLE_SUSFS=true GITHUB_OUTPUT=/dev/null \
  bash scripts/generate-build-matrix.sh >/dev/null 2>&1; then
  echo "FAIL: KernelSU + SUSFS matrix generation should be rejected" >&2
  exit 1
fi

echo "Matrix generator tests passed"
