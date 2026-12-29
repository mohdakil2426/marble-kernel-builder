#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/.." && pwd)"

source config/marble.env

KERNEL_DIR="${KERNEL_DIR:-kernel-source}"
BUILD_SCOPE="${BUILD_SCOPE:-image-only}"
MANAGER="${MANAGER:-none}"
ENABLE_SUSFS="${ENABLE_SUSFS:-false}"
JOBS="${JOBS:-$(nproc)}"
USE_CCACHE="${USE_CCACHE:-true}"
TOOLCHAIN="${TOOLCHAIN:-android-r416183b}"

# Use full runner vCPUs by default (15 GiB RAM runners). Optional JOBS_CAP env
# lets callers explicitly cap parallelism when desired.
if [[ -n "${JOBS_CAP:-}" && "${JOBS_CAP}" =~ ^[0-9]+$ ]] && (( JOBS_CAP > 0 && JOBS > JOBS_CAP )); then
  echo "Capping JOBS from ${JOBS} to ${JOBS_CAP} (JOBS_CAP)"
  JOBS="${JOBS_CAP}"
fi

pushd "${KERNEL_DIR}" >/dev/null
mkdir -p "${OUT_DIR}" "${RELEASE_DIR}"

export ARCH
export SUBARCH="${ARCH}"
export KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-marble}"
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-github-actions}"
if [[ -z "${KBUILD_BUILD_TIMESTAMP:-}" ]]; then
  if [[ -n "${SOURCE_COMMIT_TIMESTAMP:-}" ]]; then
    export KBUILD_BUILD_TIMESTAMP="${SOURCE_COMMIT_TIMESTAMP}"
  else
    git_timestamp="$(git log -1 --format=%cD 2>/dev/null || true)"
    if [[ -n "${git_timestamp}" ]]; then
      export KBUILD_BUILD_TIMESTAMP="${git_timestamp}"
    fi
  fi
fi
if [[ -n "${SOURCE_DATE_EPOCH:-}" ]]; then
  export SOURCE_DATE_EPOCH
else
  derived_epoch=""
  if [[ -n "${SOURCE_COMMIT_TIMESTAMP:-}" ]]; then
    if [[ "${SOURCE_COMMIT_TIMESTAMP}" =~ ^[0-9]+$ ]]; then
      derived_epoch="${SOURCE_COMMIT_TIMESTAMP}"
    elif command -v date >/dev/null 2>&1; then
      derived_epoch="$(date -u -d "${SOURCE_COMMIT_TIMESTAMP}" +%s 2>/dev/null || true)"
    fi
  fi
  if [[ -z "${derived_epoch}" ]]; then
    derived_epoch="$(git log -1 --format=%ct 2>/dev/null || true)"
  fi
  if [[ "${derived_epoch}" =~ ^[0-9]+$ ]]; then
    export SOURCE_DATE_EPOCH="${derived_epoch}"
  fi
fi
export CCACHE_DIR="${CCACHE_DIR:-${HOME}/.ccache}"
export CCACHE_COMPILERCHECK=content
export CCACHE_NOHASHDIR=true
export CCACHE_SLOPPINESS=include_file_mtime,include_file_ctime,time_macros,file_macro

if [[ -n "${ANDROID_CLANG_BIN:-}" ]]; then
  if [[ ! -x "${ANDROID_CLANG_BIN}/clang" ]]; then
    echo "::error::ANDROID_CLANG_BIN does not contain clang: ${ANDROID_CLANG_BIN}"
    exit 1
  fi
  export PATH="${ANDROID_CLANG_BIN}:${PATH}"
fi

if [[ "${USE_CCACHE}" == "true" ]] && command -v ccache >/dev/null 2>&1; then
  export CC="ccache clang"
  # Raise uncompressed ccache ceilings to accommodate full LLVM 22 / Android Clang trees;
  # run cleanup immediately so oversized restored caches stay bounded.
  if [[ "${TOOLCHAIN}" == "llvm-22.1.8" ]]; then
    ccache -M 6G
  else
    ccache -M 4G
  fi
  # Never leave CCACHE_COMPRESS="false" in env: ccache >=4 treats "false" as invalid.
  ENABLE_CCACHE_COMPRESS="${ENABLE_CCACHE_COMPRESS:-false}"
  unset CCACHE_COMPRESS
  if [[ "${ENABLE_CCACHE_COMPRESS}" == "true" ]]; then
    ccache -o compression=true
    # compression_level is supported on modern ccache; ignore if unavailable.
    ccache -o compression_level=1 2>/dev/null || true
  else
    # Avoid double zstd compression when actions/cache or tar --zstd archives the dir.
    ccache -o compression=false
  fi
  ccache -c || true
  ccache -z || true
