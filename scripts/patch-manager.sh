#!/usr/bin/env bash
set -euo pipefail

MANAGER="${MANAGER:-none}"
KERNEL_DIR="${KERNEL_DIR:-kernel-source}"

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

  if [[ -d common/drivers ]]; then
    driver_dir="common/drivers"
  elif [[ -d drivers ]]; then
    driver_dir="drivers"
  else
    echo "::error::\"drivers/\" directory not found in ${KERNEL_DIR}"
    exit 127
  fi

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
popd >/dev/null
