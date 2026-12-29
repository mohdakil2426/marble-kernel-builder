#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "${tmp_dir}"' EXIT

release_dir="${tmp_dir}/release"
mkdir -p "${release_dir}"
printf 'image\n' > "${release_dir}/Image"
printf 'zip\n' > "${release_dir}/test.zip"
cat > "${release_dir}/zip-name.env" <<'ENV'
zip_name=test.zip
ENV
cat > "${release_dir}/build-info.txt" <<'INFO'
kernel_source=melt
kernel_source_display=Melt
kernel_source_author=Melt
rom_family=hyperos
rom_support=Official Xiaomi stock HyperOS only
supported_rom_label=HyperOS
source_repo=mohdakil2426/android_kernel_xiaomi_marble
source_ref=melt-rebase
source_commit=3673961d444b5e2b879be97a161241243d543bd2
workflow_run=https://github.com/mohdakil2426/marble-kernel-builder/actions/runs/1
manager=kernelsu-next
manager_repo=pershoot/KernelSU-Next
manager_ref=dev-susfs
manager_commit=5a8a604a9078c2fbfb50e2b0cba87b3a6f4da1c2
manager_tag=v3.2.0
manager_version_code=33201
manager_setup_path=kernel/setup.sh
enable_susfs=true
susfs_version=v2.2.0
susfs_kernel_branch=gki-android12-5.10
susfs_ref=4003ecf2d01c6d13fa8edf6c4f2607365738dc3d
susfs_commit=4003ecf2d01c6d13fa8edf6c4f2607365738dc3d
susfs_reported_version=v2.2.0
susfs_url=https://gitlab.com/simonpunk/susfs4ksu/-/commit/4003ecf2d01c6d13fa8edf6c4f2607365738dc3d
lto=thin
toolchain=android-r416183b
cache_backend=ghcr-oras
cache_restore_tier=exact
ccache_hit=false
thinlto_cache_hit=false
ccache_key=marble-builder-ccache-v5-test-key
thinlto_cache_key=marble-builder-thinlto-v2-test-key
package_family=MELT
quality_label=melt-stable-candidate
INFO
printf '%s\n' '  Hits:             10 / 100 (10.00%)' > "${release_dir}/ccache-stats.txt"

KERNEL_DIR="${tmp_dir}" MANAGER=kernelsu-next ENABLE_SUSFS=true BUILD_SCOPE=image-only GITHUB_RUN_NUMBER=49 \
  bash scripts/generate-build-summary.sh >/dev/null

summary="${release_dir}/summary.md"

required_patterns=(
  'Official Xiaomi stock HyperOS only'
  'Marble Kernel'
  'Poco F5'
  'Kernel Source'
  'Melt'
  'img\.shields\.io/badge/KernelSU--Next-v3\.2\.0_%2333201-4CAF50'
  'img\.shields\.io/badge/SUSFS-v2\.2\.0-FF6D00'
  'Run #49'
  'Build Configuration'
  'Manager — KernelSU-Next'
  '## .*SUSFS'
  'Installation'
  'Prerequisites'
  'Flash Steps'
  '\[!WARNING\]'
  'Artifacts & Checksums'
  'SHA256 Checksums'
  'Credits'
  'pershoot/KernelSU-Next'
  'mohdakil2426/android_kernel_xiaomi_marble'
  'gitlab\.com/simonpunk/susfs4ksu'
  'marblein'
  'Flash the ZIP to the active slot'
  'GitHub Actions'
  'SUSFS userspace module'
  'LTO'
  'Toolchain'
  'android-r416183b'
  'melt-stable-candidate'
  '^## .*Cache$'
  'marble-ci-cache-start'
  'Cache backend'
  'Restore tier'
  'ccache hit'
  'ThinLTO hit'
  '`ghcr-oras`'
  '`exact`'
  'GitHub Release notes'
  'ccache -s'
  '```text'
  'github.com/mohdakil2426/android_kernel_xiaomi_marble'
)

# Hardcoded maintainer names must never appear in credits.
if grep -Eq 'Pzqqt' "${summary}"; then
  echo "FAIL: summary credits must not hardcode Pzqqt" >&2
  exit 1
fi

for pattern in "${required_patterns[@]}"; do
  if ! grep -Eq "${pattern}" "${summary}"; then
    echo "FAIL: summary missing pattern: ${pattern}" >&2
    exit 1
  fi
done

# Cache section must be stripable for release notes.
stripped="$(
  python3 - "${summary}" <<'PY'
import pathlib
import sys

sys.path.insert(0, "scripts")
from marble_lib.common import strip_cache_section

sys.stdout.write(strip_cache_section(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")))
PY
)"
if echo "${stripped}" | grep -Eq 'marble-ci-cache|Cache backend|Restore tier|ccache hit|ThinLTO hit'; then
  echo "FAIL: stripped summary still contains CI cache section" >&2
  exit 1
fi
if echo "${stripped}" | grep -Eq '^## .*Cache$'; then
  echo "FAIL: stripped summary still has Cache heading" >&2
  exit 1
fi
if ! echo "${stripped}" | grep -Eq 'Build Configuration|Credits'; then
  echo "FAIL: stripped summary lost main release content" >&2
  exit 1
fi

blocked_patterns=(
  'Built Devices'
  'Baseband Guard'
  'BBG'
  'Ptrace Leak Fix'
  'Unicode Fix'
  'Performance & Networking'
  'System Features'
  'Community Managers'
  'Features & Capabilities'
  'Security & Privacy'
  'Manager Applications'
  'Changelog'
  'Previous Releases'
)

for pattern in "${blocked_patterns[@]}"; do
  if grep -q "${pattern}" "${summary}"; then
    echo "FAIL: summary contains blocked pattern: ${pattern}" >&2
    exit 1
  fi
done

echo "Summary format tests passed"
