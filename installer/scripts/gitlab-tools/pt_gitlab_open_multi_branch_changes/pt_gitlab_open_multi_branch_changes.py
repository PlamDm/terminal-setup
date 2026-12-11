#!/usr/bin/env python3
"""Print terminal links to branch comparisons across the ZC projects."""

from __future__ import annotations

import argparse
import sys
import urllib.parse

from pt_gitlab_create_multi_mr.pt_gitlab_create_multi_mr import (
    DEFAULT_URL,
    branch_exists,
    list_group_projects,
    project_has_changes,
    project_name,
    resolve_token_details,
)


def build_compare_url(
    project: dict,
    source_branch: str,
    target_branch: str,
) -> str:
    project_url = project.get("web_url")
    name = project_name(project)

    if not isinstance(project_url, str) or not project_url:
        raise RuntimeError(f"GitLab returned no project URL for {name}.")

    parsed_url = urllib.parse.urlsplit(project_url)
    if parsed_url.scheme not in {"http", "https"} or not parsed_url.netloc:
        raise RuntimeError(f"GitLab returned an invalid project URL for {name}.")

    encoded_target = urllib.parse.quote(target_branch, safe="")
    encoded_source = urllib.parse.quote(source_branch, safe="")
    return (
        f"{project_url.rstrip('/')}/-/compare/"
        f"{encoded_target}...{encoded_source}"
    )


def format_terminal_link(url: str) -> str:
    if not sys.stdout.isatty():
        return url
    return f"\x1b]8;;{url}\x1b\\{url}\x1b]8;;\x1b\\"


def _run(args: argparse.Namespace) -> int:
    token, auth_header = resolve_token_details(args)
    projects = list_group_projects(args.url, token, auth_header)
    if not projects:
        raise RuntimeError("No projects were found in the configured ZC groups.")

    links = 0
    failed = 0
    for project in projects:
        name = project_name(project)
        try:
            if not branch_exists(
                args.url,
                token,
                auth_header,
                project,
                args.source,
            ):
                continue

            if not branch_exists(
                args.url,
                token,
                auth_header,
                project,
                args.target,
            ):
                continue

            if not project_has_changes(
                args.url,
                token,
                auth_header,
                project,
                args.source,
                args.target,
            ):
                continue

            comparison_url = build_compare_url(
                project,
                args.source,
                args.target,
            )
            print(f"{name}: {format_terminal_link(comparison_url)}")
            links += 1
        except (RuntimeError, ValueError) as error:
            print(f"ERROR   {name}: {error}", file=sys.stderr)
            failed += 1

    if not links and not failed:
        print(
            f"No changed projects found for {args.source} against {args.target}."
        )
    return 1 if failed else 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Print terminal links to compare changes from --source against "
            "--target across the ZC_D, ZC_F, ZC_P, and ZC_R groups."
        ),
        epilog=(
            "Example:\n"
            "  pt_gitlab_open_multi_branch_changes "
            "--source multi_brop_b6/ZCSWUP-1296 --target main\n\n"
            "CICD_TOKEN is used automatically when set; otherwise set "
            "GITLAB_TOKEN (with the api scope) or use --token-env."
        ),
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument(
        "--source",
        required=True,
        help="Source branch to find in each project",
    )
    parser.add_argument(
        "--target",
        required=True,
        help="Target branch to compare against",
    )
    parser.add_argument(
        "--url",
        default=DEFAULT_URL,
        help=f"GitLab base URL (default: {DEFAULT_URL})",
    )
    parser.add_argument(
        "--token-env",
        help="Override the environment variable used to read the GitLab API token",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    for option, branch in (("--source", args.source), ("--target", args.target)):
        if not branch.strip():
            parser.error(f"{option} cannot be empty.")
        if branch != branch.strip():
            parser.error(f"{option} cannot start or end with whitespace.")
    if args.source == args.target:
        parser.error("--source and --target must be different.")

    try:
        return _run(args)
    except KeyboardInterrupt:
        print("\nCancelled.", file=sys.stderr)
        return 130
    except (RuntimeError, ValueError) as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
