#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

if ! command -v unzip >/dev/null 2>&1; then
  echo "SKIP: unzip not available in PATH"
  exit 0
fi

PYTHON="${PYTHON:-python3}"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

build_fixture() {
  local case_dir="$1"
  local omit_entry="${2:-}"
  local tamper_zip_image="${3:-false}"
  local zip_name="AK3_marble_MELT_melt_noroot_r1.zip"
  local rel_dir="${case_dir}/release"
  mkdir -p "${rel_dir}"

  "${PYTHON}" - "${rel_dir}" "${zip_name}" "${omit_entry}" "${tamper_zip_image}" <<'PY'
import hashlib
import os
import sys
import zipfile

rel_dir, zip_name, omit_entry, tamper_flag = sys.argv[1:5]
tamper_zip_image = tamper_flag == "true"

image_bytes = b"ARM64" + (b"\x00" * 5100000)
with open(os.path.join(rel_dir, "Image"), "wb") as fh:
    fh.write(image_bytes)

entries = {
    "Image": (b"TAMPER" + image_bytes[6:]) if tamper_zip_image else image_bytes,
    "anykernel.sh": b"#!/sbin/sh\n",
    "banner": b"Marble Kernel\n",
    "LICENSE": b"GPL\n",
    "META-INF/com/google/android/update-binary": b"#!/sbin/sh\n",
    "META-INF/com/google/android/updater-script": b"#AK3\n",
    "tools/ak3-core.sh": b"#core\n",
    "tools/busybox": b"busybox",
    "tools/magiskboot": b"magiskboot",
}

zip_path = os.path.join(rel_dir, zip_name)
with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_STORED) as zf:
    for name, data in entries.items():
        if name == omit_entry:
            continue
        zf.writestr(name, data)

with open(zip_path, "rb") as fh:
    digest = hashlib.sha256(fh.read()).hexdigest()

with open(os.path.join(rel_dir, "zip-name.env"), "w", encoding="utf-8", newline="\n") as fh:
    fh.write(f"zip_name={zip_name}\n")
    fh.write(f"zip_sha256={digest}\n")
PY
}

# 1. Valid zip passes and records zip_sha256 + image_match=true
valid_dir="${tmp_dir}/valid"
build_fixture "${valid_dir}"
KERNEL_DIR="${valid_dir}" bash scripts/audit-flashable-zip.sh >/dev/null
expected_sha="$(sha256sum "${valid_dir}/release/AK3_marble_MELT_melt_noroot_r1.zip" | awk '{print $1}')"
audit_file="${valid_dir}/release/zip-audit.txt"
grep -Fxq "zip_sha256=${expected_sha}" "${audit_file}" || {
  echo "FAIL: valid zip audit missing expected zip_sha256" >&2
  cat "${audit_file}" >&2
  exit 1
}
grep -Fxq "image_match=true" "${audit_file}" || {
  echo "FAIL: valid zip audit missing image_match=true" >&2
  cat "${audit_file}" >&2
  exit 1
}
for key in zip_path zip_size zip_entries image_file_type; do
  grep -q "^${key}=" "${audit_file}" || {
    echo "FAIL: valid zip audit missing key ${key}" >&2
    cat "${audit_file}" >&2
    exit 1
  }
done

# 2. Corrupt zip fails
corrupt_dir="${tmp_dir}/corrupt"
build_fixture "${corrupt_dir}"
printf 'not a valid zip' > "${corrupt_dir}/release/AK3_marble_MELT_melt_noroot_r1.zip"
if KERNEL_DIR="${corrupt_dir}" bash scripts/audit-flashable-zip.sh >/dev/null 2>&1; then
  echo "FAIL: corrupt zip should fail audit" >&2
  exit 1
fi

# 3. Bad zip_sha256 fails
badsha_dir="${tmp_dir}/badsha"
build_fixture "${badsha_dir}"
sed -i 's/^zip_sha256=.*/zip_sha256=0000000000000000000000000000000000000000000000000000000000000000/' \
  "${badsha_dir}/release/zip-name.env"
if KERNEL_DIR="${badsha_dir}" bash scripts/audit-flashable-zip.sh >/dev/null 2>&1; then
  echo "FAIL: mismatched zip_sha256 should fail audit" >&2
  exit 1
fi

# 4. Mismatched archived Image fails
mismatch_dir="${tmp_dir}/mismatch"
build_fixture "${mismatch_dir}" "" "true"
if KERNEL_DIR="${mismatch_dir}" bash scripts/audit-flashable-zip.sh >/dev/null 2>&1; then
  echo "FAIL: mismatched archived Image should fail audit" >&2
  exit 1
fi

# 5. Missing required entry fails
missing_dir="${tmp_dir}/missing"
build_fixture "${missing_dir}" "tools/magiskboot"
if KERNEL_DIR="${missing_dir}" bash scripts/audit-flashable-zip.sh >/dev/null 2>&1; then
  echo "FAIL: missing required zip entry should fail audit" >&2
  exit 1
fi

echo "Flashable zip audit tests passed"
