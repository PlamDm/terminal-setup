#!/usr/bin/env python3
"""Play manifests_multi_result only after matching MRs' threads are resolved."""

from __future__ import annotations

import argparse
import http.client
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from datetime import datetime, timezone

DEFAULT_URL = "https://git.swf.i.mercedes-benz.com"
GROUP_PATHS = (
    "yangtze/zc/zc_d",
    "yangtze/zc/zc_f",
    "yangtze/zc/zc_p",
    "yangtze/zc/zc_r",
)
PROJECT_NAMESPACE_PATH = "yangtze/zc"
PROJECT_NAMES = ("scripts", "shared")
MANUAL_JOB_NAME = "manifests_multi_result"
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
            or (source.scheme == "https" and target.scheme != "https")
        ):
            for header in list(redirected.headers):
                if header.casefold() in AUTH_HEADERS:
                    redirected.remove_header(header)
            for header in list(redirected.unredirected_hdrs):
                if header.casefold() in AUTH_HEADERS:
                    redirected.remove_header(header)
        return redirected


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
        data=b"" if method.upper() != "GET" else None,
        headers={
            auth_header: token,
            "Accept": "application/json",
            "User-Agent": "scrpt-gitlab-man-job-trigger/1.0",
        },
        method=method,
    )
    try:
        opener = urllib.request.build_opener(GitLabRedirectHandler())
        with opener.open(request, timeout=REQUEST_TIMEOUT) as response:
            payload = response.read()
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


def get_pages(
    base_url: str,
    token: str,
    auth_header: str,
    path: str,
    params: dict[str, str | int] | None = None,
) -> list[dict]:
    results: list[dict] = []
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


def resolve_token_details(args: argparse.Namespace) -> tuple[str, str]:
    token_env = args.token_env
    if token_env:
        token = os.environ.get(token_env, "").strip()
        if not token:
            raise RuntimeError(f"Environment variable {token_env} is not set.")
        return token, "JOB-TOKEN" if token_env == "CI_JOB_TOKEN" else "PRIVATE-TOKEN"

    for token_env in (
        "CICD_TOKEN",
        "GITLAB_TOKEN",
        "PRIVATE_TOKEN",
        "CI_JOB_TOKEN",
        "GITHUB_TOKEN",
    ):
        token = os.environ.get(token_env, "").strip()
        if token:
            auth_header = "JOB-TOKEN" if token_env == "CI_JOB_TOKEN" else "PRIVATE-TOKEN"
            return token, auth_header
    raise RuntimeError(
        "Set CICD_TOKEN, GITLAB_TOKEN, PRIVATE_TOKEN, CI_JOB_TOKEN, or "
        "GITHUB_TOKEN, "
        "or use --token-env."
    )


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
        raise RuntimeError(
            f"GitLab returned a project without an ID: {project_name(project)}"
        )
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
    return sorted(
        projects_by_id.values(),
        key=lambda item: project_name(item).casefold(),
    )


def list_direct_projects(
    base_url: str,
    token: str,
    auth_header: str,
) -> tuple[list[dict], list[str]]:
    encoded_namespace = urllib.parse.quote(PROJECT_NAMESPACE_PATH, safe="")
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
    expected_names = {name.casefold(): name for name in PROJECT_NAMES}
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
                f"under {PROJECT_NAMESPACE_PATH}."
            )
        projects_by_name[key] = project

    missing = [
        name for name in PROJECT_NAMES if name.casefold() not in projects_by_name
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
) -> tuple[list[dict], list[str]]:
    projects_by_id: dict[str, dict] = {}
    projects = list_group_projects(base_url, token, auth_header, GROUP_PATHS)
    direct_projects, missing = list_direct_projects(base_url, token, auth_header)
    for project in (*projects, *direct_projects):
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


def positive_id(value: object, resource: str, context: str) -> int:
    if isinstance(value, bool) or not isinstance(value, (int, str)):
        raise RuntimeError(f"GitLab returned an invalid {resource} for {context}.")
    try:
        result = int(value)
    except ValueError as error:
        raise RuntimeError(
            f"GitLab returned an invalid {resource} for {context}."
        ) from error
    if result < 1:
        raise RuntimeError(f"GitLab returned an invalid {resource} for {context}.")
    return result


