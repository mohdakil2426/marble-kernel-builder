"""SUSFS patch adaptation, post-patch hardening, FinaSU checks, config verification, and probes."""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
from pathlib import Path

from .common import die, emit_warning

RE_HUNK_HEADER = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)$")
RE_STATX_GUARD = re.compile(
    r"\terror = vfs_getattr\(&path, stat, request_mask, flags\);\n"
    r"((?:[ \t]*\n|\tif \(error\)\n\t\tgoto [A-Za-z0-9_]+;\n)+)"
    r"\tstat->mnt_id = real_mount\(path\.mnt\)->mnt_id;\n"
)
RE_FINASU_UNUSED_DECLS = re.compile(
    r"static int \(\*cap_capable_fn\)[^\n]*\n[^\n]*\n"
    r"static void \(\*audit_log_n_untrustedstring_fn\)[^\n]*\n"
    r"#if LINUX_VERSION_CODE >= KERNEL_VERSION\(6, 6, 0\)\n"
    r"static int \(\*security_validate_transition_fn\)[^\n]*\n"
    r"#else\n"
    r"static int \(\*security_validate_transition_fn\)[^\n]*\n[^\n]*\n"
    r"#endif\n"
)
RE_KALLSYMS_SUSFS_LOOP = re.compile(
    r"(?P<indent>[ \t]*)if\s*\(\s*ksu_susfs_symbol_hide\s*\)\s*(?:"
    r"for\s*\(\s*(?:const\s+char\s*\*\s*const\s*\*)?p\s*=\s*ksu_susfs_prefixes\s*;\s*\*p\s*;\s*p\+\+\s*\)\s*"
    r"if\s*\(\s*!strncmp\s*\(\s*name\s*,\s*\*p\s*,\s*strlen\s*\(\s*\*p\s*\)\s*\)\s*\)\s*"
    r"return\s+true\s*;"
    r"|"
    r"\{\s*(?:const\s+char\s*\*\s*const\s*\*p\s*;\s*)?"
    r"for\s*\(\s*(?:const\s+char\s*\*\s*const\s*\*)?p\s*=\s*ksu_susfs_prefixes\s*;\s*\*p\s*;\s*p\+\+\s*\)\s*(?:"
    r"if\s*\(\s*!strncmp\s*\(\s*name\s*,\s*\*p\s*,\s*strlen\s*\(\s*\*p\s*\)\s*\)\s*\)\s*"
    r"return\s+true\s*;"
    r"|"
    r"\{\s*if\s*\(\s*!strncmp\s*\(\s*name\s*,\s*\*p\s*,\s*strlen\s*\(\s*\*p\s*\)\s*\)\s*\)\s*"
    r"return\s+true\s*;\s*\}"
    r")\s*\}"
    r")"
)
RE_CONFIG_SET = re.compile(r"^(CONFIG_[A-Za-z0-9_]+)=(.*)$")
RE_CONFIG_UNSET = re.compile(r"^# (CONFIG_[A-Za-z0-9_]+) is not set$")
RE_NOCHECK = re.compile(r"#\s*nocheck\b", re.IGNORECASE)

PATH_HIDE_GUARD = "#if defined(__aarch64__)\n"
PATH_HIDE_DISABLED = "#if 0 /* Standalone FinaSU Path Hide disabled */\n"
PATH_HIDE_MARKERS = (
    "cmd->supported = 0;",
    "return -EOPNOTSUPP;",
    "ksu_path_hide_init(",
    "ksu_path_hide_exit(",
)


def _parse_bool_arg(raw: str) -> bool:
    norm = raw.strip().lower()
    if norm in ("true", "1", "yes"):
        return True
    if norm in ("false", "0", "no"):
        return False
    raise argparse.ArgumentTypeError(f"expected true or false, got {raw!r}")


# ── adapt-stat-vfs-statx ─────────────────────────────────────────────────────


