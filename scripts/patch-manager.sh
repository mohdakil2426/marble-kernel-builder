#!/usr/bin/env bash
set -euo pipefail

MANAGER="${MANAGER:-none}"
KERNEL_DIR="${KERNEL_DIR:-kernel-source}"

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/.." && pwd)"

if [[ "${MANAGER}" == "none" ]]; then
  echo "No manager selected"
  exit 0
fi

source release/resolved-refs.env

if [[ -z "${manager_repo}" || -z "${manager_commit}" || -z "${manager_setup_path}" ]]; then
  echo "::error::Manager resolution missing repo, commit, or setup path"
  exit 1
fi

setup_dir="$(mktemp -d)"
trap 'rm -rf "${setup_dir}"' EXIT

pushd "${KERNEL_DIR}" >/dev/null

if [[ -d common/drivers ]]; then
  driver_dir="common/drivers"
elif [[ -d drivers ]]; then
  driver_dir="drivers"
else
  echo "::error::\"drivers/\" directory not found in ${KERNEL_DIR}"
  exit 127
fi

# External manager setup.sh scripts run `ln -sf ... drivers/kernelsu`, which
# nests a symlink inside a real directory instead of replacing it. Move any
# in-tree KernelSU directory aside (only when explicitly allowed) so the
# external manager genuinely replaces it.
if [[ -d "${driver_dir}/kernelsu" && ! -L "${driver_dir}/kernelsu" ]]; then
  if [[ "${ALLOW_IN_TREE_KSU_CONFLICTS:-false}" != "true" ]]; then
    echo "::error::In-tree KernelSU directory detected at ${driver_dir}/kernelsu; set ALLOW_IN_TREE_KSU_CONFLICTS=true to override with ${MANAGER}"
    exit 1
  fi
  echo "Moving in-tree KernelSU directory aside: ${driver_dir}/kernelsu -> ${driver_dir}/kernelsu.intree"
  rm -rf "${driver_dir}/kernelsu.intree"
  mv "${driver_dir}/kernelsu" "${driver_dir}/kernelsu.intree"
fi

if [[ "${manager_repo}" == "SukiSU-Nova/SukiSU-Nova" && "${manager_ref:-}" == "main" ]]; then
  # Bypass upstream main/kernel/setup.sh which clones a diverged Forgejo server
  # and swallows git checkout errors.
  echo "Applying ${MANAGER} directly from GitHub ${manager_repo}@${manager_commit}"
  if [[ -e KernelSU/.git ]]; then
    git -C KernelSU fetch --tags origin "${manager_commit}"
  else
    rm -rf KernelSU
    git clone "https://github.com/${manager_repo}.git" KernelSU
  fi
  git -C KernelSU checkout --detach "${manager_commit}"

  rel_kernel="$(realpath --relative-to="${driver_dir}" "KernelSU/kernel")"
  ln -sfn "${rel_kernel}" "${driver_dir}/kernelsu"

  if ! grep -q "kernelsu" "${driver_dir}/Makefile"; then
    printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "${driver_dir}/Makefile"
  fi
  if ! grep -q 'source "drivers/kernelsu/Kconfig"' "${driver_dir}/Kconfig"; then
    sed -i '/endmenu/i\source "drivers/kernelsu/Kconfig"' "${driver_dir}/Kconfig"
  fi
else
  setup_url="https://raw.githubusercontent.com/${manager_repo}/${manager_commit}/${manager_setup_path}"
  echo "Applying ${MANAGER} from ${manager_repo}@${manager_commit}"
  curl -fsSL --retry 3 --retry-delay 5 "${setup_url}" -o "${setup_dir}/manager-setup.sh"

  bash "${setup_dir}/"manager-setup.sh "${manager_commit}"
fi

if [[ ! -L "${driver_dir}/kernelsu" || ! -e "${driver_dir}/kernelsu/Kconfig" ]]; then
  echo "::error::Expected ${driver_dir}/kernelsu to be a valid symlink after applying ${MANAGER} (refusing to silently build in-tree KernelSU)"
  exit 1
fi

# Verify upstream setup scripts did not silently fall back to a different commit.
verified_dir=""
for candidate in KernelSU-Next KernelSU SukiSU-Nova BakaSU FinaSU SukiSU-Ultra SukiSU ReSukiSU; do
  if [[ -e "${candidate}/.git" ]]; then
    verified_dir="${candidate}"
    break
  fi
done

if [[ -z "${verified_dir}" ]]; then
  echo "::error::Could not locate cloned manager git repository for ${MANAGER} after setup"
  exit 1
fi

actual_commit="$(git -C "${verified_dir}" rev-parse HEAD 2>/dev/null || true)"
if [[ "${actual_commit}" != "${manager_commit}" ]]; then
  echo "::error::Manager checkout mismatch in ${verified_dir}: expected ${manager_commit}, got ${actual_commit:-unknown}"
  exit 1
fi
echo "Verified ${MANAGER} checkout in ${verified_dir} at ${actual_commit}"

if [[ "${MANAGER}" == "finasu" ]]; then
  finasu_cert_size="${FINASU_CERT_SIZE:-}"
  finasu_cert_hash="${FINASU_CERT_HASH:-}"
  if [[ -z "${finasu_cert_size}" || -z "${finasu_cert_hash}" ]]; then
    echo "INFO: FINASU_CERT_SIZE/FINASU_CERT_HASH not both set; fetching FinaSU companion metadata"
    finasu_out="${setup_dir}/finasu.out"
    mkdir -p "${setup_dir}/finasu"
    python3 "${script_dir}/marble.py" fetch-companions \
      --managers finasu \
      --has-susfs false \
      --out-dir "${setup_dir}/finasu" \
      --github-output "${finasu_out}"
    if [[ -f "${finasu_out}" ]]; then
      finasu_cert_size="$(sed -nE 's/^finasu_cert_size=//p' "${finasu_out}" | tail -n1 | tr -d '[:space:]')"
      finasu_cert_hash="$(sed -nE 's/^finasu_cert_hash=//p' "${finasu_out}" | tail -n1 | tr -d '[:space:]')"
    fi
  fi
  if [[ -z "${finasu_cert_size}" || -z "${finasu_cert_hash}" ]]; then
    echo "::error::Missing FinaSU manager cert size/hash (refusing to ship upstream placeholder cert)" >&2
    exit 1
  fi

  finasu_kbuild="${verified_dir}/kernel/Kbuild"
  if [[ ! -f "${finasu_kbuild}" ]]; then
    echo "::error::Missing FinaSU Kbuild at ${finasu_kbuild}" >&2
    exit 1
  fi
  python3 "${script_dir}/marble.py" pin-finasu-cert "${finasu_kbuild}" \
    --size "${finasu_cert_size}" \
    --hash "${finasu_cert_hash}"
  python3 "${script_dir}/marble.py" harden-finasu "${verified_dir}" \
    --enable-susfs "${ENABLE_SUSFS:-false}"
fi

popd >/dev/null
