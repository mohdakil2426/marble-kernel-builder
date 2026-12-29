#!/usr/bin/env bash
set -euo pipefail

KERNEL_DIR="${KERNEL_DIR:-kernel-source}"
ENABLE_SUSFS="${ENABLE_SUSFS:-false}"
RESOLVED_REFS_FILE="${RESOLVED_REFS_FILE:-release/resolved-refs.env}"

if [[ "${ENABLE_SUSFS}" != "true" ]]; then
  echo "SUSFS disabled"
  exit 0
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck disable=SC1091
source config/marble.env
# shellcheck disable=SC1091
source "${script_dir}/lib/git-common.sh"
# shellcheck disable=SC1090
source "${RESOLVED_REFS_FILE}"

if [[ -z "${susfs_commit:-}" || -z "${susfs_kernel_branch:-}" ]]; then
  echo "::error::SUSFS resolution missing commit or kernel branch" >&2
  exit 1
fi

existing_susfs_dir="${SUSFS_DIR:-${susfs_dir:-}}"
susfs_dir=""
if [[ -n "${existing_susfs_dir}" && -d "${existing_susfs_dir}" ]]; then
  if [[ -e "${existing_susfs_dir}/.git" ]] && git -C "${existing_susfs_dir}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    existing_head="$(git -C "${existing_susfs_dir}" rev-parse HEAD 2>/dev/null || true)"
    if [[ "${existing_head}" == "${susfs_commit}" ]]; then
      susfs_dir="${existing_susfs_dir}"
      echo "Reusing SUSFS checkout at ${susfs_dir} (${susfs_commit})"
    fi
  elif [[ -d "${existing_susfs_dir}/kernel_patches" ]]; then
    stamp_commit=""
    if [[ -f "${existing_susfs_dir}/.susfs-commit" ]]; then
      stamp_commit="$(tr -d '[:space:]' < "${existing_susfs_dir}/.susfs-commit" || true)"
    fi
    if [[ -n "${susfs_commit}" && "${stamp_commit}" != "${susfs_commit}" ]]; then
      echo "::warning::Ignoring extracted SUSFS bundle at ${existing_susfs_dir}: .susfs-commit '${stamp_commit:-missing}' != expected '${susfs_commit}'" >&2
    else
      susfs_dir="${existing_susfs_dir}"
      echo "Reusing extracted SUSFS bundle at ${susfs_dir} (${susfs_commit})"
    fi
  fi
fi

if [[ -z "${susfs_dir}" ]]; then
  work_root="$(pwd)"
  susfs_dir="${work_root}/susfs4ksu"
  clone_susfs_checkout "${SUSFS_REPO}" "${susfs_dir}" "${susfs_commit}"
fi

patch_root="${susfs_dir}/kernel_patches"
if [[ ! -d "${patch_root}" ]]; then
  echo "::error::Missing SUSFS patch directory: ${patch_root}" >&2
  exit 1
fi

pushd "${KERNEL_DIR}" >/dev/null
patch_suffix="${susfs_kernel_branch#gki-}"
main_patch="${patch_root}/50_add_susfs_in_gki-${patch_suffix}.patch"
if [[ ! -f "${main_patch}" ]]; then
  echo "::error::Missing main SUSFS kernel patch for ${susfs_kernel_branch}" >&2
  exit 1
fi

patch_to_apply="${main_patch}"
adapted_patch=""
cleanup_adapted_patch() {
  if [[ -n "${adapted_patch}" && -f "${adapted_patch}" ]]; then
    rm -f "${adapted_patch}"
  fi
}
trap cleanup_adapted_patch EXIT

# Temporary compatibility adapter for Linux 5.10.270+ (e.g. lineageos-24.0) where
# vfs_statx() added `if (error) goto out_path;` after vfs_getattr(), while upstream
# susfs4ksu 50_add_susfs_in_gki-android12-5.10.patch still expects the older layout.
# Auto-skips if the kernel lacks the guard or once upstream SUSFS includes it.
if [[ -f "fs/stat.c" ]]; then
  adapted_candidate="$(mktemp)"
  adapt_status="$(
    python3 - "fs/stat.c" "${main_patch}" "${adapted_candidate}" <<'PY'
import pathlib, re, sys