else
  export CC="clang"
fi

clang --version | tee "${RELEASE_DIR}/build.log"

DEFCONFIG_MODE="${DEFCONFIG_MODE:-single}"
case "${DEFCONFIG_MODE}" in
  single)
    active_defconfig="${DEFCONFIG:-marble_defconfig}"
    echo "Using single defconfig: ${active_defconfig}" | tee -a "${RELEASE_DIR}/build.log"
    make O="${OUT_DIR}" ARCH="${ARCH}" LLVM=1 LLVM_IAS=1 CC="${CC}" "${active_defconfig}" 2>&1 | tee -a "${RELEASE_DIR}/build.log"
    ;;
  gki_fragments)
    base_defconfig="${BASE_DEFCONFIG:-gki_defconfig}"
    echo "Using GKI base defconfig: ${base_defconfig}" | tee -a "${RELEASE_DIR}/build.log"
    make O="${OUT_DIR}" ARCH="${ARCH}" LLVM=1 LLVM_IAS=1 CC="${CC}" "${base_defconfig}" 2>&1 | tee -a "${RELEASE_DIR}/build.log"

    if [[ -z "${CONFIG_FRAGMENTS:-}" ]]; then
      echo "::error::DEFCONFIG_MODE=gki_fragments requires CONFIG_FRAGMENTS"
      exit 1
    fi

    fragment_paths=()
    # shellcheck disable=SC2206
    fragment_list=(${CONFIG_FRAGMENTS})
    for fragment in "${fragment_list[@]}"; do
      fragment_path="arch/${ARCH}/configs/${fragment}"
      if [[ ! -f "${fragment_path}" ]]; then
        echo "::error::Missing config fragment: ${fragment_path}"
        exit 1
      fi
      fragment_paths+=("${fragment_path}")
      echo "  + fragment ${fragment_path}" | tee -a "${RELEASE_DIR}/build.log"
    done

    if [[ ! -x scripts/kconfig/merge_config.sh ]]; then
      echo "::error::scripts/kconfig/merge_config.sh is missing or not executable"
      exit 1
    fi
    ./scripts/kconfig/merge_config.sh -O "${OUT_DIR}" -m "${OUT_DIR}/.config" "${fragment_paths[@]}" 2>&1 | tee -a "${RELEASE_DIR}/build.log"
    ;;
  *)
    echo "::error::Unsupported DEFCONFIG_MODE: ${DEFCONFIG_MODE}"
    exit 1
    ;;
esac

if [[ "${MANAGER}" != "none" ]]; then
  scripts/config --file "${OUT_DIR}/.config" -e KSU