def adapt_stat_vfs_statx(stat_c: Path, patch_path: Path, out_patch: Path) -> str:
    """Adapt fs/stat.c vfs_statx() hunk to include any vfs_getattr error goto guard."""
    if not Path(stat_c).is_file():
        return "skip-kernel"
    stat_text = Path(stat_c).read_text(encoding="utf-8", errors="surrogateescape")
    m_src = RE_STATX_GUARD.search(stat_text)
    if not m_src or "if (error)" not in m_src.group(1):
        return "skip-kernel"

    ctx_lines = [" " + ln for ln in m_src.group(1).splitlines()]
    raw_patch = Path(patch_path).read_text(encoding="utf-8", errors="surrogateescape")
    trailing_nl = "\n" if raw_patch.endswith("\n") else ""
    lines = raw_patch.splitlines()

    saw_stat_section = False
    already_fixed = False
    matches: list[tuple[int, int, int, int, str, list[str]]] = []

    cur_file = ""
    i = 0
    while i < len(lines):
        line = lines[i]
        if line.startswith("diff --git "):
            cur_file = ""
            if line == "diff --git a/fs/stat.c b/fs/stat.c":
                cur_file = "fs/stat.c"
                saw_stat_section = True
            i += 1
            continue
        if line.startswith("+++ b/"):
            target = line[6:].split("\t", 1)[0].strip()
            cur_file = target
            if target == "fs/stat.c":
                saw_stat_section = True
            i += 1
            continue

        if line.startswith("@@"):
            if cur_file == "fs/stat.c":
                hm = RE_HUNK_HEADER.match(line)
                if not hm:
                    raise ValueError(f"Malformed unified diff hunk header in fs/stat.c section: {line!r}")
                j = i + 1
                while j < len(lines) and not lines[j].startswith(("@@", "diff --git ")):
                    j += 1
                body = lines[i + 1 : j]
                getattr_idx = next(
                    (
                        k
                        for k, ln in enumerate(body)
                        if ln == " \terror = vfs_getattr(&path, stat, request_mask, flags);"
                    ),
                    None,
                )
                mnt_idx = next(
                    (
                        k
                        for k, ln in enumerate(body)
                        if ln == " \tstat->mnt_id = real_mount(path.mnt)->mnt_id;"
                    ),
                    None,
                )
                if getattr_idx is not None and mnt_idx is not None and getattr_idx < mnt_idx:
                    between = body[getattr_idx + 1 : mnt_idx]
                    if any(ln.startswith(" ") and "if (error)" in ln for ln in between):
                        already_fixed = True
                    else:
                        matches.append((i, j, getattr_idx, mnt_idx, line, body))
                i = j
                continue
        i += 1

    if not saw_stat_section:
        return "skip-no-section"
    if already_fixed and not matches:
        return "skip-upstream-fixed"
    if len(matches) != 1:
        return "skip-pattern-mismatch"

    hdr_idx, end_idx, getattr_idx, mnt_idx, hdr_line, body = matches[0]
    hm = RE_HUNK_HEADER.match(hdr_line)
    if not hm:
        raise ValueError(f"Malformed unified diff hunk header: {hdr_line!r}")

    k = getattr_idx + 1
    while k < mnt_idx and body[k].startswith(" ") and body[k][1:].strip() == "":
        k += 1
    removed_blank = k - (getattr_idx + 1)
    delta = len(ctx_lines) - removed_blank

    old_start = hm.group(1)
    old_len = int(hm.group(2)) if hm.group(2) is not None else 1
    new_start = hm.group(3)
    new_len = int(hm.group(4)) if hm.group(4) is not None else 1
    tail = hm.group(5)

    new_hdr = f"@@ -{old_start},{old_len + delta} +{new_start},{new_len + delta} @@{tail}"
    new_body = body[: getattr_idx + 1] + ctx_lines + body[k:]
    updated_lines = lines[:hdr_idx] + [new_hdr, *new_body] + lines[end_idx:]

    out_file = Path(out_patch)
    if out_file.parent and str(out_file.parent) != ".":
        out_file.parent.mkdir(parents=True, exist_ok=True)
    out_file.write_text("\n".join(updated_lines) + trailing_nl, encoding="utf-8", newline="\n")
    return "adapted"


