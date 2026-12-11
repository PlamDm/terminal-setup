#!/usr/bin/env python3
"""Resolve open GitLab merge request discussions started by a selected user."""

from __future__ import annotations

import argparse
import http.client
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request


DEFAULT_USERNAME = "te12110"
DEFAULT_TOKEN_ENV = "CICD_TOKEN"
DEFAULT_GITLAB_URL = "https://git.swf.i.mercedes-benz.com"
VARIANT_GROUP_ROOT = "yangtze/zc"
VARIANT_LETTERS = ("r", "f", "d", "p")
DIRECT_PROJECT_NAMES = ("shared", "scripts")
PAGE_SIZE = 100
REQUEST_TIMEOUT = 30
AUTH_HEADERS = {"private-token", "job-token", "authorization"}


class GitLabRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(
        self,
        request,
        file_pointer,
        code,
        message,
        headers,
        new_url,
    ):
        redirected = super().redirect_request(
            request,
            file_pointer,
            code,
            message,
            headers,
            new_url,
        )
        if redirected is None:
            return None

        source = urllib.parse.urlsplit(request.full_url)
        target = urllib.parse.urlsplit(new_url)
        if (
            source.netloc.casefold() != target.netloc.casefold()
            or (source.scheme.casefold() == "https" and target.scheme.casefold() != "https")
        ):
            for header in list(redirected.headers):
                if header.casefold() in AUTH_HEADERS:
                    redirected.remove_header(header)
            for header in list(redirected.unredirected_hdrs):
                if header.casefold() in AUTH_HEADERS:
                    redirected.remove_header(header)
        return redirected


def parse_merge_request_url(value: str) -> tuple[str, str, int]:
    try:
        parsed = urllib.parse.urlsplit(value.strip())
        hostname = parsed.hostname
        parsed.port
    except ValueError as error:
        raise ValueError("The merge request URL is invalid.") from error

    if parsed.scheme not in {"http", "https"} or not parsed.netloc or not hostname:
        raise ValueError("Provide an absolute HTTP or HTTPS GitLab merge request URL.")
    if parsed.username is not None or parsed.password is not None:
        raise ValueError("The merge request URL must not contain credentials.")

    path = urllib.parse.unquote(parsed.path)
    match = re.fullmatch(
        r"/(?P<project_path>.+)/-/merge_requests/(?P<iid>[0-9]+)/?",
        path,
    )
    if match is None:
        raise ValueError(
            "The URL must end with /<project>/-/merge_requests/<iid>."
        )

    project_path = match.group("project_path").strip("/")
    if not project_path or any(
        part in {"", ".", ".."} for part in project_path.split("/")
    ):
        raise ValueError("The merge request URL contains an invalid project path.")

    return f"{parsed.scheme}://{parsed.netloc}", project_path, int(match.group("iid"))


def parse_gitlab_base_url(value: str) -> str:
    try:
        parsed = urllib.parse.urlsplit(value.strip())
        hostname = parsed.hostname
        parsed.port
    except ValueError as error:
        raise ValueError("The GitLab instance URL is invalid.") from error

    if parsed.scheme not in {"http", "https"} or not parsed.netloc or not hostname:
        raise ValueError("Provide an absolute HTTP or HTTPS GitLab instance URL.")
    if parsed.username is not None or parsed.password is not None:
        raise ValueError("The GitLab instance URL must not contain credentials.")
    if parsed.path not in {"", "/"} or parsed.query or parsed.fragment:
        raise ValueError("The GitLab instance URL must not include a path or query.")

    return f"{parsed.scheme}://{parsed.netloc}"


def token_details(token_env: str) -> tuple[str, str]:
    token = os.environ.get(token_env, "").strip()
    if not token:
        raise RuntimeError(f"Environment variable {token_env} is not set.")
    auth_header = "JOB-TOKEN" if token_env == "CI_JOB_TOKEN" else "PRIVATE-TOKEN"
    return token, auth_header


