#!/usr/bin/env python3
"""Create coordinated GitLab merge requests for a branch across the ZC projects."""

from __future__ import annotations

import argparse
import http.client
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

from pt_gitlab_api import (
    DEFAULT_URL,
    GitLabRedirectHandler,
    api_json,
    get_pages,
    token_details,
)


GROUP_PATHS = (
    "yangtze/zc/zc_d",
    "yangtze/zc/zc_f",
    "yangtze/zc/zc_p",
    "yangtze/zc/zc_r",
)
PROJECT_NAMESPACE_PATH = "yangtze/zc"
PROJECT_NAMES = ("scripts", "shared")
REQUEST_TIMEOUT = 30
QA_REVIEW_CHECKLIST = (
    "### QA Code Review Checklist\n\n"
    "- [ ] 1.1 Does the functionality works as expected?\n"
    "- [ ] 1.2 Can the logic further be optimized without changing logic?\n"
    "- [ ] 1.3 Is the implementation consistent with requirements (SWE.1)/ detailed design (SWE.3) ?\n"
    "- [ ] 1.4 There are no-compiler warnings from the updated implementation?\n"
    "- [ ] 1.5 Is the implementation readable and maintainable?\n"
    "- [ ] 1.6 Does the implementation is as per Coding Guidelines? "
    "(https://mercedes-benz.atlassian.net/wiki/x/2IAmXQ)\n"
    "- [ ] 1.7 Are all Static Code Analysis warnings fixed/justified?\n"
    "- [ ] 1.8 If the implementation differs from detailed design, is necessary update for SWE.3 Detail Design triggered ?\n"
    "- [ ] 1.9 Are all unit test review comments are resolved/justified ?\n"
    "- [ ] 2.0 Is the added functionality causing any problem in the existing SW ?\n\n"
    "If any of these QA checks are not fulfilled, please comment why and involve the QA team"
)


def resolve_token_details(args: argparse.Namespace) -> tuple[str, str]:
    if not args.token_env:
        token = os.environ.get("CICD_TOKEN")
        if token:
            return token, "PRIVATE-TOKEN"
    return token_details(args)


def project_name(project: dict) -> str:
    return str(
        project.get("path_with_namespace")
        or project.get("name")
        or project.get("id")
        or "<unknown project>"
    )


def project_api_id(project: dict) -> str:
    project_id = project.get("id")
    if project_id is None:
        raise RuntimeError(f"GitLab returned a project without an ID: {project_name(project)}")
    return urllib.parse.quote(str(project_id), safe="")


def is_manifest_project(project: dict) -> bool:
    return any(
        isinstance(value, str)
        and value.strip("/").rsplit("/", 1)[-1].casefold() == "manifests"
        for value in (
            project.get("name"),
            project.get("path"),
            project.get("path_with_namespace"),
        )
    )


def list_group_projects(
    base_url: str,
    token: str,
    auth_header: str,
    groups: tuple[str, ...] = GROUP_PATHS,
) -> list[dict]:
    projects_by_id: dict[str, dict] = {}
    for group_path in groups:
        encoded_group = urllib.parse.quote(group_path, safe="")
        projects = get_pages(
            base_url,
            token,
            auth_header,
            f"groups/{encoded_group}/projects",
            params={
                "include_subgroups": "true",
                "with_shared": "false",
            },
        )
        for project in projects:
            if is_manifest_project(project):
                continue
            project_id = project.get("id")
            if project_id is None:
                raise RuntimeError(
                    f"GitLab returned a project without an ID under {group_path}."
                )
            projects_by_id[str(project_id)] = project

    return sorted(projects_by_id.values(), key=lambda item: project_name(item).casefold())