def cmd_adapt_stat_vfs_statx(args: argparse.Namespace) -> int:
    try:
        status = adapt_stat_vfs_statx(Path(args.stat_c), Path(args.patch_path), Path(args.out_patch))
    except (OSError, ValueError) as exc:
        die(f"adapt-stat-vfs-statx failed: {exc}")
    print(status)
    return 0


# ── harden-susfs-postpatch ───────────────────────────────────────────────────


def _fix_selinux_sandbox_uid(kernel_dir: Path) -> list[str]:
    logs: list[str] = []
    for rel in ("security/selinux/hooks.c", "security/selinux/selinuxfs.c"):
        target = kernel_dir / rel
        if not target.is_file():
            logs.append(f"{rel}: not present, skip sandbox UID narrowing")
            continue
        text = target.read_text(encoding="utf-8", errors="surrogateescape")
        if "current_uid().val < 90000" in text:
            logs.append(f"{rel}: SELinux hook already excludes sandbox UID (< 90000), skip")
            continue
        count = text.count("current_uid().val >= 10000")
        if count > 0:
            text = text.replace(
                "current_uid().val >= 10000",
                "current_uid().val >= 10000 && current_uid().val < 90000",
            )
            target.write_text(text, encoding="utf-8", newline="\n")
            logs.append(f"{rel}: narrowed SELinux hook UID range (< 90000) in {count} location(s)")
        else:
            logs.append(f"{rel}: no 'current_uid().val >= 10000' gate found, skip")

        if "ksu_selinux_hide_running" in text and "current_uid().val < 90000" not in text:
            raise RuntimeError(
                f"{rel}: contains ksu_selinux_hide_running gate without sandbox UID (< 90000) narrowing"
            )
    return logs


def _fix_kallsyms_susfs_prefixes(kernel_dir: Path) -> str:
    path = kernel_dir / "scripts/kallsyms.c"
    if not path.is_file():
        return "scripts/kallsyms.c: not present, skip"
    src = path.read_text(encoding="utf-8", errors="surrogateescape")
    if "ksu_susfs_prefixes" not in src:
        return "scripts/kallsyms.c: ksu_susfs_prefixes not present, skip"

    start = src.find("static bool is_ignored_symbol(")
    if start < 0:
        raise RuntimeError("scripts/kallsyms.c: is_ignored_symbol() not found")
    end = src.find("\n}\n", start)
    if end < 0:
        raise RuntimeError("scripts/kallsyms.c: end of is_ignored_symbol() not found")

    body = src[start:end]
    if "(*p)[len - 1] == '_'" in body:
        return "scripts/kallsyms.c: SUSFS symbol hide boundary fix already applied, skip"

    m = RE_KALLSYMS_SUSFS_LOOP.search(body)
    if not m:
        has_any_p = bool(re.search(r"\bchar\s*\*\s*(?:const\s+)?\*p\b", body))
        if not has_any_p and "for (p = ksu_susfs_prefixes" in body:
            raise RuntimeError("scripts/kallsyms.c: is_ignored_symbol() lacks 'p' and loop layout drifted")
        return "scripts/kallsyms.c: ksu_susfs_symbol_hide loop layout already updated, skip"

    has_outer_p = bool(re.search(r"\bchar\s*\*\s*(?:const\s+)?\*p\s*;", body[: m.start()]))
    ind = m.group("indent")
    decl = "" if has_outer_p else f"{ind}\tconst char * const *p;\n"
    replacement = (
        f"{ind}if (ksu_susfs_symbol_hide) {{\n"
        f"{decl}"
        f"{ind}\tfor (p = ksu_susfs_prefixes; *p; p++) {{\n"
        f"{ind}\t\tsize_t len = strlen(*p);\n"
        f"{ind}\t\tif (len > 0 && !strncmp(name, *p, len) &&\n"
        f"{ind}\t\t    ((*p)[len - 1] == '_' || name[len] == '\\0' ||\n"
        f"{ind}\t\t     name[len] == '.' || name[len] == '$'))\n"
        f"{ind}\t\t\treturn true;\n"
        f"{ind}\t}}\n"
        f"{ind}}}"
    )

    new_src = src[:start] + body[: m.start()] + replacement + body[m.end() :] + src[end:]
    path.write_text(new_src, encoding="utf-8", newline="\n")
    mode = "reused outer p" if has_outer_p else "declared inner p"
    return f"scripts/kallsyms.c: fixed SUSFS symbol hide loop ({mode}, boundary matching)"


