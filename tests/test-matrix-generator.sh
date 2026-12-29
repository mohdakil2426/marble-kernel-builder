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

# Test BUILD_SOURCE_ALL (pa-gr-vauxite skipped for external manager due to in_tree_ksu guard)
all_matrix="$(
  BUILD_SOURCE_ALL=true \
  BUILD_KERNELSU_NEXT=true \
  ENABLE_SUSFS=true \
  GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh 2>/dev/null
)"
"${PYTHON}" - "${all_matrix}" <<'PY'
import json
import sys
data = json.loads(sys.argv[1])
sources = [item["kernel_source"] for item in data["include"]]
assert sources == ["melt", "lineageos-23.2", "lineageos-24.0", "evolution-x", "aosp-pablo-16", "aosp-pablo-17", "pa-gr-calcite"], sources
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
ksun_out="${TMPDIR:-/tmp}/matrix-gen-ksun-out.$$"
trap 'rm -f "${ksun_err}" "${ksun_out}"' EXIT
ksun_matrix="$(
  BUILD_SOURCE_MELT=true \
  BUILD_KERNELSU=true \
  ENABLE_SUSFS=true \
  GITHUB_OUTPUT="${ksun_out}" \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh 2>"${ksun_err}"
)"
grep -q '::warning::kernelsu does not support SUSFS in config/managers.json; building without SUSFS.' "${ksun_err}" || {
  echo "FAIL: KernelSU + SUSFS should emit ::warning:: on stderr" >&2
  cat "${ksun_err}" >&2
  exit 1
}
"${PYTHON}" - "${ksun_matrix}" "${ksun_out}" <<'PY'
import json
import sys
data = json.loads(sys.argv[1])
items = data["include"]
assert len(items) == 1
assert items[0]["manager"] == "kernelsu"
assert items[0]["enable_susfs"] == "false"
assert items[0]["label"] == "melt-kernelsu"
outputs = dict(line.rstrip("\n").split("=", 1) for line in open(sys.argv[2], encoding="utf-8") if "=" in line)
assert outputs["total_jobs"] == "1", outputs
assert outputs["has_susfs"] == "false", outputs
assert outputs["unique_managers"] == "kernelsu", outputs
PY

# Single source + only none
none_out="${TMPDIR:-/tmp}/matrix-gen-none-out.$$"
trap 'rm -f "${ksun_err}" "${ksun_out}" "${none_out}"' EXIT
none_matrix="$(
  BUILD_SOURCE_MELT=true \
  BUILD_NONE=true \
  ENABLE_SUSFS=false \
  GITHUB_OUTPUT="${none_out}" \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh
)"
"${PYTHON}" - "${none_matrix}" "${none_out}" <<'PY'
import json
import sys
items = json.loads(sys.argv[1])["include"]
assert len(items) == 1 and items[0]["manager"] == "none" and items[0]["cache_mode"] == "seed"
outputs = dict(line.rstrip("\n").split("=", 1) for line in open(sys.argv[2], encoding="utf-8") if "=" in line)
assert outputs["total_jobs"] == "1", outputs
assert outputs["has_fanout"] == "false", outputs
assert outputs["has_susfs"] == "false", outputs
assert outputs["unique_managers"] == "", outputs
PY

# Empty matrix after pa-gr-vauxite in_tree_ksu skip must fail cleanly
empty_err="${TMPDIR:-/tmp}/matrix-gen-empty-err.$$"
trap 'rm -f "${ksun_err}" "${ksun_out}" "${none_out}" "${empty_err}"' EXIT
if BUILD_SOURCE_PA_GR_BRANCH=vauxite \
  BUILD_KERNELSU_NEXT=true \
  ENABLE_SUSFS=false \
  GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh >/dev/null 2>"${empty_err}"; then
  echo "FAIL: pa-gr-vauxite with only external manager should fail when conflicts are disallowed" >&2
  exit 1
fi
grep -q 'No compatible (source, manager) pairs remain' "${empty_err}" || {
  echo "FAIL: expected clean empty-matrix error message" >&2
  cat "${empty_err}" >&2
  exit 1
}

