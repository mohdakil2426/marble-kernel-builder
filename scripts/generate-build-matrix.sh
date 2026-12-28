#!/usr/bin/env bash
set -euo pipefail

PYTHON="${PYTHON:-python3}"
"${PYTHON}" - config/managers.json config/kernel-sources.json "${GITHUB_OUTPUT:-}" <<'PY'
import json
import os
import sys

managers_path = sys.argv[1]
sources_path = sys.argv[2]
github_output = sys.argv[3] if len(sys.argv) > 3 else ""

with open(managers_path, encoding="utf-8") as fh:
    managers = json.load(fh)
with open(sources_path, encoding="utf-8") as fh:
    kernel_sources = json.load(fh)
build_all_sources = os.environ.get("BUILD_SOURCE_ALL", "false") == "true"

source_flags = [
    ("melt", os.environ.get("BUILD_SOURCE_MELT", "false")),
]

lineageos_branch = os.environ.get("BUILD_SOURCE_LINEAGEOS_BRANCH", "none").strip() or "none"
if lineageos_branch == "lineage-23.2":
    source_flags.append(("lineageos-23.2", "true"))
elif lineageos_branch == "lineage-24.0":
    source_flags.append(("lineageos-24.0", "true"))
elif lineageos_branch == "both":
    source_flags.extend((("lineageos-23.2", "true"), ("lineageos-24.0", "true")))
elif lineageos_branch != "none":
    print(
        f"::error::Invalid BUILD_SOURCE_LINEAGEOS_BRANCH='{lineageos_branch}' (expected none, lineage-23.2, lineage-24.0, or both).",
        file=sys.stderr,
    )
    sys.exit(1)

source_flags.extend([
    ("evolution-x", os.environ.get("BUILD_SOURCE_EVOLUTION_X", "false")),
])

aosp_pablo_branch = os.environ.get("BUILD_SOURCE_AOSP_PABLO_BRANCH", "none").strip() or "none"
if aosp_pablo_branch == "16":
    source_flags.append(("aosp-pablo-16", "true"))
elif aosp_pablo_branch == "17":
    source_flags.append(("aosp-pablo-17", "true"))
elif aosp_pablo_branch == "both":
    source_flags.extend((("aosp-pablo-16", "true"), ("aosp-pablo-17", "true")))
elif aosp_pablo_branch != "none":
    print(
        f"::error::Invalid BUILD_SOURCE_AOSP_PABLO_BRANCH='{aosp_pablo_branch}' (expected none, 16, 17, or both).",
        file=sys.stderr,
    )
    sys.exit(1)

pa_gr_branch = os.environ.get("BUILD_SOURCE_PA_GR_BRANCH", "none").strip() or "none"
if pa_gr_branch == "calcite":
    source_flags.append(("pa-gr-calcite", "true"))
elif pa_gr_branch == "vauxite":
    source_flags.append(("pa-gr-vauxite", "true"))
elif pa_gr_branch == "both":
    source_flags.extend((("pa-gr-calcite", "true"), ("pa-gr-vauxite", "true")))
elif pa_gr_branch != "none":
    print(
        f"::error::Invalid BUILD_SOURCE_PA_GR_BRANCH='{pa_gr_branch}' (expected none, calcite, vauxite, or both).",
        file=sys.stderr,
    )
    sys.exit(1)

if build_all_sources:
    selected_sources = list(kernel_sources.keys())
else:
    selected_sources = [s for s, w in source_flags if w == "true"]

if not selected_sources:
    print(
        "::error::No kernel sources selected. Tick at least one src. checkbox or select a lineageos/aosp-pablo/pa-gr branch.",
        file=sys.stderr,
    )
    sys.exit(1)

manager_flags = [
    ("none", os.environ.get("BUILD_NONE", "false")),
    ("kernelsu", os.environ.get("BUILD_KERNELSU", "false")),
    ("kernelsu-next", os.environ.get("BUILD_KERNELSU_NEXT", "false")),
    ("sukisu-ultra", os.environ.get("BUILD_SUKISU_ULTRA", "false")),
    ("resukisu", os.environ.get("BUILD_RESUKISU", "false")),
]

selected_managers = [m for m, w in manager_flags if w == "true"]
if not selected_managers and os.environ.get("MANAGER"):
    m = os.environ["MANAGER"]
    if m in managers:
        selected_managers = [m]

if not selected_managers:
    print("::error::No managers selected. Enable at least one build_* manager checkbox.", file=sys.stderr)
    sys.exit(1)

enable_susfs = os.environ.get("ENABLE_SUSFS", "false") == "true"
include = []

for source in selected_sources:
    if source not in kernel_sources:
        print(f"::error::Unknown kernel_source preset: {source}", file=sys.stderr)
        sys.exit(1)
    for manager in selected_managers:
        if manager not in managers:
            print(f"::error::Unknown manager preset: {manager}", file=sys.stderr)
            sys.exit(1)
        meta = managers[manager]
        manager_susfs = enable_susfs and bool(meta.get("susfs_ref"))
        if enable_susfs and manager != "none" and not meta.get("susfs_ref"):
            print(f"::error::{manager} does not support SUSFS in config/managers.json", file=sys.stderr)
            sys.exit(1)
        
        mgr_label = f"{manager}-susfs" if manager_susfs else manager
        label = f"{source}-{mgr_label}"
        
        include.append({
            "kernel_source": source,
            "manager": manager,
            "enable_susfs": "true" if manager_susfs else "false",
            "label": label,
        })

matrix = json.dumps({"include": include}, separators=(",", ":"))
if github_output and github_output != "/dev/null":
    with open(github_output, "a", encoding="utf-8") as fh:
        fh.write(f"matrix={matrix}\n")
print(matrix)
PY