def _fix_susfs_statfs_decl(kernel_dir: Path) -> str:
    statfs_c = kernel_dir / "fs/statfs.c"
    susfs_def_h = kernel_dir / "include/linux/susfs_def.h"
    if not statfs_c.is_file() or not susfs_def_h.is_file():
        return "include/linux/susfs_def.h: statfs.c or susfs_def.h not present, skip"
    statfs_text = statfs_c.read_text(encoding="utf-8", errors="surrogateescape")
    if "susfs_sus_kstat_spoof_vfs_statfs(" not in statfs_text:
        return "include/linux/susfs_def.h: susfs_sus_kstat_spoof_vfs_statfs not referenced, skip"

    def_text = susfs_def_h.read_text(encoding="utf-8", errors="surrogateescape")
    if "susfs_sus_kstat_spoof_vfs_statfs(" in def_text:
        return "include/linux/susfs_def.h: forward decl already present, skip"

    guard_pat = re.compile(r"^#endif\b.*KSU_SUSFS_DEF_H.*$", re.M)
    m = guard_pat.search(def_text)
    if not m:
        emit_warning("include/linux/susfs_def.h: KSU_SUSFS_DEF_H guard #endif not found; skipping decl insert")
        return "include/linux/susfs_def.h: guard #endif not found, skip"

    insertion = (
        "struct inode;\n"
        "struct kstatfs;\n"
        "extern int susfs_sus_kstat_spoof_vfs_statfs(struct inode *inode, struct kstatfs *buf, bool *is_fuse);\n"
    )
    new_text = def_text[: m.start()] + insertion + def_text[m.start() :]
    susfs_def_h.write_text(new_text, encoding="utf-8", newline="\n")
    return "include/linux/susfs_def.h: added forward decl for susfs_sus_kstat_spoof_vfs_statfs"


def _fix_sys_read_arity(kernel_dir: Path) -> str:
    three_arg_impl = "void ksu_handle_sys_read(unsigned int fd, char __user **buf_ptr, size_t *count_ptr)"
    manager_candidates = ("KernelSU", "KernelSU-Next", "SukiSU-Nova", "BakaSU", "FinaSU")
    has_three_arg_driver = False
    for name in manager_candidates:
        ksud = kernel_dir / name / "kernel/runtime/ksud_integration.c"
        if ksud.is_file():
            if three_arg_impl in ksud.read_text(encoding="utf-8", errors="surrogateescape"):
                has_three_arg_driver = True
                break
    if not has_three_arg_driver:
        return "fs/read_write.c: no 3-arg ksu_handle_sys_read driver found, skip"

    read_write = kernel_dir / "fs/read_write.c"
    if not read_write.is_file():
        return "fs/read_write.c: not present, skip ksu_handle_sys_read arity check"

    text = read_write.read_text(encoding="utf-8", errors="surrogateescape")
    old_decl = "void ksu_handle_sys_read(unsigned int fd);"
    new_decl = f"{three_arg_impl};"
    old_call = "ksu_handle_sys_read(fd);"
    new_call = "ksu_handle_sys_read(fd, NULL, NULL);"

    decl_cnt = text.count(old_decl)
    call_cnt = text.count(old_call)
    if decl_cnt == 0 and call_cnt == 0:
        return "fs/read_write.c: ksu_handle_sys_read already aligned or absent, skip"
    if decl_cnt == 1 and call_cnt == 1:
        text = text.replace(old_decl, new_decl, 1).replace(old_call, new_call, 1)
        read_write.write_text(text, encoding="utf-8", newline="\n")
        return "fs/read_write.c: aligned ksu_handle_sys_read declaration and call to 3 arguments"

    emit_warning(
        f"fs/read_write.c: unexpected ksu_handle_sys_read arity shape (decl={decl_cnt}, call={call_cnt}); skipping"
    )
    return "fs/read_write.c: unexpected ksu_handle_sys_read shape, skip"


