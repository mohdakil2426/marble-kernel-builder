#!/usr/bin/env bash
# Policy + dry structure tests for source-local patches (no full kernel tree required).
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

PYTHON="${PYTHON:-python3}"
"${PYTHON}" - <<'PY'
import json
from pathlib import Path

presets = json.loads(Path("config/kernel-sources.json").read_text(encoding="utf-8"))
assert presets["pa-gr-calcite"]["default_ref"] == "calcite"
assert presets["pa-gr-vauxite"]["default_ref"] == "vauxite"
for name in ("pa-gr-calcite", "pa-gr-vauxite"):
    sp = presets[name].get("source_patches") or {}
    assert sp.get("enabled") is True, f"{name} source_patches must be enabled"
    assert sp.get("dir") == "patches/kernel-sources/pa-gr/shared"
    refs = sp.get("match_refs") or []
    assert "calcite" in refs and "vauxite" in refs

# Only the pa-gr presets should have source_patches for now
for name, preset in presets.items():
    if name in ("pa-gr-calcite", "pa-gr-vauxite"):
        continue
    assert not preset.get("source_patches"), f"{name} must not declare source_patches yet"

series = Path("patches/kernel-sources/pa-gr/shared/series").read_text(encoding="utf-8")
assert "0001-kvm-arm64-init-clidr-for-clang22.patch" in series
patch = Path("patches/kernel-sources/pa-gr/shared/0001-kvm-arm64-init-clidr-for-clang22.patch")
assert patch.is_file()
text = patch.read_text(encoding="utf-8")
assert "struct sys_reg_desc clidr = {0}" in text
assert "pa-gr" in text or "Clang 22" in text
print("source patch assets ok")
PY

# Noop path for melt (no patches)
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT
mkdir -p "${tmp}/kernel-source"
out="$(
  KERNEL_SOURCE=melt SOURCE_REF=melt-rebase KERNEL_DIR="${tmp}/kernel-source" \
    bash scripts/apply-kernel-source-patches.sh
)"
echo "${out}" | grep -qi 'noop\|No source-local' || {
  echo "FAIL: melt should skip source patches" >&2
  echo "${out}" >&2
  exit 1
}

# Ref mismatch skips for both pa-gr presets
for preset in pa-gr-calcite pa-gr-vauxite; do
  out="$(
    KERNEL_SOURCE="${preset}" SOURCE_REF=other-branch KERNEL_DIR="${tmp}/kernel-source" \
      bash scripts/apply-kernel-source-patches.sh
  )"
  echo "${out}" | grep -qi 'Skipping\|ref' || {
    echo "FAIL: ${preset} non-matching ref should skip" >&2
    echo "${out}" >&2
    exit 1
  }
done

# Apply on a mini tree for each preset + matching ref
for pair in "pa-gr-calcite|calcite" "pa-gr-vauxite|vauxite"; do
  IFS='|' read -r preset ref <<<"${pair}"
  tree="${tmp}/ks-${preset}"
  mkdir -p "${tree}/arch/arm64/kvm"
  cat >"${tree}/arch/arm64/kvm/sys_regs.c" <<'C'
void kvm_sys_reg_table_init(void)
{
	unsigned int i;
	struct sys_reg_desc clidr;

	/* Make sure tables are unique and in order. */
	BUG_ON(check_sysreg_table(sys_reg_descs, ARRAY_SIZE(sys_reg_descs), false));
}
C

  KERNEL_SOURCE="${preset}" SOURCE_REF="${ref}" KERNEL_DIR="${tree}" \
    bash scripts/apply-kernel-source-patches.sh >/dev/null

  grep -q 'struct sys_reg_desc clidr = {0};' "${tree}/arch/arm64/kvm/sys_regs.c" || {
    echo "FAIL: patch did not initialize clidr for ${preset}@${ref}" >&2
    cat "${tree}/arch/arm64/kvm/sys_regs.c" >&2
    exit 1
  }
done

# Reject path: tree without matching hunk
mkdir -p "${tmp}/ks2/arch/arm64/kvm"
echo '/* empty */' >"${tmp}/ks2/arch/arm64/kvm/sys_regs.c"
if KERNEL_SOURCE=pa-gr-calcite SOURCE_REF=calcite KERNEL_DIR="${tmp}/ks2" \
  bash scripts/apply-kernel-source-patches.sh >/dev/null 2>&1; then
  echo "FAIL: mismatched tree should reject patch" >&2
  exit 1
fi

echo "Source-local patch tests passed"