def api_request(
    base_url: str,
    token: str,
    auth_header: str,
    path: str,
    *,
    method: str = "GET",
    params: dict[str, str | int] | None = None,
) -> tuple[object, dict[str, str]]:
    url = f"{base_url.rstrip('/')}/api/v4/{path.lstrip('/')}"
    if params:
        url = f"{url}?{urllib.parse.urlencode(params)}"

    request = urllib.request.Request(
        url,
        headers={
            auth_header: token,
            "Accept": "application/json",
            "User-Agent": "pd-resolve-gitlab-mr-threads/1.0",
        },
        method=method,
    )

    try:
        opener = urllib.request.build_opener(GitLabRedirectHandler())
        with opener.open(request, timeout=REQUEST_TIMEOUT) as response:
            try:
                payload = response.read()
            except (OSError, http.client.HTTPException) as error:
                raise RuntimeError(
                    f"GitLab API response was interrupted: {error}"
                ) from error
            response_headers = {
                name.lower(): value for name, value in response.headers.items()
            }
    except urllib.error.HTTPError as error:
        try:
            details = error.read().decode("utf-8", errors="replace").strip()
        except (OSError, http.client.HTTPException):
            details = ""
        message = f"GitLab API request failed with HTTP {error.code}"
        if details:
            message += f": {details[:1000]}"
        raise RuntimeError(message) from error
    except urllib.error.URLError as error:
        reason = getattr(error, "reason", error)
        raise RuntimeError(f"Could not connect to GitLab: {reason}") from error
    except (OSError, http.client.HTTPException) as error:
        raise RuntimeError(f"GitLab API request failed: {error}") from error

    if not payload:
        return None, response_headers
    try:
        return json.loads(payload.decode("utf-8")), response_headers
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise RuntimeError("GitLab returned an invalid JSON response.") from error


def list_api_pages(
    base_url: str,
    token: str,
    auth_header: str,
    path: str,
    params: dict[str, str | int] | None = None,
) -> list[dict]:
    results = []
    page = 1

    while True:
        request_params = dict(params or {})
        request_params.update({"per_page": PAGE_SIZE, "page": page})
        result, headers = api_request(
            base_url,
            token,
            auth_header,
            path,
            params=request_params,
        )
        if not isinstance(result, list) or any(
            not isinstance(item, dict) for item in result
        ):
            raise RuntimeError(f"GitLab returned an unexpected list response from {path}.")
        results.extend(result)

        next_page = headers.get("x-next-page", "").strip()
        if next_page:
            if not next_page.isdigit() or int(next_page) <= page:
                raise RuntimeError("GitLab returned an invalid pagination header.")
            page = int(next_page)
        elif len(result) == PAGE_SIZE:
            page += 1
        else:
            break

    return results


def list_discussions(
    base_url: str,
    token: str,
    auth_header: str,
    project_path: str,
    merge_request_iid: int,
) -> list[dict]:
    encoded_project = urllib.parse.quote(project_path, safe="")
    path = (
        f"projects/{encoded_project}/merge_requests/"
        f"{merge_request_iid}/discussions"
    )
    return list_api_pages(base_url, token, auth_header, path)


def list_polled_projects(
    base_url: str,
    token: str,
    auth_header: str,
) -> list[dict]:
    projects_by_id = {}
    direct_project_paths = {
        f"{VARIANT_GROUP_ROOT}/{name}".casefold()
        for name in DIRECT_PROJECT_NAMES
    }

    for variant in VARIANT_LETTERS:
        group_path = f"{VARIANT_GROUP_ROOT}/zc_{variant}"
        encoded_group = urllib.parse.quote(group_path, safe="")
        projects = list_api_pages(
            base_url,
            token,
            auth_header,
            f"groups/{encoded_group}/projects",
            params={
                "include_subgroups": "true",
                "with_shared": "false",
                "with_merge_requests_enabled": "true",
            },
        )
        expected_prefix = f"{group_path}/".casefold()
        for project in projects:
            project_id = project.get("id")
            project_path = project.get("path_with_namespace")
            if (
                not isinstance(project_id, (int, str))
                or isinstance(project_id, bool)
                or not isinstance(project_path, str)
            ):
                raise RuntimeError(
                    f"GitLab returned an invalid project while listing {group_path}."
                )
            if not project_path.casefold().startswith(expected_prefix):
                raise RuntimeError(
                    f"GitLab returned a project outside {group_path}."
                )
            projects_by_id[str(project_id)] = project

    encoded_group = urllib.parse.quote(VARIANT_GROUP_ROOT, safe="")
    direct_projects = list_api_pages(
        base_url,
        token,
        auth_header,
        f"groups/{encoded_group}/projects",
        params={
            "include_subgroups": "false",
            "with_shared": "false",
            "with_merge_requests_enabled": "true",
        },
    )
    for project in direct_projects:
        project_id = project.get("id")
        project_path = project.get("path_with_namespace")
        if (
            not isinstance(project_id, (int, str))
            or isinstance(project_id, bool)
            or not isinstance(project_path, str)
        ):
            raise RuntimeError(
                f"GitLab returned an invalid project while listing {VARIANT_GROUP_ROOT}."
            )
        if project_path.casefold() in direct_project_paths:
            projects_by_id[str(project_id)] = project

    return sorted(
        projects_by_id.values(),
        key=lambda project: project["path_with_namespace"].casefold(),
    )