def harden_susfs_postpatch(kernel_dir: Path) -> list[str]:
    root = Path(kernel_dir)
    if not root.is_dir():
        raise RuntimeError(f"Kernel directory not found: {root}")
    logs: list[str] = []
    logs.extend(_fix_selinux_sandbox_uid(root))
    logs.append(_fix_kallsyms_susfs_prefixes(root))
    logs.append(_fix_susfs_statfs_decl(root))
    logs.append(_fix_sys_read_arity(root))
    return logs


def cmd_harden_susfs_postpatch(args: argparse.Namespace) -> int:
    try:
        logs = harden_susfs_postpatch(Path(args.kernel_dir))
    except (OSError, RuntimeError) as exc:
        die(str(exc))
    for line in logs:
        print(line)
    return 0


# ── harden-finasu ────────────────────────────────────────────────────────────


def _resolve_finasu_kernel_dir(manager_dir: Path) -> Path:
    if (manager_dir / "kernel").is_dir():
        return manager_dir / "kernel"
    if (manager_dir / "Kconfig").is_file():
        return manager_dir
    return manager_dir / "kernel"


def _verify_finasu_native_susfs(ksu_kernel: Path) -> str:
    susfs_c = ksu_kernel / "extension/susfs.c"
    kconfig = ksu_kernel / "Kconfig"
    init_c = ksu_kernel / "core/init.c"

    missing: list[str] = []
    if not susfs_c.is_file():
        missing.append(f"missing {susfs_c}")
    if not kconfig.is_file():
        missing.append(f"missing {kconfig}")
    elif not re.search(r"^config KSU_SUSFS\s*$", kconfig.read_text(encoding="utf-8", errors="replace"), re.M):
        missing.append(f"missing 'config KSU_SUSFS' in {kconfig}")
    if not init_c.is_file():
        missing.append(f"missing {init_c}")
    elif "susfs_init();" not in init_c.read_text(encoding="utf-8", errors="replace"):
        missing.append(f"missing 'susfs_init();' call in {init_c}")

    if missing:
        raise RuntimeError(f"FinaSU native SUSFS structure check failed: {'; '.join(missing)}")
    return "FinaSU: native SUSFS structure verified"


