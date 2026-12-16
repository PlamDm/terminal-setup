#!/usr/bin/env python3
"""Add reviewer(s) to open MRs matching a source branch across the ZC projects."""

from __future__ import annotations

import argparse
import json
import sys

from pt_gitlab_api import DEFAULT_URL, api_request, get_pages
from pt_gitlab_create_multi_mr import (
    GROUP_PATHS,
    PROJECT_NAMES,
    PROJECT_NAMESPACE_PATH,
    list_configured_projects,
    parse_user_values,
    resolve_token_details,
    resolve_user_ids,
)
from pt_gitlab_create_multi_mr.pt_gitlab_create_multi_mr import (
    project_api_id,
    project_name,
)


def list_open_merge_requests(
    base_url: str,
    token: str,
    auth_header: str,
    project: dict,
    source_branch: str,
) -> list[dict]:
    merge_requests = get_pages(
        base_url,
        token,
        auth_header,
        f"projects/{project_api_id(project)}/merge_requests",
        params={
            "scope": "all",
            "state": "opened",
            "source_branch": source_branch,
        },
    )
    return [
        merge_request
        for merge_request in merge_requests
        if merge_request.get("state") == "opened"
        and merge_request.get("source_branch") == source_branch
    ]


def reviewer_ids_from_merge_request(merge_request: dict) -> list[int]:
    if "reviewers" in merge_request:
        raw_reviewers = merge_request["reviewers"]
    elif "reviewer_ids" in merge_request:
        raw_reviewers = merge_request["reviewer_ids"]
    else:
        raise RuntimeError(
            "GitLab omitted reviewer information; refusing to replace "
            "unknown reviewers."
        )

    if raw_reviewers is None:
        return []
    if not isinstance(raw_reviewers, list):
        raise RuntimeError("GitLab returned invalid reviewer information.")

    reviewer_ids: list[int] = []
    for reviewer in raw_reviewers:
        raw_id = reviewer.get("id") if isinstance(reviewer, dict) else reviewer
        if isinstance(raw_id, bool) or not isinstance(raw_id, (int, str)):
            raise RuntimeError("GitLab returned a reviewer without a valid ID.")
        try:
            reviewer_id = int(raw_id)
        except ValueError as error:
            raise RuntimeError(
                "GitLab returned a reviewer with an invalid ID."
            ) from error
        if reviewer_id < 1:
            raise RuntimeError("GitLab returned a reviewer with an invalid ID.")
        if reviewer_id not in reviewer_ids:
            reviewer_ids.append(reviewer_id)
    return reviewer_ids


def merge_reviewer_ids(
    current_ids: list[int],
    requested_ids: list[int],
) -> list[int]:
    return list(dict.fromkeys([*current_ids, *requested_ids]))


def positive_merge_request_iid(merge_request: dict) -> int:
    raw_iid = merge_request.get("iid")
    if isinstance(raw_iid, bool) or not isinstance(raw_iid, (int, str)):
        raise RuntimeError("GitLab returned a merge request without a valid IID.")
    try:
        iid = int(raw_iid)
    except ValueError as error:
        raise RuntimeError(
            "GitLab returned a merge request without a valid IID."
        ) from error
    if iid < 1:
        raise RuntimeError("GitLab returned a merge request without a valid IID.")
    return iid


def merge_request_label(project: dict, merge_request: dict) -> str:
    web_url = merge_request.get("web_url")
    if isinstance(web_url, str) and web_url:
        return web_url
    return f"{project_name(project)}!{merge_request.get('iid', '<unknown>')}"


def update_merge_request_reviewers(
    base_url: str,
    token: str,
    auth_header: str,
    project: dict,
    iid: int,
    reviewer_ids: list[int],
) -> list[int]:
    body = json.dumps({"reviewer_ids": reviewer_ids}).encode("utf-8")
    response_body, _ = api_request(
        base_url,
        token,
        auth_header,
        f"projects/{project_api_id(project)}/merge_requests/{iid}",
        method="PUT",
        data=body,
        content_type="application/json",
    )
    try:
        response = json.loads(response_body)
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise RuntimeError(
            "GitLab returned an invalid response while updating reviewers."
        ) from error
    if not isinstance(response, dict):
        raise RuntimeError(
            "GitLab returned an unexpected response while updating reviewers."
        )

    confirmed_ids = reviewer_ids_from_merge_request(response)
    if any(reviewer_id not in confirmed_ids for reviewer_id in reviewer_ids):
        raise RuntimeError("GitLab did not confirm all requested reviewers.")
    return confirmed_ids


