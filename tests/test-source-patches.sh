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
for name, preset in presets.items():
    assert not preset.get("source_patches"), f"{name} must not declare source_patches when none are active"
print("active presets have no source_patches ok")
PY

tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

# Noop path for melt (no patches)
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

# Synthetic preset + patch directory fixture covering ref gating, apply, and reject paths
synth_patches="${tmp}/patches/synth"
synth_config="${tmp}/kernel-sources.json"
mkdir -p "${synth_patches}"

cat >"${synth_patches}/series" <<'SERIES'
# synthetic patch series
0001-synth-init.patch
SERIES

cat >"${synth_patches}/0001-synth-init.patch" <<'PATCH'
--- a/drivers/synth/example.c
+++ b/drivers/synth/example.c
@@ -1,4 +1,4 @@
 int synth_value(void)
 {
-    int val;
+    int val = 0;
     return val;
 }
PATCH

"${PYTHON}" - "${synth_config}" "${synth_patches}" <<'PY'
import json
import sys
from pathlib import Path

cfg_path, patch_dir = Path(sys.argv[1]), sys.argv[2]
cfg = {
    "synth-src": {
        "display": "Synthetic Source",
        "default_ref": "main",
        "source_patches": {
            "enabled": True,
            "dir": patch_dir,
            "match_refs": ["main", "next"],
        },
    }
}
cfg_path.write_text(json.dumps(cfg, indent=2), encoding="utf-8")
PY

# Ref mismatch skips
out="$(
  CONFIG_JSON="${synth_config}" KERNEL_SOURCE=synth-src SOURCE_REF=other-branch \
    KERNEL_DIR="${tmp}/kernel-source" \
    bash scripts/apply-kernel-source-patches.sh
)"
echo "${out}" | grep -qi 'Skipping\|ref' || {
  echo "FAIL: synth-src non-matching ref should skip" >&2
  echo "${out}" >&2
  exit 1
}

# Apply on a mini tree for each matching ref
for ref in main next; do
  tree="${tmp}/ks-${ref}"
  mkdir -p "${tree}/drivers/synth"
  cat >"${tree}/drivers/synth/example.c" <<'C'
int synth_value(void)
{
    int val;
    return val;
}
C

  CONFIG_JSON="${synth_config}" KERNEL_SOURCE=synth-src SOURCE_REF="${ref}" \
    KERNEL_DIR="${tree}" \
    bash scripts/apply-kernel-source-patches.sh >/dev/null

  grep -q 'int val = 0;' "${tree}/drivers/synth/example.c" || {
    echo "FAIL: synthetic patch did not apply for synth-src@${ref}" >&2
    cat "${tree}/drivers/synth/example.c" >&2
    exit 1
  }
done

# Reject path: tree without matching hunk must fail hard
mkdir -p "${tmp}/ks-bad/drivers/synth"
echo '/* empty */' >"${tmp}/ks-bad/drivers/synth/example.c"
if CONFIG_JSON="${synth_config}" KERNEL_SOURCE=synth-src SOURCE_REF=main \
  KERNEL_DIR="${tmp}/ks-bad" \
  bash scripts/apply-kernel-source-patches.sh >/dev/null 2>&1; then
  echo "FAIL: mismatched tree should reject patch" >&2
  exit 1
fi

echo "Source-local patch tests passed"