def list_direct_projects(
    base_url: str,
    token: str,
    auth_header: str,
    namespace_path: str = PROJECT_NAMESPACE_PATH,
    project_names: tuple[str, ...] = PROJECT_NAMES,
) -> tuple[list[dict], list[str]]:
    encoded_namespace = urllib.parse.quote(namespace_path, safe="")
    projects = get_pages(
        base_url,
        token,
        auth_header,
        f"groups/{encoded_namespace}/projects",
        params={
            "include_subgroups": "false",
            "with_shared": "true",
        },
    )
    expected_names = {name.casefold(): name for name in project_names}
    projects_by_name: dict[str, dict] = {}
    for project in projects:
        name = project.get("name")
        if not isinstance(name, str) or name.casefold() not in expected_names:
            continue

        project_id = project.get("id")
        if project_id is None:
            raise RuntimeError(
                f"GitLab returned a project without an ID: {project_name(project)}"
            )
        key = name.casefold()
        existing = projects_by_name.get(key)
        if existing is not None and str(existing.get("id")) != str(project_id):
            raise RuntimeError(
                f"GitLab returned multiple projects named {expected_names[key]!r} "
                f"under {namespace_path}."
            )
        projects_by_name[key] = project

    missing = [
        name for name in project_names if name.casefold() not in projects_by_name
    ]
    direct_projects = sorted(
        projects_by_name.values(),
        key=lambda item: project_name(item).casefold(),
    )
    return direct_projects, missing


def list_configured_projects(
    base_url: str,
    token: str,
    auth_header: str,
    groups: tuple[str, ...] = GROUP_PATHS,
    namespace_path: str = PROJECT_NAMESPACE_PATH,
    project_names: tuple[str, ...] = PROJECT_NAMES,
) -> tuple[list[dict], list[str]]:
    projects_by_id: dict[str, dict] = {}
    projects = list_group_projects(base_url, token, auth_header, groups)
    direct_projects, missing = list_direct_projects(
        base_url,
        token,
        auth_header,
        namespace_path,
        project_names,
    )
    projects.extend(direct_projects)
    for project in projects:
        project_id = project.get("id")
        if project_id is None:
            raise RuntimeError(
                f"GitLab returned a project without an ID: {project_name(project)}"
            )
        projects_by_id[str(project_id)] = project

    configured_projects = sorted(
        projects_by_id.values(),
        key=lambda item: project_name(item).casefold(),
    )
    return configured_projects, missing


def branch_exists(
    base_url: str,
    token: str,
    auth_header: str,
    project: dict,
    branch: str,
) -> bool:
    branches = get_pages(
        base_url,
        token,
        auth_header,
        f"projects/{project_api_id(project)}/repository/branches",
        params={"search": branch},
    )
    return any(item.get("name") == branch for item in branches)


def project_has_changes(
    base_url: str,
    token: str,
    auth_header: str,
    project: dict,
    source_branch: str,
    target_branch: str,
) -> bool:
    comparison = api_json(
        base_url,
        token,
        auth_header,
        f"projects/{project_api_id(project)}/repository/compare",
        params={"from": target_branch, "to": source_branch},
    )
    if not isinstance(comparison, dict):
        raise RuntimeError(
            f"GitLab returned an invalid compare response for {project_name(project)}."
        )
    if comparison.get("compare_timeout"):
        raise RuntimeError(
            f"GitLab comparison timed out for {project_name(project)}; "
            "not creating an MR without a complete comparison."
        )
    if comparison.get("compare_same_ref"):
        return False

    commits = comparison.get("commits")
    diffs = comparison.get("diffs")
    if not isinstance(commits, list) or not isinstance(diffs, list):
        raise RuntimeError(
            f"GitLab returned an incomplete compare response for {project_name(project)}."
        )
    return bool(commits or diffs)


def _ticket_from_source_branch(source_branch: str) -> str:
    prefix, separator, ticket = source_branch.partition("/")
    if not separator or not prefix or not ticket or "/" in ticket:
        raise ValueError(
            "--source-branch must use the <prefix>/<ticket> format, "
            "for example multi_brop_b6/ZCSWUP-1296."
        )
    return ticket


def open_merge_requests(
    base_url: str,
    token: str,
    auth_header: str,
    project: dict,
    source_branch: str,
    target_branch: str,
) -> list[dict]:
    return get_pages(
        base_url,
        token,
        auth_header,
        f"projects/{project_api_id(project)}/merge_requests",
        params={
            "state": "opened",
            "source_branch": source_branch,
            "target_branch": target_branch,
        },
    )