fi
if [[ "${ENABLE_SUSFS}" == "true" ]]; then
  scripts/config --file "${OUT_DIR}/.config" -d KSU_TRACEPOINT_HOOK -d KSU_MANUAL_HOOK -e KSU_SUSFS
  susfs_opts=(
    KSU_SUSFS_SUS_PATH
    KSU_SUSFS_SUS_MOUNT
    KSU_SUSFS_AUTO_ADD_SUS_KSU_DEFAULT_MOUNT
    KSU_SUSFS_AUTO_ADD_SUS_BIND_MOUNT
    KSU_SUSFS_SUS_KSTAT
    KSU_SUSFS_AUTO_ADD_TRY_UMOUNT_FOR_BIND_MOUNT
    KSU_SUSFS_SUS_OVERLAYFS
    KSU_SUSFS_TRY_UMOUNT
    KSU_SUSFS_ENABLE_LOG
    KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS
    KSU_SUSFS_SPOOF_UNAME
    KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG
    KSU_SUSFS_OPEN_REDIRECT
    KSU_SUSFS_SUS_MAP
  )
  for opt in "${susfs_opts[@]}"; do
    scripts/config --file "${OUT_DIR}/.config" -e "${opt}" || true
  done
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
  if [[ -n "${manager_kconfig}" ]] && grep -qE '^config[[:space:]]+KSU_SUSFS_PRIORITY_UID_FILTER([[:space:]]|$)' "${manager_kconfig}"; then
    scripts/config --file "${OUT_DIR}/.config" -e KSU_SUSFS_PRIORITY_UID_FILTER || true
  fi
  if [[ "${MANAGER}" == "finasu" ]]; then
    # Run check_susfs_inline.sh here (after apply-susfs.sh has patched the kernel tree)
    # so KSU_HOOK_SUSFS_INLINE reflects the actual patched source, not the pre-SUSFS tree.
    finasu_inline_check=""
    for candidate in FinaSU/kernel/tools/check_susfs_inline.sh KernelSU/kernel/tools/check_susfs_inline.sh drivers/kernelsu/tools/check_susfs_inline.sh; do
      if [[ -f "${candidate}" ]]; then
        finasu_inline_check="${candidate}"
        break
      fi
    done
    finasu_use_inline="false"
    if [[ -n "${finasu_inline_check}" ]]; then
      if bash "${finasu_inline_check}" . >> "${RELEASE_DIR}/build.log" 2>&1; then
        finasu_use_inline="true"
      else
        echo "::warning::FinaSU check_susfs_inline.sh reported unsupported inline hooks (keeping Tracepoint)" | tee -a "${RELEASE_DIR}/build.log"
      fi
    elif [[ -n "${FINASU_INLINE_HOOK_FLAG:-}" && -f "${FINASU_INLINE_HOOK_FLAG}" && "$(tr -d '[:space:]' < "${FINASU_INLINE_HOOK_FLAG}")" == "true" ]]; then
      finasu_use_inline="true"
    fi
    if [[ "${finasu_use_inline}" == "true" ]]; then
      echo "FinaSU inline hook check passed; enabling KSU_HOOK_SUSFS_INLINE" | tee -a "${RELEASE_DIR}/build.log"
      scripts/config --file "${OUT_DIR}/.config" -d KSU_HOOK_TRACEPOINT -e KSU_HOOK_SUSFS_INLINE || true
    else
      echo "FinaSU keeping KSU_HOOK_TRACEPOINT" | tee -a "${RELEASE_DIR}/build.log"
      scripts/config --file "${OUT_DIR}/.config" -d KSU_HOOK_SUSFS_INLINE -e KSU_HOOK_TRACEPOINT || true
    fi
  fi
fi

# Apply selectable Clang LTO for all presets (including gki_fragments / Melt).
# Default thin is free-runner safe with swap + thinlto job caps; full needs more RAM.
LTO="${LTO:-thin}"
echo "Applying LTO mode: ${LTO}" | tee -a "${RELEASE_DIR}/build.log"
case "${LTO}" in
  none)
    scripts/config --file "${OUT_DIR}/.config" \
      -d LTO_CLANG -d LTO_CLANG_THIN -d LTO_CLANG_FULL -e LTO_NONE || true
    # Also clear common Android synonyms if present
    scripts/config --file "${OUT_DIR}/.config" -e LTO_CLANG_NONE 2>/dev/null || true
    ;;
  thin)
    scripts/config --file "${OUT_DIR}/.config" \
      -d LTO_NONE -d LTO_CLANG_NONE -d LTO_CLANG_FULL -e LTO_CLANG -e LTO_CLANG_THIN || true
    ;;
  full)
    scripts/config --file "${OUT_DIR}/.config" \
      -d LTO_NONE -d LTO_CLANG_NONE -d LTO_CLANG_THIN -e LTO_CLANG -e LTO_CLANG_FULL || true
    echo "::warning::LTO=full is memory-heavy on free GitHub runners; prefer thin unless on high-RAM hosts"
    ;;
  *)
    echo "::error::Unsupported LTO=${LTO}"
    exit 1
    ;;
esac

make O="${OUT_DIR}" ARCH="${ARCH}" LLVM=1 LLVM_IAS=1 CC="${CC}" olddefconfig 2>&1 | tee -a "${RELEASE_DIR}/build.log"

if [[ "${MANAGER}" != "none" ]] && ! grep -q '^CONFIG_KSU=y$' "${OUT_DIR}/.config"; then
  echo "::error::CONFIG_KSU is not enabled in the final kernel config"
  exit 1
fi
if [[ "${ENABLE_SUSFS}" == "true" ]] && ! grep -q '^CONFIG_KSU_SUSFS=y$' "${OUT_DIR}/.config"; then
  echo "::error::CONFIG_KSU_SUSFS is not enabled in the final kernel config"
  exit 1
