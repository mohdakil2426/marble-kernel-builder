"""CLI argument parser and entrypoint for Marble Kernel Builder."""

from __future__ import annotations

import argparse

from .build_summary import cmd_build_summary
from .matrix import (
    cmd_matrix,
    cmd_resolve_source,
    cmd_resolve_toolchain,
    cmd_validate_inputs,
)
from .matrix_summary import cmd_matrix_summary
from .metadata import cmd_check_docs, cmd_parse_manager_log, cmd_write_build_info
from .packaging import cmd_audit_zip, cmd_banner, cmd_package_name, cmd_prepare_release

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
