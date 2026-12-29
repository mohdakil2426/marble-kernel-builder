"""CLI argument parser and entrypoint for Marble Kernel Builder."""

from __future__ import annotations

import argparse

from .build_summary import cmd_build_summary
from .companions import (
    cmd_extract_apk_cert,
    cmd_fetch_companions,
    cmd_pin_finasu_cert,
)
from .matrix import (
    cmd_matrix,
    cmd_resolve_source,
    cmd_resolve_toolchain,
    cmd_validate_inputs,
)
from .matrix_summary import cmd_matrix_summary
from .metadata import (
    cmd_check_docs,
    cmd_parse_manager_log,
    cmd_validate_build_info,
    cmd_write_build_info,
)
from .packaging import cmd_audit_zip, cmd_banner, cmd_package_name, cmd_prepare_release
from .susfs_compat import (
    _parse_bool_arg,
    cmd_adapt_stat_vfs_statx,
    cmd_harden_finasu,
    cmd_harden_susfs_postpatch,
    cmd_list_untracked_rej,
    cmd_probe_image_susfs,
    cmd_verify_fragment,
)

# ── CLI wiring ───────────────────────────────────────────────────────────────


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Marble Kernel Builder unified CLI")
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("resolve-source").set_defaults(func=cmd_resolve_source)
    sub.add_parser("resolve-toolchain").set_defaults(func=cmd_resolve_toolchain)
    sub.add_parser("validate-inputs").set_defaults(func=cmd_validate_inputs)

    p_matrix = sub.add_parser("matrix")
    mode = p_matrix.add_mutually_exclusive_group()
    mode.add_argument("--print-seed", action="store_true")
    mode.add_argument("--print-fanout", action="store_true")
    p_matrix.set_defaults(func=cmd_matrix)

    sub.add_parser("parse-manager-log").set_defaults(func=cmd_parse_manager_log)

    p_pkg = sub.add_parser("package-name")
    p_pkg.add_argument("--print-family", action="store_true")
    p_pkg.set_defaults(func=cmd_package_name)

    sub.add_parser("banner").set_defaults(func=cmd_banner)
    sub.add_parser("audit-zip").set_defaults(func=cmd_audit_zip)
    sub.add_parser("write-build-info").set_defaults(func=cmd_write_build_info)

    p_val_bi = sub.add_parser("validate-build-info")
    p_val_bi.add_argument("path", nargs="?")
    p_val_bi.set_defaults(func=cmd_validate_build_info)

    p_cert = sub.add_parser("extract-apk-cert")
    p_cert.add_argument("apk")
    p_cert.add_argument("--json", action="store_true")
    p_cert.set_defaults(func=cmd_extract_apk_cert)

    p_pin = sub.add_parser("pin-finasu-cert")
    p_pin.add_argument("kbuild_path")
    p_pin.add_argument("--size", required=True)
    p_pin.add_argument("--hash", required=True)
    p_pin.set_defaults(func=cmd_pin_finasu_cert)

    p_fetch = sub.add_parser("fetch-companions")
    p_fetch.add_argument("--managers", required=True)
    p_fetch.add_argument("--has-susfs", required=True, type=_parse_bool_arg)
    p_fetch.add_argument("--out-dir", required=True)
    p_fetch.add_argument("--github-output", default="")
    p_fetch.set_defaults(func=cmd_fetch_companions)

    p_adapt = sub.add_parser("adapt-stat-vfs-statx")
    p_adapt.add_argument("stat_c")
    p_adapt.add_argument("patch_path")
    p_adapt.add_argument("out_patch")
    p_adapt.set_defaults(func=cmd_adapt_stat_vfs_statx)

    p_post = sub.add_parser("harden-susfs-postpatch")
    p_post.add_argument("kernel_dir")
    p_post.set_defaults(func=cmd_harden_susfs_postpatch)

    p_finasu = sub.add_parser("harden-finasu")
    p_finasu.add_argument("manager_dir")
    p_finasu.add_argument("--enable-susfs", required=True, type=_parse_bool_arg)
    p_finasu.set_defaults(func=cmd_harden_finasu)

    p_vfrag = sub.add_parser("verify-fragment")
    p_vfrag.add_argument("--config", required=True)
    p_vfrag.add_argument("--fragments", required=True, nargs="+")
    p_vfrag.add_argument("--kernel-dir", default="")
    p_vfrag.add_argument("--manager", default="")
    p_vfrag.add_argument("--enable-susfs", type=_parse_bool_arg, default=None)
    p_vfrag.add_argument("--out", default="")
    p_vfrag.set_defaults(func=cmd_verify_fragment)

    p_probe = sub.add_parser("probe-image-susfs")
    p_probe.add_argument("image_path")
    p_probe.set_defaults(func=cmd_probe_image_susfs)

    p_rej = sub.add_parser("list-untracked-rej")
    p_rej.add_argument("kernel_dir")
    p_rej.set_defaults(func=cmd_list_untracked_rej)

    sub.add_parser("build-summary").set_defaults(func=cmd_build_summary)
    sub.add_parser("matrix-summary").set_defaults(func=cmd_matrix_summary)
    sub.add_parser("prepare-release").set_defaults(func=cmd_prepare_release)
    sub.add_parser("check-docs").set_defaults(func=cmd_check_docs)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