def parse_user_values(value: str | None, option_name: str) -> list[str]:
    if value is None:
        return []

    users: list[str] = []
    seen: set[str] = set()
    for part in value.split(","):
        user = part.strip()
        if user.startswith("@"):
            user = user[1:]
        if not user:
            raise ValueError(f"{option_name} expects a username or numeric user ID.")
        key = user.casefold()
        if key not in seen:
            users.append(user)
            seen.add(key)
    return users


def resolve_user_ids(
    base_url: str,
    token: str,
    auth_header: str,
    value: str | None,
    option_name: str,
) -> list[int]:
    user_values = parse_user_values(value, option_name)
    resolved: list[int] = []
    seen: set[int] = set()
    for user_value in user_values:
        if user_value.isdecimal():
            user_id = int(user_value)
            if user_id < 1:
                raise ValueError(f"{option_name} user IDs must be positive.")
        else:
            users = get_pages(
                base_url,
                token,
                auth_header,
                "users",
                params={"username": user_value},
            )
            matches = [
                user
                for user in users
                if str(user.get("username", "")).casefold() == user_value.casefold()
            ]
            if len(matches) != 1:
                raise RuntimeError(
                    f"Could not resolve {option_name} username '{user_value}' "
                    "to exactly one GitLab user."
                )
            raw_id = matches[0].get("id")
            if raw_id is None:
                raise RuntimeError(
                    f"GitLab returned no user ID for {option_name} '{user_value}'."
                )
            try:
                user_id = int(raw_id)
            except (TypeError, ValueError) as error:
                raise RuntimeError(
                    f"GitLab returned an invalid user ID for {option_name} '{user_value}'."
                ) from error
            if user_id < 1:
                raise RuntimeError(
                    f"GitLab returned an invalid user ID for {option_name} '{user_value}'."
                )

        if user_id not in seen:
            resolved.append(user_id)
            seen.add(user_id)
    return resolved


def build_merge_request_payload(
    source_branch: str,
    target_branch: str,
    assigned_ids: list[int],
    reviewer_ids: list[int],
) -> dict[str, object]:
    ticket = _ticket_from_source_branch(source_branch)
    payload: dict[str, object] = {
        "source_branch": source_branch,
        "target_branch": target_branch,
        "title": f"Resolve {source_branch}",
        "description": f"{QA_REVIEW_CHECKLIST}\n\nCloses {ticket}",
    }
    if assigned_ids:
        payload["assignee_ids"] = assigned_ids
    if reviewer_ids:
        payload["reviewer_ids"] = reviewer_ids
    return payload


def build_merge_request_preview_url(
    project: dict,
    payload: dict[str, object],
) -> str:
    project_url = project.get("web_url")
    if not isinstance(project_url, str) or not project_url.startswith(
        ("https://", "http://")
    ):
        raise RuntimeError(
            f"GitLab returned no valid project URL for {project_name(project)}."
        )

    query_params: list[tuple[str, str]] = []
    for field in ("source_branch", "target_branch", "title"):
        value = payload.get(field)
        if not isinstance(value, str):
            raise RuntimeError(
                f"Cannot build the merge-request preview for {project_name(project)}: "
                f"missing {field}."
            )
        query_params.append((f"merge_request[{field}]", value))

    description = payload.get("description")
    source_branch = payload.get("source_branch")
    if not isinstance(description, str) or not isinstance(source_branch, str):
        raise RuntimeError(
            f"Cannot build the merge-request preview for {project_name(project)}: "
            "missing description or source_branch."
        )
    closing_directive = f"\n\nCloses {_ticket_from_source_branch(source_branch)}"
    if description.endswith(closing_directive):
        # The GitLab form adds its own closing directive to the preview.
        description = description[: -len(closing_directive)]
    query_params.append(("merge_request[description]", description))

    for field in ("assignee_ids", "reviewer_ids"):
        user_ids = payload.get(field, [])
        if not isinstance(user_ids, list) or any(
            not isinstance(user_id, int) or isinstance(user_id, bool)
            for user_id in user_ids
        ):
            raise RuntimeError(
                f"Cannot build the merge-request preview for {project_name(project)}: "
                f"invalid {field}."
            )
        query_params.extend(
            (f"merge_request[{field}][]", str(user_id)) for user_id in user_ids
        )

    query = urllib.parse.urlencode(query_params)
    return f"{project_url.rstrip('/')}/-/merge_requests/new?{query}"