def list_merge_requests(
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
            "state": "all",
            "source_branch": source_branch,
        },
    )
    return [
        merge_request
        for merge_request in merge_requests
        if merge_request.get("source_branch") == source_branch
    ]


def list_merge_request_discussions(
    base_url: str,
    token: str,
    auth_header: str,
    project: dict,
    merge_request: dict,
) -> list[dict]:
    name = project_name(project)
    iid = positive_id(merge_request.get("iid"), "merge request IID", name)
    return get_pages(
        base_url,
        token,
        auth_header,
        f"projects/{project_api_id(project)}/merge_requests/{iid}/discussions",
    )


def unresolved_discussion_ids(discussions: list[dict], context: str) -> list[str]:
    unresolved: list[str] = []
    for discussion in discussions:
        notes = discussion.get("notes")
        if not isinstance(notes, list) or any(
            not isinstance(note, dict) for note in notes
        ):
            raise RuntimeError(f"GitLab returned invalid notes for {context}.")

        root_note = next(
            (note for note in notes if note.get("system") is not True),
            None,
        )
        if root_note is None:
            continue

        resolvable = root_note.get("resolvable")
        if not isinstance(resolvable, bool):
            raise RuntimeError(
                f"GitLab returned an invalid resolution state for {context}."
            )
        if not resolvable:
            continue

        resolved = root_note.get("resolved")
        if not isinstance(resolved, bool):
            raise RuntimeError(
                f"GitLab returned an invalid resolution state for {context}."
            )
        if not resolved:
            discussion_id = discussion.get("id")
            if (
                not isinstance(discussion_id, (int, str))
                or isinstance(discussion_id, bool)
                or not str(discussion_id)
            ):
                raise RuntimeError(
                    f"GitLab returned an unresolved thread without an ID for {context}."
                )
            unresolved.append(str(discussion_id))
    return unresolved


def pipeline_created_at(pipeline: dict, context: str) -> datetime | None:
    value = pipeline.get("created_at")
    if value is None:
        return None
    if not isinstance(value, str):
        raise RuntimeError(
            f"GitLab returned an invalid pipeline creation time for {context}."
        )
    try:
        result = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError as error:
        raise RuntimeError(
            f"GitLab returned an invalid pipeline creation time for {context}."
        ) from error
    if result.tzinfo is None:
        result = result.replace(tzinfo=timezone.utc)
    return result.astimezone(timezone.utc)


def latest_pipeline(pipelines: list[dict], context: str) -> dict | None:
    if not pipelines:
        return None

    records = [
        (
            pipeline_created_at(pipeline, context),
            positive_id(pipeline.get("id"), "pipeline ID", context),
            pipeline,
        )
        for pipeline in pipelines
    ]
    if all(created_at is not None for created_at, _, _ in records):
        return max(
            records,
            key=lambda record: (
                record[0] or datetime.min.replace(tzinfo=timezone.utc),
                record[1],
            ),
        )[2]
    return max(records, key=lambda record: record[1])[2]


def latest_merge_request_pipeline(
    base_url: str,
    token: str,
    auth_header: str,
    project: dict,
    merge_request: dict,
) -> dict | None:
    name = project_name(project)
    iid = positive_id(merge_request.get("iid"), "merge request IID", name)
    context = f"{name}!{iid}"
    pipelines = get_pages(
        base_url,
        token,
        auth_header,
        f"projects/{project_api_id(project)}/merge_requests/{iid}/pipelines",
    )
    return latest_pipeline(pipelines, context)


def pipeline_jobs(
    base_url: str,
    token: str,
    auth_header: str,
    project: dict,
    pipeline: dict,
    context: str,
) -> list[dict]:
    pipeline_id = positive_id(pipeline.get("id"), "pipeline ID", context)
    return get_pages(
        base_url,
        token,
        auth_header,
        f"projects/{project_api_id(project)}/pipelines/{pipeline_id}/jobs",
        params={"include_retried": "false"},
    )