fi

case "${LTO}" in
  thin)
    if ! grep -q '^CONFIG_LTO_CLANG_THIN=y$' "${OUT_DIR}/.config"; then
      echo "::error::CONFIG_LTO_CLANG_THIN is not enabled in the final kernel config"
      exit 1
    fi
    ;;
  full)
    if ! grep -q '^CONFIG_LTO_CLANG_FULL=y$' "${OUT_DIR}/.config"; then
      echo "::error::CONFIG_LTO_CLANG_FULL is not enabled in the final kernel config"
      exit 1
    fi
    ;;
  none)
    if grep -Eq '^CONFIG_LTO_CLANG_(THIN|FULL)=y$' "${OUT_DIR}/.config"; then
      echo "::error::Clang LTO (thin or full) is unexpectedly enabled in the final kernel config for LTO=none"
      exit 1
    fi
    ;;
esac

if ! python3 "${script_dir}/marble.py" verify-fragment \
  --config "${OUT_DIR}/.config" \
  --fragments "${CONFIG_FRAGMENTS:-}" \
  --kernel-dir "." \
  --manager "${MANAGER}" \
  --enable-susfs "${ENABLE_SUSFS}" \
  --out "${RELEASE_DIR}/fragment-check.txt"; then
  echo "::warning::verify-fragment reported config drift; see ${RELEASE_DIR}/fragment-check.txt" >&2
fi

targets=(Image)
if [[ "${BUILD_SCOPE}" == "full" ]]; then
  targets+=(modules dtbs)
fi