def _harden_finasu_selinux_hide(selinux_hide_c: Path) -> list[str]:
    if not selinux_hide_c.is_file():
        return ["selinux_hide.c: not present, skip"]

    logs: list[str] = []
    text = selinux_hide_c.read_text(encoding="utf-8", errors="surrogateescape")
    changed = False

    if "cap_capable_fn" in text:
        if "#ifndef CONFIG_KSU_SUSFS\nstatic int (*cap_capable_fn)" in text:
            logs.append("selinux_hide.c: unused fn-pointer declarations already guarded, skip")
        else:
            m = RE_FINASU_UNUSED_DECLS.search(text)
            if m:
                text = (
                    text[: m.start()]
                    + "#ifndef CONFIG_KSU_SUSFS\n"
                    + m.group(0)
                    + "#endif\n"
                    + text[m.end() :]
                )
                changed = True
                logs.append(
                    "selinux_hide.c: wrapped cap_capable/audit_log/security_validate_transition in #ifndef CONFIG_KSU_SUSFS"
                )
            else:
                emit_warning(
                    "selinux_hide.c: cap_capable_fn found in unexpected layout; skipping #ifndef CONFIG_KSU_SUSFS wrap"
                )
                logs.append("selinux_hide.c: unexpected fn-pointer declaration layout, skip")

    # Fix bare function-pointer checks (`if (fn)` -> `if (fn != NULL)`) for clang -Werror.
    fn_ptrs: set[str] = set(re.findall(r"\bstatic\s+[^;\n]*\(\s*\*\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)\s*\(", text))
    for known in ("security_dump_masked_av_fn", "context_struct_compute_av_fn"):
        if re.search(rf"\(\s*\*\s*{known}\s*\)", text):
            fn_ptrs.add(known)

    ptr_fixes = 0
    for fn in sorted(fn_ptrs):
        pat_pos = re.compile(rf"\bif\s*\(\s*{re.escape(fn)}\s*\)")
        pat_neg = re.compile(rf"\bif\s*\(\s*!\s*{re.escape(fn)}\s*\)")
        text, n_pos = pat_pos.subn(f"if ({fn} != NULL)", text)
        text, n_neg = pat_neg.subn(f"if ({fn} == NULL)", text)
        ptr_fixes += n_pos + n_neg

    # Fix bare weak extern function checks (`if (sym)` -> `if (&sym != NULL)`).
    weak_syms: set[str] = set()
    weak_syms.update(re.findall(r"\bextern\b[^;\n]*\b__weak\b[^;(\n]*\b([A-Za-z_][A-Za-z0-9_]*)\s*\(", text))
    weak_syms.update(
        re.findall(r"__attribute__\s*\(\(\s*weak\s*\)\)[^;(\n]*\b([A-Za-z_][A-Za-z0-9_]*)\s*\(", text)
    )
    weak_fixes = 0
    for sym in sorted(weak_syms):
        if sym in fn_ptrs:
            continue
        pat_pos = re.compile(rf"\bif\s*\(\s*{re.escape(sym)}\s*\)")
        pat_neg = re.compile(rf"\bif\s*\(\s*!\s*{re.escape(sym)}\s*\)")
        text, n_pos = pat_pos.subn(f"if (&{sym} != NULL)", text)
        text, n_neg = pat_neg.subn(f"if (&{sym} == NULL)", text)
        weak_fixes += n_pos + n_neg

    if ptr_fixes or weak_fixes:
        changed = True
        logs.append(f"selinux_hide.c: normalized {ptr_fixes} fn-ptr and {weak_fixes} weak-sym NULL check(s)")
    else:
        logs.append("selinux_hide.c: no bare fn-ptr/weak-sym checks found, skip")

    if changed:
        selinux_hide_c.write_text(text, encoding="utf-8", newline="\n")
    return logs


def _disable_finasu_path_hide(path_hide_c: Path) -> str:
    if not path_hide_c.is_file():
        return "path_hide.c: not present, skip"
    text = path_hide_c.read_text(encoding="utf-8", errors="surrogateescape")
    if PATH_HIDE_DISABLED in text:
        return "path_hide.c: standalone Path Hide already disabled, skip"

    fallback = text.partition(PATH_HIDE_GUARD)[2].rpartition("\n#else\n")[2]
    if text.count(PATH_HIDE_GUARD) != 1 or not all(marker in fallback for marker in PATH_HIDE_MARKERS):
        emit_warning("Unexpected FinaSU path_hide.c fallback layout; skipping standalone Path Hide disable")
        return "path_hide.c: unexpected fallback layout, skip"

    path_hide_c.write_text(
        text.replace(PATH_HIDE_GUARD, PATH_HIDE_DISABLED, 1),
        encoding="utf-8",
        newline="\n",
    )
    return "path_hide.c: disabled standalone FinaSU Path Hide"


def harden_finasu(manager_dir: Path, *, enable_susfs: bool) -> list[str]:
    ksu_kernel = _resolve_finasu_kernel_dir(Path(manager_dir))
    logs: list[str] = []
    if enable_susfs:
        logs.append(_verify_finasu_native_susfs(ksu_kernel))
    logs.extend(_harden_finasu_selinux_hide(ksu_kernel / "feature/selinux_hide.c"))
    if enable_susfs:
        logs.append(_disable_finasu_path_hide(ksu_kernel / "feature/path_hide.c"))
    return logs


def cmd_harden_finasu(args: argparse.Namespace) -> int:
    try:
        logs = harden_finasu(Path(args.manager_dir), enable_susfs=args.enable_susfs)
    except (OSError, RuntimeError) as exc:
        die(str(exc))
    for line in logs:
        print(line)
    return 0