def select_manual_job(
    jobs: list[dict],
    context: str,
) -> tuple[dict | None, str | None]:
    matching = [job for job in jobs if job.get("name") == MANUAL_JOB_NAME]
    if not matching:
        return None, f"job '{MANUAL_JOB_NAME}' was not found"

    manual = [job for job in matching if job.get("status") == "manual"]
    if len(manual) > 1:
        raise RuntimeError(
            f"{context} has multiple manual jobs named '{MANUAL_JOB_NAME}'; "
            "refusing to choose one."
        )
    if not manual:
        statuses = ", ".join(
            sorted({str(job.get("status") or "unknown") for job in matching})
        )
        return None, f"job '{MANUAL_JOB_NAME}' is not manual (status: {statuses})"
    return manual[0], None


def play_manual_job(
    base_url: str,
    token: str,
    auth_header: str,
    project: dict,
    job_id: int,
) -> dict:
    response, _ = api_request(
        base_url,
        token,
        auth_header,
        f"projects/{project_api_id(project)}/jobs/{job_id}/play",
        method="POST",
    )
    if not isinstance(response, dict):
        raise RuntimeError(
            f"GitLab returned an unexpected response while playing job {job_id}."
        )
    return response


@dataclass(frozen=True)
class TriggerAction:
    project: dict
    merge_request_reference: str
    pipeline_id: int
    job_id: int