def _run(args: argparse.Namespace) -> int:
    token, auth_header = resolve_token_details(args)
    requested_ids = resolve_user_ids(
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
        raise RuntimeError("No projects were found in the configured GitLab groups.")

    group_names = ", ".join(
        group_path.rsplit("/", 1)[-1].upper() for group_path in GROUP_PATHS
    )
    named_project_names = " and ".join(PROJECT_NAMES)
    print(
        f"Scanning {len(projects)} accessible project(s) across {group_names} "
        f"and {named_project_names} for open MRs with source branch "
        f"{args.source_branch!r}."
    )

    failed = len(missing_projects)
    for missing_project in missing_projects:
        print(
            f"ERROR   {missing_project}: not found under "
            f"{PROJECT_NAMESPACE_PATH}; check project visibility for the GitLab token.",
            file=sys.stderr,
        )

    merge_requests: list[tuple[dict, dict]] = []
    scanned_projects = 0
    for project in projects:
        name = project_name(project)
        try:
            project_merge_requests = list_open_merge_requests(
                args.url,
                token,
                auth_header,
                project,
                args.source_branch,
            )
        except (RuntimeError, ValueError) as error:
            print(f"ERROR   {name}: {error}", file=sys.stderr)
            failed += 1
            continue
        scanned_projects += 1
        merge_requests.extend(
            (project, merge_request)
            for merge_request in project_merge_requests
        )

    print(
        f"Found {len(merge_requests)} open merge request(s) with source branch "
        f"{args.source_branch!r} in {scanned_projects} scanned project(s)."
    )

    updated = 0
    planned = 0
    unchanged = 0
    for project, merge_request in merge_requests:
        label = merge_request_label(project, merge_request)
        try:
            iid = positive_merge_request_iid(merge_request)
            current_ids = reviewer_ids_from_merge_request(merge_request)
            missing_ids = [
                reviewer_id
                for reviewer_id in requested_ids
                if reviewer_id not in current_ids
            ]
            if not missing_ids:
                print(f"UNCHANGED {label}: requested reviewer(s) already assigned")
                unchanged += 1
                continue

            updated_ids = merge_reviewer_ids(current_ids, requested_ids)
            if args.dry_run:
                print(
                    f"DRY-RUN  {label}: would add reviewer ID(s) "
                    f"{', '.join(map(str, missing_ids))}"
                )
                planned += 1
                continue

            update_merge_request_reviewers(
                args.url,
                token,
                auth_header,
                project,
                iid,
                updated_ids,
            )
            print(
                f"UPDATED  {label}: added reviewer ID(s) "
                f"{', '.join(map(str, missing_ids))}"
            )
            updated += 1
        except (RuntimeError, ValueError) as error:
            print(f"ERROR   {label}: {error}", file=sys.stderr)
            failed += 1

    print(
        f"Summary: matched={len(merge_requests)}, updated={updated}, "
        f"would_update={planned}, unchanged={unchanged}, failed={failed}"
    )
    return 1 if failed else 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Find open merge requests by exact source branch across the ZC_D, "
            "ZC_F, ZC_P, and ZC_R groups plus the shared and scripts projects, "
            "then add the requested reviewer(s) without removing existing reviewers."
        ),
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=(
            "Examples:\n"
            "  pt_gitlab_set_multi_mr_reviewer "
            "--source-branch multi_brop_b6/ZCSWUP-1296 --reviewer alice --dry-run\n"
            "  pt_gitlab_set_multi_mr_reviewer "
            "--source-branch multi_brop_b6/ZCSWUP-1296 --reviewer alice\n\n"
            "Reviewers accept GitLab usernames or numeric user IDs. Set "
            "CICD_TOKEN, GITLAB_TOKEN, PRIVATE_TOKEN, CI_JOB_TOKEN, or "
            "GITHUB_TOKEN; use --token-env to select a variable."
        ),
    )
    parser.add_argument(
        "--source-branch",
        required=True,
        help="Exact source branch to search for",
    )
    parser.add_argument(
        "--reviewer",
        required=True,
        metavar="USER[,USER...]",
        help="Reviewer username(s) or numeric user ID(s) to add",
    )
    parser.add_argument(
        "--url",
        default=DEFAULT_URL,
        help=f"GitLab base URL (default: {DEFAULT_URL})",
    )
    parser.add_argument(
        "--token-env",
        help="Override the environment variable used for the GitLab API token",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="List reviewer changes without modifying merge requests",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    if not args.source_branch.strip():
        parser.error("--source-branch cannot be empty.")
    if args.source_branch != args.source_branch.strip():
        parser.error("--source-branch cannot start or end with whitespace.")
    try:
        parse_user_values(args.reviewer, "--reviewer")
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