# ── verify-fragment ──────────────────────────────────────────────────────────


def _parse_config_lines(path: Path, *, honor_nocheck: bool) -> tuple[dict[str, str], list[str]]:
    values: dict[str, str] = {}
    nocheck: list[str] = []
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.strip()
        if not line:
            continue
        is_nocheck = bool(RE_NOCHECK.search(line))
        clean = RE_NOCHECK.sub("", line).strip() if honor_nocheck else line
        m_set = RE_CONFIG_SET.match(clean)
        if m_set:
            sym, val = m_set.group(1), m_set.group(2).strip()
            if honor_nocheck and is_nocheck:
                nocheck.append(sym)
                values.pop(sym, None)
            else:
                values[sym] = val
            continue
        m_unset = RE_CONFIG_UNSET.match(clean)
        if m_unset:
            sym = m_unset.group(1)
            if honor_nocheck and is_nocheck:
                nocheck.append(sym)
                values.pop(sym, None)
            else:
                values[sym] = "n"
    return values, nocheck


def _resolve_fragment_paths(raw_items: list[str], kernel_dir: Path | None) -> list[tuple[str, Path | None]]:
    tokens: list[str] = []
    for item in raw_items:
        for tok in re.split(r"[\s,]+", item.strip()):
            if tok:
                tokens.append(tok)

    resolved: list[tuple[str, Path | None]] = []
    for tok in tokens:
        p = Path(tok)
        if p.is_file():
            resolved.append((tok, p))
            continue
        found: Path | None = None
        if kernel_dir is not None and not p.is_absolute():
            for base in (kernel_dir / "arch/arm64/configs", kernel_dir):
                cand = base / p
                if cand.is_file():
                    found = cand
                    break
        resolved.append((tok, found))
    return resolved


def cmd_verify_fragment(args: argparse.Namespace) -> int:
    config_path = Path(args.config)
    kernel_dir = Path(args.kernel_dir) if args.kernel_dir else None

    if not config_path.is_file():
        emit_warning(f"verify-fragment: .config not found at {config_path}")
        report = f"# Config Fragment Verification\n\nConfig file not found: `{config_path}`\n"
        if args.out:
            out_path = Path(args.out)
            out_path.parent.mkdir(parents=True, exist_ok=True)
            out_path.write_text(report, encoding="utf-8", newline="\n")
        return 0

    actual, _ = _parse_config_lines(config_path, honor_nocheck=False)
    resolved_frags = _resolve_fragment_paths(args.fragments, kernel_dir)

    expected: dict[str, tuple[str, str]] = {}
    nocheck_syms: list[str] = []
    missing_frags: list[str] = []

    for label, fpath in resolved_frags:
        if fpath is None:
            emit_warning(f"verify-fragment: fragment not found: {label}")
            missing_frags.append(label)
            continue
        parsed, skipped = _parse_config_lines(fpath, honor_nocheck=True)
        for sym in skipped:
            expected.pop(sym, None)
            if sym not in nocheck_syms:
                nocheck_syms.append(sym)
        for sym, val in parsed.items():
            expected[sym] = (val, label)

    drifted: list[tuple[str, str, str, str]] = []
    matched = 0
    for sym in sorted(expected):
        exp_val, source = expected[sym]
        act_val = actual.get(sym, "n")
        if act_val == exp_val:
            matched += 1
        else:
            drifted.append((sym, exp_val, act_val, source))

    for sym, exp_val, act_val, source in drifted[:20]:
        emit_warning(f"Config drift in {source}: {sym} expected={exp_val} actual={act_val}")
    if len(drifted) > 20:
        emit_warning(f"Config drift: {len(drifted) - 20} additional drifted symbol(s) omitted from warnings")

    lines = [
        "# Config Fragment Verification",
        "",
        f"- **Config**: `{config_path}`",
        f"- **Checked**: {len(expected)}",
        f"- **Matched**: {matched}",
        f"- **Drifted**: {len(drifted)}",
    ]
    if args.manager:
        lines.append(f"- **Manager**: `{args.manager}`")
    if args.enable_susfs is not None:
        lines.append(f"- **SUSFS**: `{'true' if args.enable_susfs else 'false'}`")
    if nocheck_syms:
        lines.append(f"- **Skipped (`# nocheck`)**: {len(nocheck_syms)}")
    if missing_frags:
        lines.extend(["", "## Missing fragments", ""])
        for label in missing_frags:
            lines.append(f"- `{label}`")
    if drifted:
        lines.extend(
            [
                "",
                "## Drifted symbols",
                "",
                "| Symbol | Expected | Actual | Fragment |",
                "|:---|:---|:---|:---|",
            ]
        )
        for sym, exp_val, act_val, source in drifted:
            lines.append(f"| `{sym}` | `{exp_val}` | `{act_val}` | `{source}` |")

    report = "\n".join(lines) + "\n"
    if args.out:
        out_path = Path(args.out)
        if out_path.parent and str(out_path.parent) != ".":
            out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(report, encoding="utf-8", newline="\n")

    print(f"verify-fragment: checked={len(expected)} matched={matched} drifted={len(drifted)}")
    return 0