def _run(args: argparse.Namespace) -> int:
    token, auth_header = resolve_token_details(args)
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
        f"{len(PROJECT_NAMES)} named projects; searching for MRs from "
        f"{args.source_branch}."
    )

    failed = len(missing_projects)
    merge_requests_found = 0
    unresolved_thread_count = 0
    unresolved_merge_request_count = 0
    skipped = 0
    handled_jobs: set[tuple[str, int]] = set()
    actions: list[TriggerAction] = []

    for missing_project in missing_projects:
        print(
            f"ERROR   {missing_project}: not found under {PROJECT_NAMESPACE_PATH}; "
            "confirm it is a direct or shared project visible to the GitLab token.",
            file=sys.stderr,
        )

    for project in projects:
        name = project_name(project)
        try:
            merge_requests = list_merge_requests(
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

        if not merge_requests:
            print(f"NONE    {name}: no MRs use source branch {args.source_branch!r}")
            continue

        merge_requests_found += len(merge_requests)
        for merge_request in merge_requests:
            try:
                iid = positive_id(
                    merge_request.get("iid"),
                    "merge request IID",
                    name,
                )
                reference = f"{name}!{iid}"
                discussions = list_merge_request_discussions(
                    args.url,
                    token,
                    auth_header,
                    project,
                    merge_request,
                )
                unresolved_ids = unresolved_discussion_ids(
                    discussions,
                    reference,
                )
                if unresolved_ids:
                    unresolved_thread_count += len(unresolved_ids)
                    unresolved_merge_request_count += 1
                    thread_ids = ", ".join(unresolved_ids)
                    print(
                        f"BLOCKED {reference}: {len(unresolved_ids)} unresolved "
                        f"discussion thread(s): {thread_ids}"
                    )
                else:
                    print(f"THREADS {reference}: all discussion threads are resolved")

                latest = latest_merge_request_pipeline(
                    args.url,
                    token,
                    auth_header,
                    project,
                    merge_request,
                )
                if latest is None:
                    print(f"SKIP    {reference}: no pipeline found")
                    skipped += 1
                    continue

                pipeline_id = positive_id(
                    latest.get("id"),
                    "pipeline ID",
                    reference,
                )
                context = f"{reference}, pipeline {pipeline_id}"
                jobs = pipeline_jobs(
                    args.url,
                    token,
                    auth_header,
                    project,
                    latest,
                    reference,
                )
                job, reason = select_manual_job(jobs, context)
                if job is None:
                    print(f"SKIP    {reference}: {reason} in latest pipeline")
                    skipped += 1
                    continue

                job_id = positive_id(job.get("id"), "job ID", context)
                job_key = (str(project.get("id")), job_id)
                if job_key in handled_jobs:
                    print(
                        f"SKIP    {reference}: job {job_id} was already handled "
                        "for another matching MR"
                    )
                    skipped += 1
                    continue
                handled_jobs.add(job_key)

                actions.append(
                    TriggerAction(
                        project=project,
                        merge_request_reference=reference,
                        pipeline_id=pipeline_id,
                        job_id=job_id,
                    )
                )
            except (RuntimeError, ValueError) as error:
                label = f"{name}!{merge_request.get('iid', '<unknown>')}"
                print(f"ERROR   {label}: {error}", file=sys.stderr)
                failed += 1

    if unresolved_thread_count:
        print(
            f"BLOCKED: found {unresolved_thread_count} unresolved discussion "
            f"thread(s) across {unresolved_merge_request_count} MR(s); "
            "no jobs were triggered."
        )
    if failed:
        print(
            "BLOCKED: preflight could not verify every configured project and "
            "matching MR; no jobs were triggered."
        )
    if unresolved_thread_count or failed:
        for action in actions:
            print(
                f"BLOCKED {action.merge_request_reference}: "
                f"'{MANUAL_JOB_NAME}' is ready on pipeline {action.pipeline_id}, "
                "but the full preflight did not pass"
            )
        print(
            f"Summary: merge_requests_found={merge_requests_found}, "
            f"ready={len(actions)}, triggered=0, would_trigger=0, "
            f"skipped={skipped}, unresolved_threads={unresolved_thread_count}, "
            f"failed={failed}"
        )
        return 1

    triggered = 0
    planned = 0
    for action in actions:
        if args.dry_run:
            print(
                f"DRY-RUN {action.merge_request_reference}: would play "
                f"'{MANUAL_JOB_NAME}' (pipeline {action.pipeline_id}, "
                f"job {action.job_id})"
            )
            planned += 1
            continue

        try:
            result = play_manual_job(
                args.url,
                token,
                auth_header,
                action.project,
                action.job_id,
            )
        except (RuntimeError, ValueError) as error:
            print(
                f"ERROR   {action.merge_request_reference}: {error}",
                file=sys.stderr,
            )
            failed += 1
            continue

        result_status = result.get("status")
        status_suffix = (
            f", status {result_status}" if isinstance(result_status, str) else ""
        )
        print(
            f"TRIGGERED {action.merge_request_reference}: played "
            f"'{MANUAL_JOB_NAME}' (pipeline {action.pipeline_id}, "
            f"job {action.job_id}{status_suffix})"
        )
        triggered += 1

    print(
        f"Summary: merge_requests_found={merge_requests_found}, "
        f"ready={len(actions)}, triggered={triggered}, would_trigger={planned}, "
        f"skipped={skipped}, unresolved_threads={unresolved_thread_count}, "
        f"failed={failed}"
    )
    return 1 if failed else 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Find merge requests with a source branch across the configured ZC "
            "groups and named projects, then play manifests_multi_result in each "
            "merge request's latest pipeline, but only after every discussion "
            "thread in all matching MRs is resolved."
        ),
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=(
            "Examples:\n"
            "  pt_gitlab_man_job_trigger --source-branch "
            "multi_brop_b6/ZCSWUP-12966 --dry-run\n"
            "  pt_gitlab_man_job_trigger --source-branch "
            "multi_brop_b6/ZCSWUP-12966\n\n"
            "CICD_TOKEN is preferred when set; otherwise set GITLAB_TOKEN, "
            "PRIVATE_TOKEN, or CI_JOB_TOKEN, or use --token-env. "
            "The token must be allowed to play the manual jobs."
        ),
    )
    parser.add_argument(
        "--source-branch",
        required=True,
        help="Exact source branch to search for in merge requests",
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
        help="Scan MRs and check threads without playing any jobs",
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
        return _run(args)
    except KeyboardInterrupt:
        print("\nCancelled.", file=sys.stderr)
        return 130
    except (RuntimeError, ValueError) as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
