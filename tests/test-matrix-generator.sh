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

# Test BUILD_SOURCE_ALL (all 7 active presets; synkaeon-6.6 skips external managers due to in_tree_ksu)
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
assert sources == ["melt", "lineageos-23.2", "lineageos-24.0", "evolution-x", "aosp-pablo-16", "aosp-pablo-17"], sources
PY

# Test synkaeon-6.6 version selector (latest / 6.6.164 / 6.6.144 / all) with none
for synk_spec in \
  "latest|synkaeon-6.6-none|" \
  "6.6.164|synkaeon-6.6.164-none|230ce68d6266d95254edbb172a9d2dc5a7e9f964" \
  "6.6.144|synkaeon-6.6.144-none|c0f2be6804da8b26aa4fbabc32f6c4d5c06545c9"
do
  IFS='|' read -r synk_ver exp_label exp_ref <<<"${synk_spec}"
  synk_matrix="$(
    BUILD_SOURCE_SYNKAEON_6_6="${synk_ver}" \
    BUILD_NONE=true \
    GITHUB_OUTPUT=/dev/null \
    PYTHON="${PYTHON}" \
    bash scripts/generate-build-matrix.sh
  )"
  "${PYTHON}" - "${synk_matrix}" "${exp_label}" "${exp_ref}" <<'PY'
import json
import sys
items = json.loads(sys.argv[1])["include"]
exp_label, exp_ref = sys.argv[2], sys.argv[3]
assert len(items) == 1, items
item = items[0]
assert item["kernel_source"] == "synkaeon-6.6", item
assert item["manager"] == "none", item
assert item["label"] == exp_label, (item, exp_label)
assert item["source_ref"] == exp_ref, (item, exp_ref)
PY
done

synk_all_matrix="$(
  BUILD_SOURCE_SYNKAEON_6_6=all \
  BUILD_NONE=true \
  GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh
)"
"${PYTHON}" - "${synk_all_matrix}" <<'PY'
import json
import sys
items = json.loads(sys.argv[1])["include"]
assert [it["label"] for it in items] == [
    "synkaeon-6.6-none",
    "synkaeon-6.6.164-none",
    "synkaeon-6.6.144-none",
], items
assert [it["source_ref"] for it in items] == [
    "",
    "230ce68d6266d95254edbb172a9d2dc5a7e9f964",
    "c0f2be6804da8b26aa4fbabc32f6c4d5c06545c9",
], items
PY

# Test synkaeon-6.6 rejects pinned version combined with SOURCE_REF override
synk_err="${TMPDIR:-/tmp}/matrix-gen-synk-err.$$"
trap 'rm -f "${synk_err}"' EXIT
if BUILD_SOURCE_SYNKAEON_6_6=6.6.144 SOURCE_REF=cnb-6.6 BUILD_NONE=true GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh >/dev/null 2>"${synk_err}"; then
  echo "FAIL: pinned synkaeon version should reject non-empty SOURCE_REF" >&2
  exit 1
fi
grep -q 'Cannot combine pinned BUILD_SOURCE_SYNKAEON_6_6' "${synk_err}" || {
  echo "FAIL: expected SOURCE_REF conflict message for synkaeon-6.6" >&2
  cat "${synk_err}" >&2
  exit 1
}

# Test synkaeon-6.6 with external manager (no override) -> empty-matrix failure
if BUILD_SOURCE_SYNKAEON_6_6=latest BUILD_KERNELSU_NEXT=true GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh >/dev/null 2>"${synk_err}"; then
  echo "FAIL: synkaeon-6.6 with external manager should fail when conflicts are disallowed" >&2
  exit 1
fi
grep -q 'No compatible (source, manager) pairs remain' "${synk_err}" || {
  echo "FAIL: expected clean empty-matrix error message for synkaeon-6.6" >&2
  cat "${synk_err}" >&2
  exit 1
}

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

# Removed BUILD_SOURCE_PA_GR_BRANCH env must fail cleanly as no source selected
pa_gr_err="${TMPDIR:-/tmp}/matrix-gen-pagr-err.$$"
trap 'rm -f "${pa_gr_err}"' EXIT
if BUILD_SOURCE_PA_GR_BRANCH=calcite BUILD_NONE=true GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh >/dev/null 2>"${pa_gr_err}"; then
  echo "FAIL: removed BUILD_SOURCE_PA_GR_BRANCH should not select a source" >&2
  exit 1
