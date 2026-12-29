#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

release_dir="${tmp_dir}/release"
mkdir -p "${release_dir}"
cat > "${release_dir}/build-info.txt" <<'INFO'
source_repo=mohdakil2426/android_kernel_xiaomi_marble
source_ref=melt-rebase
source_commit=3673961d444b5e2b879be97a161241243d543bd2
manager=bakasu
manager_repo=Baka-SU/BakaSU
manager_ref=main
manager_commit=177b01443840436b982276ec35bf2876cfec2713
manager_build_version_code=35354
manager_build_version_name=v1.0.0-177b0144@main
manager_supported_line=KernelSU Official,KOWSU,BakaSU
enable_susfs=true
susfs_reported_version=v2.2.0
source_date_epoch=1798537600
build_timestamp=Tue, 29 Dec 2026 09:46:40 +0000
INFO
cat > "${release_dir}/zip-name.env" <<'ENV'
zip_name=AK3_marble_MELT_melt_android12-5.10-266_bakasu-v1.0.0-code35354_susfs-v2.2.0_r7.zip
zip_sha256=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
ENV

KERNEL_DIR="${tmp_dir}" bash scripts/write-build-info-json.sh >/dev/null

json_file="${release_dir}/build-info.json"
[[ -f "${json_file}" ]] || {
  echo "FAIL: build-info.json was not created" >&2
  exit 1
}

PYTHON="${PYTHON:-python3}"
"${PYTHON}" - "${json_file}" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as fh:
    data = json.load(fh)

assert data["source"]["repo"] == "mohdakil2426/android_kernel_xiaomi_marble"
assert data["manager"]["name"] == "bakasu"
assert data["manager"]["build"]["version_code"] == "35354"
assert data["manager"]["build"]["version_name"] == "v1.0.0-177b0144@main"
assert data["manager"]["build"]["supported"] == [
    "KernelSU Official",
    "KOWSU",
    "BakaSU",
]
assert data["susfs"]["enabled"] is True
assert data["susfs"]["reported_version"] == "v2.2.0"
assert data["build"]["date_epoch"] == "1798537600"
assert data["build"]["timestamp"] == "Tue, 29 Dec 2026 09:46:40 +0000"
assert data["artifact"]["zip_name"].startswith("AK3_marble_MELT_melt_android12-5.10-266_bakasu")
assert data["artifact"]["zip_sha256"] == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
PY

echo "Build-info JSON tests passed"