# All 8 sources x all 5 managers with ENABLE_SUSFS=true -> 36 entries (pa-gr-vauxite keeps only none)
all_mgr_err="${TMPDIR:-/tmp}/matrix-gen-all-err.$$"
all_mgr_out="${TMPDIR:-/tmp}/matrix-gen-all-out.$$"
trap 'rm -f "${ksun_err}" "${ksun_out}" "${none_out}" "${empty_err}" "${all_mgr_err}" "${all_mgr_out}"' EXIT
all_mgr_matrix="$(
  BUILD_SOURCE_ALL=true \
  BUILD_NONE=true \
  BUILD_KERNELSU=true \
  BUILD_KERNELSU_NEXT=true \
  BUILD_SUKISU_NOVA=true \
  BUILD_BAKASU=true \
  ENABLE_SUSFS=true \
  GITHUB_OUTPUT="${all_mgr_out}" \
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
grep -q '::warning::.*pa-gr-vauxite' "${all_mgr_err}" || {
  echo "FAIL: all-managers should warn when skipping pa-gr-vauxite in_tree_ksu conflicts" >&2
  cat "${all_mgr_err}" >&2
  exit 1
}
"${PYTHON}" - "${all_mgr_matrix}" "${all_mgr_out}" <<'PY'
import json
import sys
data = json.loads(sys.argv[1])
items = data["include"]
assert len(items) == 36, f"expected 36 entries, got {len(items)}"
vauxite = [item for item in items if item["kernel_source"] == "pa-gr-vauxite"]
assert len(vauxite) == 1 and vauxite[0]["manager"] == "none", vauxite
for item in items:
    if item["manager"] in ("none", "kernelsu"):
        assert item["enable_susfs"] == "false", item
    else:
        assert item["enable_susfs"] == "true", item

outputs = {}
with open(sys.argv[2], encoding="utf-8") as fh:
    for line in fh:
        line = line.rstrip("\n")
        if "=" in line:
            k, v = line.split("=", 1)
            outputs[k] = v

required_keys = [
    "matrix", "seed_matrix", "fanout_matrix", "has_fanout",
    "seed_melt_matrix", "has_seed_melt", "fanout_melt_matrix", "has_fanout_melt",
    "seed_los_matrix", "has_seed_los", "fanout_los_matrix", "has_fanout_los",
    "has_susfs", "unique_managers", "total_jobs",
]
for key in required_keys:
    assert key in outputs, f"missing GITHUB_OUTPUT key: {key}"

assert outputs["total_jobs"] == "36", outputs["total_jobs"]
assert outputs["has_fanout"] == "true"
assert outputs["has_seed_melt"] == "true"
assert outputs["has_fanout_melt"] == "true"
assert outputs["has_seed_los"] == "true"
assert outputs["has_fanout_los"] == "true"
assert outputs["has_susfs"] == "true"
assert len(json.loads(outputs["seed_matrix"])["include"]) == 8
assert len(json.loads(outputs["fanout_matrix"])["include"]) == 28
assert len(json.loads(outputs["seed_melt_matrix"])["include"]) == 1
assert len(json.loads(outputs["fanout_melt_matrix"])["include"]) == 4
assert len(json.loads(outputs["seed_los_matrix"])["include"]) == 7
assert len(json.loads(outputs["fanout_los_matrix"])["include"]) == 24
assert outputs["unique_managers"] == "bakasu,kernelsu,kernelsu-next,sukisu-nova", outputs["unique_managers"]
PY

# Override ALLOW_IN_TREE_KSU_CONFLICTS=true yields all 40 entries
override_matrix="$(
  BUILD_SOURCE_ALL=true \
  BUILD_NONE=true \
  BUILD_KERNELSU=true \
  BUILD_KERNELSU_NEXT=true \
  BUILD_SUKISU_NOVA=true \
  BUILD_BAKASU=true \
  ENABLE_SUSFS=true \
  ALLOW_IN_TREE_KSU_CONFLICTS=true \
  GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh 2>/dev/null
)"
"${PYTHON}" - "${override_matrix}" <<'PY'
import json
import sys
items = json.loads(sys.argv[1])["include"]
assert len(items) == 40, f"expected 40 entries with override, got {len(items)}"
vauxite = [item for item in items if item["kernel_source"] == "pa-gr-vauxite"]
assert len(vauxite) == 5, vauxite
PY

echo "Matrix generator tests passed"