# ── probe-image-susfs ────────────────────────────────────────────────────────


def probe_image_susfs(image_path: Path) -> int:
    """Count case-insensitive occurrences of b'susfs' in a binary kernel image."""
    needle = b"susfs"
    overlap = len(needle) - 1
    count = 0
    tail = b""
    with Path(image_path).open("rb") as fh:
        while True:
            chunk = fh.read(1024 * 1024)
            is_eof = not chunk
            buf = tail + chunk.lower()
            pos = 0
            limit = len(buf) if is_eof else len(buf) - overlap
            while True:
                idx = buf.find(needle, pos)
                if idx == -1 or idx >= limit:
                    break
                count += 1
                pos = idx + len(needle)
            if is_eof:
                break
            tail = buf[max(pos, limit) :]
    return count


def cmd_probe_image_susfs(args: argparse.Namespace) -> int:
    image_path = Path(args.image_path)
    if not image_path.is_file():
        die(f"Image file not found: {image_path}")
    count = probe_image_susfs(image_path)
    print(count)
    return 0 if count > 0 else 1


# ── list-untracked-rej ───────────────────────────────────────────────────────


def list_untracked_rej(kernel_dir: Path) -> list[str]:
    """Return sorted relative .rej paths excluding unmodified git-tracked upstream .rej files."""
    root = Path(kernel_dir)
    if not root.is_dir():
        raise RuntimeError(f"Kernel directory not found: {root}")

    all_rej: list[str] = []
    for dirpath, dirnames, filenames in os.walk(root):
        if ".git" in dirnames:
            dirnames.remove(".git")
        dirnames.sort()
        cur = Path(dirpath)
        for name in filenames:
            if name.endswith(".rej"):
                all_rej.append((cur / name).relative_to(root).as_posix())
    all_rej.sort()

    upstream_rej: set[str] = set()
    if (root / ".git").exists() and shutil.which("git"):
        try:
            ls_proc = subprocess.run(
                ["git", "-C", str(root), "ls-files", "--", "*.rej"],
                capture_output=True,
                text=True,
                check=False,
            )
            if ls_proc.returncode == 0:
                for rel in ls_proc.stdout.splitlines():
                    rel = rel.strip()
                    if not rel:
                        continue
                    diff_proc = subprocess.run(
                        ["git", "-C", str(root), "diff", "--quiet", "--", rel],
                        capture_output=True,
                        check=False,
                    )
                    if diff_proc.returncode == 0:
                        upstream_rej.add(Path(rel).as_posix())
        except OSError:
            pass

    return [rel for rel in all_rej if rel not in upstream_rej]


def cmd_list_untracked_rej(args: argparse.Namespace) -> int:
    try:
        untracked = list_untracked_rej(Path(args.kernel_dir))
    except (OSError, RuntimeError) as exc:
        die(str(exc))
    for rel in untracked:
        print(rel)
    return 0