make_args=(-j"${JOBS}" O="${OUT_DIR}" ARCH="${ARCH}" LLVM=1 LLVM_IAS=1 CC="${CC}")
if [[ "${LTO}" == "thin" ]]; then
  # Cap ThinLTO parallel codegen to avoid OOM spikes during link.
  THINLTO_JOBS="${THINLTO_JOBS:-${JOBS}}"
  if [[ ! "${THINLTO_JOBS}" =~ ^[1-9][0-9]*$ ]]; then
    echo "::warning::Invalid THINLTO_JOBS='${THINLTO_JOBS}'; defaulting to ${JOBS}." >&2
    THINLTO_JOBS="${JOBS}"
  fi
  # Durable ThinLTO cache (restored/saved by the workflow when present).
  THINLTO_CACHE_DIR="${THINLTO_CACHE_DIR:-${HOME}/.cache/thinlto}"
  mkdir -p "${THINLTO_CACHE_DIR}"
  if [[ "${RELEASE_DIR}" = /* ]]; then
    release_dir_abs="${RELEASE_DIR}"
  else
    release_dir_abs="$(pwd)/${RELEASE_DIR}"
  fi
  wrapper="${release_dir_abs}/ld-thinlto-wrapper"
  if [[ "${wrapper}" =~ [[:space:]] ]]; then
    echo "::error::ThinLTO LD wrapper path contains whitespace (unsupported by GNU Make LD=): ${wrapper}" >&2
    exit 1
  fi
  ld_lld_bin="ld.lld"
  if [[ -n "${ANDROID_CLANG_BIN:-}" && -x "${ANDROID_CLANG_BIN}/ld.lld" ]]; then
    ld_lld_bin="${ANDROID_CLANG_BIN}/ld.lld"
  fi
  {
    printf '#!/usr/bin/env bash\n'
    # Do not skip -r: Linux 5.10 ThinLTO links vmlinux.o with ld.lld -r.
    printf 'exec %q "$@" --thinlto-jobs=%s --thinlto-cache-dir=%q --thinlto-cache-policy=cache_size_bytes=2g:cache_size_files=100000\n' \
      "${ld_lld_bin}" "${THINLTO_JOBS}" "${THINLTO_CACHE_DIR}"
  } > "${wrapper}"
  chmod +x "${wrapper}"
  # Pass LD on the make command line so Linux 5.10 Makefile does not override it under LLVM=1.
  # Do not set HOSTLD so host tools never receive --thinlto-* flags.
  make_args+=(LD="${wrapper}")
  export THINLTO_CACHE_DIR
  echo "ThinLTO jobs=${THINLTO_JOBS} ld=${ld_lld_bin} cache=${THINLTO_CACHE_DIR} via ${wrapper}" | tee -a "${RELEASE_DIR}/build.log"
fi

make_cmd=(make "${make_args[@]}" "${targets[@]}")
if [[ -x /usr/bin/time ]]; then
  make_cmd=(/usr/bin/time -v -o "${RELEASE_DIR}/build-time.txt" "${make_cmd[@]}")
fi
"${make_cmd[@]}" 2>&1 | tee -a "${RELEASE_DIR}/build.log"

thinlto_cache_files=0
thinlto_cache_bytes=0
if [[ "${LTO}" == "thin" ]]; then
  thinlto_cache_files="$(find "${THINLTO_CACHE_DIR}" -type f 2>/dev/null | wc -l | tr -d '[:space:]')"
  thinlto_cache_bytes="$(du -sb "${THINLTO_CACHE_DIR}" 2>/dev/null | awk '{print $1}' || true)"
  thinlto_cache_bytes="${thinlto_cache_bytes:-0}"
  {
    echo "thinlto_cache_files=${thinlto_cache_files}"
    echo "thinlto_cache_bytes=${thinlto_cache_bytes}"
  } > "${RELEASE_DIR}/thinlto-stats.env"
  if [[ "${thinlto_cache_bytes}" -eq 0 ]]; then
    echo "::warning::ThinLTO cache directory is empty after build: ${THINLTO_CACHE_DIR}"
  fi
fi

peak_rss_mb=""
if [[ -f "${RELEASE_DIR}/build-time.txt" ]]; then
  peak_rss_kb="$(sed -nE 's/^[[:space:]]*Maximum resident set size \(kbytes\):[[:space:]]*([0-9]+).*/\1/p' "${RELEASE_DIR}/build-time.txt" | head -n1 || true)"
  if [[ "${peak_rss_kb}" =~ ^[0-9]+$ ]]; then
    peak_rss_mb="$(( (peak_rss_kb + 512) / 1024 ))"
  fi
fi
{
  echo "jobs_used=${JOBS}"
  echo "peak_rss_mb=${peak_rss_mb}"
  echo "thinlto_cache_files=${thinlto_cache_files}"
  echo "thinlto_cache_bytes=${thinlto_cache_bytes}"
} > "${RELEASE_DIR}/build-metrics.env"

image_path="${OUT_DIR}/arch/${ARCH}/boot/Image"
if [[ ! -s "${image_path}" ]]; then
  echo "::error::Built Image not found at ${image_path}"
  exit 1
fi

image_size="$(stat -c%s "${image_path}")"
if [[ "${image_size}" -lt 5000000 ]]; then
  echo "::error::Built Image is unexpectedly small: ${image_size} bytes"
  exit 1
fi

if [[ "${ENABLE_SUSFS}" == "true" ]]; then
  echo "Probing built Image for SUSFS symbols/markers: ${image_path}" | tee -a "${RELEASE_DIR}/build.log"
  python3 "${script_dir}/marble.py" probe-image-susfs "${image_path}" 2>&1 | tee -a "${RELEASE_DIR}/build.log"
fi

if command -v file >/dev/null 2>&1; then
  file "${image_path}" | tee -a "${RELEASE_DIR}/build.log"
fi

cp "${image_path}" "${RELEASE_DIR}/Image"
for file in System.map vmlinux; do
  if [[ -s "${OUT_DIR}/${file}" ]]; then
    cp "${OUT_DIR}/${file}" "${RELEASE_DIR}/${file}"
  fi
done

if [[ "${BUILD_SCOPE}" == "full" ]]; then
  if find "${OUT_DIR}/arch/arm64/boot/dts" -name '*.dtb' -print -quit | grep -q .; then
    find "${OUT_DIR}/arch/arm64/boot/dts" -name '*.dtb' -print0 | tar --null -T - -czf "${RELEASE_DIR}/dtbs.tar.gz"
  fi
  if find "${OUT_DIR}" -name '*.ko' -print -quit | grep -q .; then
    find "${OUT_DIR}" -name '*.ko' -print0 | tar --null -T - -czf "${RELEASE_DIR}/modules.tar.gz"
  fi
fi

if [[ "${USE_CCACHE}" == "true" ]] && command -v ccache >/dev/null 2>&1; then
  ccache -s | tee "${RELEASE_DIR}/ccache-stats.txt" || true
  # Log verbose miss/direct-mode breakdown to stdout only (keep ccache-stats.txt format stable).
  ccache --show-stats -v 2>/dev/null || true
fi

popd >/dev/null