fi
grep -q 'No kernel sources selected' "${pa_gr_err}" || {
  echo "FAIL: removed BUILD_SOURCE_PA_GR_BRANCH should fail with 'No kernel sources selected'" >&2
  cat "${pa_gr_err}" >&2
  exit 1
}

# The old KERNEL_SOURCE shortcut env must no longer select sources
if KERNEL_SOURCE=lineageos-23.2 BUILD_NONE=true GITHUB_OUTPUT=/dev/null \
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

# Generic in_tree_ksu guard tested against a temporary synthetic kernel-sources.json fixture
ksu_tmp="$(mktemp -d)"
empty_err="${ksu_tmp}/empty.err"
ksu_all_err="${ksu_tmp}/all.err"
trap 'rm -f "${pa_gr_err}" "${ksun_err}" "${ksun_out}" "${none_out}"; rm -rf "${ksu_tmp}"' EXIT
mkdir -p "${ksu_tmp}/config" "${ksu_tmp}/scripts"
cp "${repo_root}/config/managers.json" "${ksu_tmp}/config/"
cp "${repo_root}/scripts/marble.py" "${ksu_tmp}/scripts/"
cp -R "${repo_root}/scripts/marble_lib" "${ksu_tmp}/scripts/"
cp "${repo_root}/scripts/generate-build-matrix.sh" "${ksu_tmp}/scripts/"
"${PYTHON}" - "${repo_root}/config/kernel-sources.json" "${ksu_tmp}/config/kernel-sources.json" <<'PY'
import json
import sys
from pathlib import Path

data = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
data["melt"]["in_tree_ksu"] = True
Path(sys.argv[2]).write_text(json.dumps(data, indent=2), encoding="utf-8")
PY

# Empty matrix after synthetic in_tree_ksu skip must fail cleanly
if (
  cd "${ksu_tmp}"
  BUILD_SOURCE_MELT=true \
  BUILD_KERNELSU_NEXT=true \
  ENABLE_SUSFS=false \
  GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh
) >/dev/null 2>"${empty_err}"; then
  echo "FAIL: in_tree_ksu source with only external manager should fail when conflicts are disallowed" >&2
  exit 1
fi
grep -q 'No compatible (source, manager) pairs remain' "${empty_err}" || {
  echo "FAIL: expected clean empty-matrix error message" >&2
  cat "${empty_err}" >&2
  exit 1
}

# Synthetic in_tree_ksu source skips external managers in all-sources matrix (32 entries: melt + synkaeon-6.6 = none only; 42 with override)
ksu_all_matrix="$(
  cd "${ksu_tmp}"
  BUILD_SOURCE_ALL=true \
  BUILD_NONE=true \
  BUILD_KERNELSU=true \
  BUILD_KERNELSU_NEXT=true \
  BUILD_SUKISU_NOVA=true \
  BUILD_BAKASU=true \
  BUILD_FINASU=true \
  ENABLE_SUSFS=true \
  GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh 2>"${ksu_all_err}"
)"
grep -q '::warning::.*melt includes in-tree KernelSU' "${ksu_all_err}" || {
  echo "FAIL: synthetic in_tree_ksu matrix should warn when skipping melt external managers" >&2
  cat "${ksu_all_err}" >&2
  exit 1
}
grep -q '::warning::.*synkaeon-6.6 includes in-tree KernelSU' "${ksu_all_err}" || {
  echo "FAIL: all-sources matrix should warn when skipping synkaeon-6.6 external managers" >&2
  cat "${ksu_all_err}" >&2
  exit 1
}
"${PYTHON}" - "${ksu_all_matrix}" <<'PY'
import json
import sys
items = json.loads(sys.argv[1])["include"]
assert len(items) == 32, f"expected 32 entries with synthetic in_tree_ksu on melt + synkaeon-6.6, got {len(items)}"
melt_items = [item for item in items if item["kernel_source"] == "melt"]
assert len(melt_items) == 1 and melt_items[0]["manager"] == "none", melt_items
synk_items = [item for item in items if item["kernel_source"] == "synkaeon-6.6"]
assert len(synk_items) == 1 and synk_items[0]["manager"] == "none", synk_items
PY