def format_preview_link(url: str) -> str:
    terminal_program = os.environ.get("TERM_PROGRAM", "").casefold()
    terminal_type = os.environ.get("TERM", "").casefold()
    supports_osc8 = (
        sys.stdout.isatty()
        and terminal_type != "dumb"
        and (
            os.environ.get("WEZTERM_PANE")
            or os.environ.get("WT_SESSION")
            or terminal_program in {"wezterm", "mintty"}
            or terminal_type.startswith("mintty")
            or os.environ.get("MINTTY_VERSION")
            or os.environ.get("MINTTY_PID")
            or (
                os.environ.get("MSYSTEM")
                and terminal_type.startswith("xterm")
            )
        )
    )
    if not supports_osc8:
        return url
    return f"\x1b]8;;{url}\x1b\\Open MR form (Ctrl+click)\x1b]8;;\x1b\\"


def post_json(
    base_url: str,
    token: str,
    auth_header: str,
    path: str,
    payload: dict[str, object],
) -> dict:
    url = f"{base_url.rstrip('/')}/api/v4/{path.lstrip('/')}"
    request = urllib.request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers={
            auth_header: token,
            "Accept": "application/json",
            "Content-Type": "application/json",
            "User-Agent": "pt_gitlab_create_multi_mr/1.0",
        },
        method="POST",
    )
    opener = urllib.request.build_opener(GitLabRedirectHandler())
    try:
        with opener.open(request, timeout=REQUEST_TIMEOUT) as response:
            response_body = response.read()
    except urllib.error.HTTPError as error:
        try:
            details = error.read().decode("utf-8", errors="replace").strip()
        except OSError as read_error:
            details = f"Response body unavailable: {read_error}"
        message = f"GitLab API request failed ({error.code})"
        if details:
            message += f": {details}"
        raise RuntimeError(message) from error
    except (urllib.error.URLError, OSError, http.client.HTTPException) as error:
        reason = getattr(error, "reason", error)
        raise RuntimeError(f"Could not create the GitLab merge request: {reason}") from error

    try:
        result = json.loads(response_body.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise RuntimeError(
            "GitLab returned a non-JSON response while creating the merge request."
        ) from error
    if not isinstance(result, dict):
        raise RuntimeError(
            "GitLab returned an unexpected response while creating the merge request."
        )
    return result


def _run(args: argparse.Namespace) -> int:
    token, auth_header = resolve_token_details(args)
    assigned_ids = resolve_user_ids(
        args.url,
        token,
        auth_header,
        args.assigned,
        "--assigned",
    )
    reviewer_ids = resolve_user_ids(
        args.url,
        token,
        auth_header,
        args.reviewer,
        "--reviewer",
    )
    projects, missing_projects = list_configured_projects(
        args.url,
        token,
        auth_header,
    )
    if not projects and not missing_projects:
        raise RuntimeError(
            "No projects were found in the configured GitLab groups or namespace."
        )

    print(
        f"Found {len(projects)} accessible projects across {len(GROUP_PATHS)} groups "
        f"and {len(PROJECT_NAMES) - len(missing_projects)} of "
        f"{len(PROJECT_NAMES)} named projects; "
        f"scanning for {args.source_branch} -> {args.target_branch}."
    )

    created = 0
    planned = 0
    skipped = 0
    failed = len(missing_projects)
    for missing_project in missing_projects:
        print(
            f"ERROR   {missing_project}: not found under {PROJECT_NAMESPACE_PATH}; "
            "confirm it is a direct or shared project visible to the GitLab token.",
            file=sys.stderr,
        )

    for project in projects:
        name = project_name(project)
        try:
            if not branch_exists(
                args.url,
                token,
                auth_header,
                project,
                args.source_branch,
            ):
                print(f"SKIP    {name}: source branch not found")
                skipped += 1
                continue

            if not branch_exists(
                args.url,
                token,
                auth_header,
                project,
                args.target_branch,
            ):
                print(f"SKIP    {name}: target branch not found")
                skipped += 1
                continue

            existing = open_merge_requests(
                args.url,
                token,
                auth_header,
                project,
                args.source_branch,
                args.target_branch,
            )
            if existing:
                url = existing[0].get("web_url")
                suffix = f": {url}" if url else ""
                print(f"EXISTS  {name}: open MR already exists{suffix}")
                skipped += 1
                continue

            if not project_has_changes(
                args.url,
                token,
                auth_header,
                project,
                args.source_branch,
                args.target_branch,
            ):
                print(f"SKIP    {name}: no changes to merge")
                skipped += 1
                continue

            payload = build_merge_request_payload(
                args.source_branch,
                args.target_branch,
                assigned_ids,
                reviewer_ids,
            )
            if args.dry_run:
                preview_url = build_merge_request_preview_url(project, payload)
                print(
                    f"DRY-RUN-PREVIEW {name}: "
                    f"{format_preview_link(preview_url)}"
                )
                planned += 1
                continue

            merge_request = post_json(
                args.url,
                token,
                auth_header,
                f"projects/{project_api_id(project)}/merge_requests",
                payload,
            )
            url = merge_request.get("web_url")
            if not isinstance(url, str) or not url:
                raise RuntimeError(
                    "GitLab accepted the create request but returned no MR URL; "
                    "verify the project before retrying."
                )
            print(f"CREATED {name}: {url}")
            created += 1
        except (RuntimeError, ValueError) as error:
            print(f"ERROR   {name}: {error}", file=sys.stderr)
            failed += 1

    print(
        f"Summary: created={created}, would_create={planned}, "
        f"skipped={skipped}, failed={failed}"
    )
    return 1 if failed else 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Find a source branch across the ZC_D, ZC_F, ZC_P, and ZC_R "
            "GitLab groups plus the scripts and shared projects, "
            "then create one MR per project with changes."
        ),
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=(
            "Examples:\n"
            "  pt_gitlab_create_multi_mr --source-branch multi/ZCSWUP-1999 "
            "--target-branch main --dry-run\n"
            "  pt_gitlab_create_multi_mr --source-branch multi/ZCSWUP-1999 "
            "--target-branch release/11.2 --assigned alice "
            "--reviewer bob,carol\n\n"
            "CICD_TOKEN is used automatically when set; otherwise set GITLAB_TOKEN "
            "(with the api scope) or use --token-env. "
            "Assignees and reviewers accept GitLab usernames or numeric user IDs."
        ),
    )
    parser.add_argument(
        "--source-branch",
        required=True,
        help="Source branch in <prefix>/<ticket> format",
    )
    parser.add_argument(
        "--target-branch",
        required=True,
        help="Target branch for all created merge requests",
    )
    parser.add_argument(
        "--assigned",
        metavar="USER[,USER...]",
        help="Optional assignee username(s) or numeric user ID(s)",
    )
    parser.add_argument(
        "--reviewer",
        metavar="USER[,USER...]",
        help="Optional reviewer username(s) or numeric user ID(s)",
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
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help=(
            "Scan without creating MRs and print prefilled creation links "
            "for eligible projects"
        ),
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    if not args.source_branch.strip() or not args.target_branch.strip():
        parser.error("Branch names cannot be empty.")
    if args.source_branch != args.source_branch.strip():
        parser.error("--source-branch cannot start or end with whitespace.")
    if args.target_branch != args.target_branch.strip():
        parser.error("--target-branch cannot start or end with whitespace.")
    if args.source_branch == args.target_branch:
        parser.error("--source-branch and --target-branch must be different.")
    try:
        _ticket_from_source_branch(args.source_branch)
    except ValueError as error:
        parser.error(str(error))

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