def find_open_merge_requests_for_branch(
    base_url: str,
    token: str,
    auth_header: str,
    projects: list[dict],
    branch: str,
) -> list[tuple[dict, dict]]:
    merge_requests = []

    for project in projects:
        project_id = urllib.parse.quote(str(project["id"]), safe="")
        results = list_api_pages(
            base_url,
            token,
            auth_header,
            f"projects/{project_id}/merge_requests",
            params={
                "scope": "all",
                "state": "opened",
                "source_branch": branch,
            },
        )
        for merge_request in results:
            if (
                merge_request.get("state") == "opened"
                and merge_request.get("source_branch") == branch
            ):
                merge_requests.append((project, merge_request))

    return merge_requests


def root_note(discussion: dict) -> dict | None:
    notes = discussion.get("notes")
    if not isinstance(notes, list) or any(not isinstance(note, dict) for note in notes):
        raise RuntimeError("GitLab returned a discussion with invalid notes.")
    return next((note for note in notes if note.get("system") is not True), None)


def matching_open_discussions(discussions: list[dict], username: str) -> list[dict]:
    matches = []
    wanted_username = username.casefold()

    for discussion in discussions:
        note = root_note(discussion)
        if note is None:
            continue
        author = note.get("author")
        author_username = author.get("username") if isinstance(author, dict) else None
        if (
            isinstance(author_username, str)
            and author_username.casefold() == wanted_username
            and note.get("resolvable") is True
            and note.get("resolved") is False
        ):
            matches.append(discussion)

    return matches


def resolve_discussion(
    base_url: str,
    token: str,
    auth_header: str,
    project_path: str,
    merge_request_iid: int,
    discussion: dict,
) -> None:
    discussion_id = discussion.get("id")
    if not isinstance(discussion_id, (int, str)) or isinstance(discussion_id, bool):
        raise RuntimeError("GitLab returned a discussion without a valid ID.")

    encoded_project = urllib.parse.quote(project_path, safe="")
    encoded_discussion = urllib.parse.quote(str(discussion_id), safe="")
    path = (
        f"projects/{encoded_project}/merge_requests/{merge_request_iid}/"
        f"discussions/{encoded_discussion}"
    )
    result, _ = api_request(
        base_url,
        token,
        auth_header,
        path,
        method="PUT",
        params={"resolved": "true"},
    )
    if not isinstance(result, dict):
        raise RuntimeError(
            f"GitLab did not return the resolved discussion {discussion_id}."
        )
    notes = result.get("notes")
    if not isinstance(notes, list):
        raise RuntimeError(
            f"GitLab returned an invalid response for discussion {discussion_id}."
        )
    resolvable_notes = [
        note
        for note in notes
        if isinstance(note, dict) and note.get("resolvable") is True
    ]
    if not resolvable_notes or any(
        note.get("resolved") is not True for note in resolvable_notes
    ):
        raise RuntimeError(
            f"GitLab did not confirm that discussion {discussion_id} was resolved."
        )


def build_resolution_plan(
    base_url: str,
    token: str,
    auth_header: str,
    merge_requests: list[tuple[dict, dict]],
    username: str,
) -> list[dict]:
    plan = []

    for project, merge_request in merge_requests:
        project_path = project.get("path_with_namespace")
        merge_request_iid = merge_request.get("iid")
        if not isinstance(project_path, str) or not project_path:
            raise RuntimeError("GitLab returned a project without its full path.")
        if (
            not isinstance(merge_request_iid, int)
            or isinstance(merge_request_iid, bool)
            or merge_request_iid < 1
        ):
            raise RuntimeError("GitLab returned a merge request without a valid IID.")

        discussions = list_discussions(
            base_url,
            token,
            auth_header,
            project_path,
            merge_request_iid,
        )
        matches = matching_open_discussions(discussions, username)
        if matches:
            label = merge_request.get("web_url")
            if not isinstance(label, str) or not label:
                label = f"{project_path}!{merge_request_iid}"
            plan.append(
                {
                    "project_path": project_path,
                    "merge_request_iid": merge_request_iid,
                    "label": label,
                    "discussions": matches,
                }
            )

    return plan