stat_c = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8", errors="replace")
patch_text = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8")
out_path = pathlib.Path(sys.argv[3])

kernel_needle = (
    "\terror = vfs_getattr(&path, stat, request_mask, flags);\n"
    "\tif (error)\n"
    "\t\tgoto out_path;\n"
    "\tstat->mnt_id = real_mount(path.mnt)->mnt_id;\n"
)
if kernel_needle not in stat_c:
    print("skip-kernel")
    raise SystemExit(0)

# Locate the fs/stat.c section in the unified diff.
marker = "diff --git a/fs/stat.c b/fs/stat.c\n"
start = patch_text.find(marker)
if start == -1:
    print("skip-no-section")
    raise SystemExit(0)
next_diff = patch_text.find("\ndiff --git ", start + len(marker))
section_end = next_diff + 1 if next_diff != -1 else len(patch_text)
section = patch_text[start:section_end]

if " \tif (error)\n \t\tgoto out_path;\n" in section:
    print("skip-upstream-fixed")
    raise SystemExit(0)

old_seq = (
    " \terror = vfs_getattr(&path, stat, request_mask, flags);\n"
    "+#ifdef CONFIG_KSU_SUSFS_SUS_KSTAT\n"
)
new_seq = (
    " \terror = vfs_getattr(&path, stat, request_mask, flags);\n"
    " \tif (error)\n"
    " \t\tgoto out_path;\n"
    "+#ifdef CONFIG_KSU_SUSFS_SUS_KSTAT\n"
)

if section.count(old_seq) != 1:
    print("skip-pattern-mismatch")
    raise SystemExit(0)

seq_pos = section.find(old_seq)
hunk_matches = list(re.finditer(r"^@@ -(\d+),(\d+) \+(\d+),(\d+) @@", section[:seq_pos], re.M))
if not hunk_matches:
    print("skip-no-hunk")
    raise SystemExit(0)

hm = hunk_matches[-1]
new_hdr = f"@@ -{hm.group(1)},{int(hm.group(2)) + 2} +{hm.group(3)},{int(hm.group(4)) + 2} @@"
updated_section = (
    section[: hm.start()]
    + new_hdr
    + section[hm.end() : seq_pos]
    + new_seq
    + section[seq_pos + len(old_seq) :]
)
out_path.write_text(patch_text[:start] + updated_section + patch_text[section_end:], encoding="utf-8")
print("adapted")
PY
  )"
  if [[ "${adapt_status}" == "adapted" ]]; then
    adapted_patch="${adapted_candidate}"
    patch_to_apply="${adapted_patch}"
    echo "Adapted SUSFS fs/stat.c vfs_statx hunk for upstream 'if (error) goto out_path;' guard"
  else
    rm -f "${adapted_candidate}"
  fi
fi

patch --forward --batch -p1 < "${patch_to_apply}"

rsync -a "${susfs_dir}/kernel_patches/fs/" fs/
rsync -a "${susfs_dir}/kernel_patches/include/" include/

manager_kconfig=""
for candidate in \
  KernelSU/kernel/Kconfig \
  KernelSU-Next/kernel/Kconfig \
  SukiSU-Nova/kernel/Kconfig \
  BakaSU/kernel/Kconfig \
  FinaSU/kernel/Kconfig \
  SukiSU-Ultra/kernel/Kconfig \
  SukiSU/kernel/Kconfig \
  ReSukiSU/kernel/Kconfig \
  drivers/kernelsu/Kconfig; do
  if [[ -f "${candidate}" ]]; then
    manager_kconfig="${candidate}"
    break
  fi
done

if [[ -z "${manager_kconfig}" ]]; then
  echo "::error::Could not find manager source directory for SUSFS integration" >&2
  exit 1
fi

manager_desc="${manager_repo:-unknown}"
if [[ -n "${manager_ref:-}" ]]; then
  manager_desc+="@${manager_ref}"
fi

if ! grep -q '^config KSU_SUSFS$' "${manager_kconfig}"; then
  echo "::error::Official manager ref ${manager_desc} does not include manager-side SUSFS support" >&2
  exit 1
fi

echo "Using manager-side SUSFS support from ${manager_desc}"

popd >/dev/null
echo "SUSFS applied from ${susfs_commit}"