ksu_override_matrix="$(
  cd "${ksu_tmp}"
  BUILD_SOURCE_ALL=true \
  BUILD_NONE=true \
  BUILD_KERNELSU=true \
  BUILD_KERNELSU_NEXT=true \
  BUILD_SUKISU_NOVA=true \
  BUILD_BAKASU=true \
  BUILD_FINASU=true \
  ENABLE_SUSFS=true \
  ALLOW_IN_TREE_KSU_CONFLICTS=true \
  GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh 2>/dev/null
)"
"${PYTHON}" - "${ksu_override_matrix}" <<'PY'
import json
import sys
items = json.loads(sys.argv[1])["include"]
assert len(items) == 42, f"expected 42 entries with ALLOW_IN_TREE_KSU_CONFLICTS=true, got {len(items)}"
melt_items = [item for item in items if item["kernel_source"] == "melt"]
assert len(melt_items) == 6, melt_items
synk_items = [item for item in items if item["kernel_source"] == "synkaeon-6.6"]
assert len(synk_items) == 6, synk_items
PY

# All 7 active sources x all 6 managers with ENABLE_SUSFS=true -> 37 entries (synkaeon-6.6 skips external managers)
all_mgr_err="${ksu_tmp}/all-mgr.err"
all_mgr_out="${ksu_tmp}/all-mgr.out"
all_mgr_matrix="$(
  BUILD_SOURCE_ALL=true \
  BUILD_NONE=true \
  BUILD_KERNELSU=true \
  BUILD_KERNELSU_NEXT=true \
  BUILD_SUKISU_NOVA=true \
  BUILD_BAKASU=true \
  BUILD_FINASU=true \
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
grep -q '::warning::.*synkaeon-6.6 includes in-tree KernelSU' "${all_mgr_err}" || {
  echo "FAIL: all-sources + all-managers should warn when skipping synkaeon-6.6 external managers" >&2
  cat "${all_mgr_err}" >&2
  exit 1
}
"${PYTHON}" - "${all_mgr_matrix}" "${all_mgr_out}" <<'PY'
import json
import sys
data = json.loads(sys.argv[1])
items = data["include"]
assert len(items) == 37, f"expected 37 entries, got {len(items)}"
synk_items = [item for item in items if item["kernel_source"] == "synkaeon-6.6"]
assert len(synk_items) == 1 and synk_items[0]["manager"] == "none", synk_items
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

assert outputs["total_jobs"] == "37", outputs["total_jobs"]
assert outputs["has_fanout"] == "true"
assert outputs["has_seed_melt"] == "true"
assert outputs["has_fanout_melt"] == "true"
assert outputs["has_seed_los"] == "true"
assert outputs["has_fanout_los"] == "true"
assert outputs["has_susfs"] == "true"
assert len(json.loads(outputs["seed_matrix"])["include"]) == 7
assert len(json.loads(outputs["fanout_matrix"])["include"]) == 30
assert len(json.loads(outputs["seed_melt_matrix"])["include"]) == 1
assert len(json.loads(outputs["fanout_melt_matrix"])["include"]) == 5
assert len(json.loads(outputs["seed_los_matrix"])["include"]) == 6
assert len(json.loads(outputs["fanout_los_matrix"])["include"]) == 25
assert outputs["unique_managers"] == "bakasu,finasu,kernelsu,kernelsu-next,sukisu-nova", outputs["unique_managers"]
PY

# All 7 active sources x all 6 managers with ALLOW_IN_TREE_KSU_CONFLICTS=true -> 42 entries
all_override_matrix="$(
  BUILD_SOURCE_ALL=true \
  BUILD_NONE=true \
  BUILD_KERNELSU=true \
  BUILD_KERNELSU_NEXT=true \
  BUILD_SUKISU_NOVA=true \
  BUILD_BAKASU=true \
  BUILD_FINASU=true \
  ENABLE_SUSFS=true \
  ALLOW_IN_TREE_KSU_CONFLICTS=true \
  GITHUB_OUTPUT=/dev/null \
  PYTHON="${PYTHON}" \
  bash scripts/generate-build-matrix.sh 2>/dev/null
)"
"${PYTHON}" - "${all_override_matrix}" <<'PY'
import json
import sys
items = json.loads(sys.argv[1])["include"]
assert len(items) == 42, f"expected 42 entries with ALLOW_IN_TREE_KSU_CONFLICTS=true, got {len(items)}"
PY

rm -f "${pa_gr_err}" "${ksun_err}" "${ksun_out}" "${none_out}" "${synk_err}"
rm -rf "${ksu_tmp}"

echo "Matrix generator tests passed"