def execute_resolution_plan(
    base_url: str,
    token: str,
    auth_header: str,
    plan: list[dict],
    username: str,
    *,
    dry_run: bool,
) -> int:
    total_threads = sum(len(item["discussions"]) for item in plan)
    if total_threads == 0:
        return 0

    action = "Would resolve" if dry_run else "Resolved"
    for item in plan:
        discussions = item["discussions"]
        if dry_run:
            print(f"Would resolve {len(discussions)} thread(s) in {item['label']}")
        else:
            for discussion in discussions:
                resolve_discussion(
                    base_url,
                    token,
                    auth_header,
                    item["project_path"],
                    item["merge_request_iid"],
                    discussion,
                )
            print(f"Resolved {len(discussions)} thread(s) in {item['label']}")

    print(
        f"{action} {total_threads} thread(s) by @{username} "
        f"across {len(plan)} merge request(s)."
    )
    return total_threads


def main(argv: list[str] | None = None) -> int:
    default_username = (
        os.environ.get("GITLAB_THREAD_AUTHOR") or DEFAULT_USERNAME
    )
    parser = argparse.ArgumentParser(
        description=(
            "Resolve unresolved, resolvable merge request threads whose original "
            "comment was written by the selected GitLab user."
        ),
        epilog=(
            "Examples:\n"
            "  pt_gitlab_resolve_mr_threads "
            "https://gitlab.example/group/project/-/merge_requests/123\n"
            "  pt_gitlab_resolve_mr_threads "
            "--branch multi/ZCSWUP-1296 --dry-run\n"
            "  pt_gitlab_resolve_mr_threads --branch multi/ZCSWUP-1296 "
            "--username another.user"
        ),
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument(
        "merge_request_url",
        nargs="?",
        metavar="MERGE_REQUEST_URL",
        help="Resolve threads on one merge request",
    )
    parser.add_argument(
        "--branch",
        help=(
            "Search open merge requests with this source branch across projects "
            "in ZC_R, ZC_F, ZC_D, ZC_P, shared, and scripts"
        ),
    )
    parser.add_argument(
        "--gitlab-url",
        metavar="URL",
        help=(
            "GitLab instance used with --branch "
            f"(default: GITLAB_URL or {DEFAULT_GITLAB_URL})"
        ),
    )
    parser.add_argument(
        "--username",
        default=default_username,
        help=(
            "Original thread author username "
            f"(default: GITLAB_THREAD_AUTHOR or {DEFAULT_USERNAME})"
        ),
    )
    parser.add_argument(
        "--token-env",
        default=DEFAULT_TOKEN_ENV,
        metavar="VARIABLE",
        help=f"environment variable containing the GitLab token (default: {DEFAULT_TOKEN_ENV})",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="list matching threads without resolving them",
    )
    args = parser.parse_args(argv)

    if (args.merge_request_url is None) == (args.branch is None):
        parser.error("Provide exactly one merge request URL or --branch.")
    if args.gitlab_url is not None and args.branch is None:
        parser.error("--gitlab-url can only be used with --branch.")

    username = args.username.strip()
    if not username:
        parser.error("The GitLab username must not be empty.")

    try:
        token, auth_header = token_details(args.token_env)
        if args.merge_request_url is not None:
            base_url, project_path, merge_request_iid = parse_merge_request_url(
                args.merge_request_url
            )
            merge_requests = [
                (
                    {"path_with_namespace": project_path},
                    {
                        "iid": merge_request_iid,
                        "web_url": args.merge_request_url,
                    },
                )
            ]
            target_description = f"merge request !{merge_request_iid}"
        else:
            branch = args.branch.strip()
            if not branch:
                parser.error("--branch must not be empty.")
            gitlab_url = (
                args.gitlab_url
                or os.environ.get("GITLAB_URL")
                or DEFAULT_GITLAB_URL
            )
            base_url = parse_gitlab_base_url(gitlab_url)
            projects = list_polled_projects(base_url, token, auth_header)
            merge_requests = find_open_merge_requests_for_branch(
                base_url,
                token,
                auth_header,
                projects,
                branch,
            )
            print(
                f"Scanned {len(projects)} projects across ZC_R, ZC_F, ZC_D, "
                f"ZC_P, shared, and scripts; found "
                f"{len(merge_requests)} open merge request(s) "
                f"with source branch '{branch}'."
            )
            if not merge_requests:
                return 0
            target_description = f"source branch '{branch}'"

        plan = build_resolution_plan(
            base_url,
            token,
            auth_header,
            merge_requests,
            username,
        )
        if not plan:
            print(
                f"No open resolvable threads by @{username} on "
                f"{target_description}."
            )
            return 0

        execute_resolution_plan(
            base_url,
            token,
            auth_header,
            plan,
            username,
            dry_run=args.dry_run,
        )
        return 0
    except (ValueError, RuntimeError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
