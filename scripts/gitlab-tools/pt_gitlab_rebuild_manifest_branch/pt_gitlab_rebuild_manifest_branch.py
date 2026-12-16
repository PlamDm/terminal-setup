#!/usr/bin/env python3
"""Rebuild the matching manifests branch, then play update_revision in each MR."""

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
from typing import Literal


DEFAULT_URL = "https://git.swf.i.mercedes-benz.com"
GROUP_PATHS = (
    "yangtze/zc/zc_d",
    "yangtze/zc/zc_f",
    "yangtze/zc/zc_p",
    "yangtze/zc/zc_r",
)
PROJECT_NAMESPACE_PATH = "yangtze/zc"
PROJECT_NAMES = ("scripts", "shared")
MANUAL_JOB_NAME = "update_revision"
RETRYABLE_JOB_STATUSES = {"success", "failed", "canceled"}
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
    params: dict[str, str | int] | None = None,
    *,
    method: str = "GET",
) -> tuple[object, dict[str, str]]:
    url = f"{base_url.rstrip('/')}/api/v4/{path.lstrip('/')}"
    if params:
        url = f"{url}?{urllib.parse.urlencode(params)}"

    request_method = method.upper()
    request = urllib.request.Request(
        url,
        data=None if request_method == "GET" else b"",
        headers={
            auth_header: token,
            "Accept": "application/json",
            "User-Agent": "scrpt-gitlab-rebuild-manifest-branch/1.0",
        },
        method=request_method,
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
        finally:
            error.close()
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
            request_params,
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
            return results


def resolve_token_details(args: argparse.Namespace) -> tuple[str, str]:
    if args.token_env:
        token = os.environ.get(args.token_env, "").strip()
        if not token:
            raise RuntimeError(f"Environment variable {args.token_env} is not set.")
        return token, "JOB-TOKEN" if args.token_env == "CI_JOB_TOKEN" else "PRIVATE-TOKEN"

    for variable in (
        "CICD_TOKEN",
        "CI_CD_TOKEN",
        "GITLAB_TOKEN",
        "PRIVATE_TOKEN",
        "CI_JOB_TOKEN",
    ):
        token = os.environ.get(variable, "").strip()
        if token:
            header = "JOB-TOKEN" if variable == "CI_JOB_TOKEN" else "PRIVATE-TOKEN"
            return token, header
    raise RuntimeError(
        "Set CICD_TOKEN (recommended), CI_CD_TOKEN, GITLAB_TOKEN, PRIVATE_TOKEN, "
        "or CI_JOB_TOKEN, or specify --token-env."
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
    if project_id is None or isinstance(project_id, bool):
        raise RuntimeError(
            f"GitLab returned a project without a valid ID: {project_name(project)}"
        )
    return urllib.parse.quote(str(project_id), safe="")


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


def project_namespace(project: dict) -> str:
    path = project.get("path_with_namespace")
    if not isinstance(path, str) or "/" not in path.strip("/"):
        raise RuntimeError(
            f"GitLab returned a project without a full namespace path: "
            f"{project_name(project)}"
        )
    return path.strip("/").rsplit("/", 1)[0]


def expected_update_revision_variant(project: dict) -> str | None:
    path = project.get("path_with_namespace")
    if not isinstance(path, str):
        return None
    normalized_path = path.strip("/").casefold()
    for group_path in sorted(GROUP_PATHS, key=len, reverse=True):
        if normalized_path.startswith(f"{group_path.casefold()}/"):
            group_name = group_path.rsplit("/", 1)[-1].upper()
            return f"{group_name}_MANIFEST"
    return None


def _record_manifest_project(manifests: dict[str, dict], project: dict) -> None:
    namespace = project_namespace(project)
    existing = manifests.get(namespace)
    if existing is not None and str(existing.get("id")) != str(project.get("id")):
        raise RuntimeError(
            f"Multiple projects named 'manifests' were found under {namespace}."
        )
    manifests[namespace] = project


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
            if project.get("id") is None:
                raise RuntimeError(
                    f"GitLab returned a project without an ID under {group_path}."
                )
            projects_by_id[str(project["id"])] = project
    return sorted(
        projects_by_id.values(),
        key=lambda item: project_name(item).casefold(),
    )


def list_configured_projects(
    base_url: str,
    token: str,
    auth_header: str,
    groups: tuple[str, ...] = GROUP_PATHS,
    namespace_path: str = PROJECT_NAMESPACE_PATH,
    project_names: tuple[str, ...] = PROJECT_NAMES,
) -> tuple[list[dict], dict[str, dict], list[str]]:
    source_projects_by_id: dict[str, dict] = {}
    manifest_projects: dict[str, dict] = {}

    for project in list_group_projects(base_url, token, auth_header, groups):
        if is_manifest_project(project):
            _record_manifest_project(manifest_projects, project)
        else:
            source_projects_by_id[str(project["id"])] = project

    encoded_namespace = urllib.parse.quote(namespace_path, safe="")
    direct_projects = get_pages(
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
    direct_by_name: dict[str, dict] = {}
    for project in direct_projects:
        if is_manifest_project(project):
            _record_manifest_project(manifest_projects, project)
            continue

        name = project.get("name")
        if not isinstance(name, str) or name.casefold() not in expected_names:
            continue
        project_id = project.get("id")
        if project_id is None:
            raise RuntimeError(
                f"GitLab returned a project without an ID: {project_name(project)}"
            )
        key = name.casefold()
        existing = direct_by_name.get(key)
        if existing is not None and str(existing.get("id")) != str(project_id):
            raise RuntimeError(
                f"GitLab returned multiple projects named {expected_names[key]!r} "
                f"under {namespace_path}."
            )
        direct_by_name[key] = project
        source_projects_by_id[str(project_id)] = project

    missing = [
        name for name in project_names if name.casefold() not in direct_by_name
    ]
    source_projects = sorted(
        source_projects_by_id.values(),
        key=lambda item: project_name(item).casefold(),
    )
    return source_projects, manifest_projects, missing


def list_merge_requests(
    base_url: str,
    token: str,
    auth_header: str,
    project: dict,
    branch: str,
    target_branch: str | None = None,
) -> list[dict]:
    params: dict[str, str] = {
        "scope": "all",
        "state": "opened",
        "source_branch": branch,
    }
    if target_branch is not None:
        params["target_branch"] = target_branch
    merge_requests = get_pages(
        base_url,
        token,
        auth_header,
        f"projects/{project_api_id(project)}/merge_requests",
        params=params,
    )
    return [
        merge_request
        for merge_request in merge_requests
        if merge_request.get("state") == "opened"
        and merge_request.get("source_branch") == branch
        and (
            target_branch is None
            or merge_request.get("target_branch") == target_branch
        )
    ]


def find_branch(
    base_url: str,
    token: str,
    auth_header: str,
    project: dict,
    branch_name: str,
) -> dict | None:
    branches = get_pages(
        base_url,
        token,
        auth_header,
        f"projects/{project_api_id(project)}/repository/branches",
        params={"search": branch_name},
    )
    matches = [
        branch for branch in branches if branch.get("name") == branch_name
    ]
    if len(matches) > 1:
        raise RuntimeError(
            f"GitLab returned duplicate branch entries for {branch_name!r} in "
            f"{project_name(project)}."
        )
    return matches[0] if matches else None


def branch_commit_id(branch: dict, branch_name: str, context: str) -> str:
    commit = branch.get("commit")
    commit_id = commit.get("id") if isinstance(commit, dict) else None
    if not isinstance(commit_id, str) or not commit_id.strip():
        raise RuntimeError(
            f"GitLab returned no commit ID for branch {branch_name!r} in {context}."
        )
    return commit_id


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
    pipelines = get_pages(
        base_url,
        token,
        auth_header,
        f"projects/{project_api_id(project)}/merge_requests/{iid}/pipelines",
    )
    return latest_pipeline(pipelines, f"{name}!{iid}")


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


def _is_update_revision_job_name(value: object) -> bool:
    return isinstance(value, str) and (
        value == MANUAL_JOB_NAME or value.startswith(f"{MANUAL_JOB_NAME}:")
    )


def _matrix_job_values(value: object) -> set[str]:
    if not isinstance(value, str) or not value.startswith(f"{MANUAL_JOB_NAME}:"):
        return set()
    suffix = value.partition(":")[2].strip()
    if suffix.startswith("[") and suffix.endswith("]"):
        suffix = suffix[1:-1]
    return {
        item.strip().strip("\"'").casefold()
        for item in suffix.split(",")
        if item.strip()
    }


def select_update_revision_job(
    jobs: list[dict],
    context: str,
    expected_variant: str | None = None,
) -> dict:
    matching = [
        job for job in jobs if _is_update_revision_job_name(job.get("name"))
    ]
    if not matching:
        returned_names = sorted(
            {
                f"{job.get('name')} ({job.get('status') or 'unknown'})"
                for job in jobs
                if isinstance(job.get("name"), str)
            }
        )
        details = (
            f" Jobs returned: {', '.join(returned_names[:12])}"
            if returned_names
            else " GitLab returned no jobs."
        )
        if len(returned_names) > 12:
            details += f" (+{len(returned_names) - 12} more)"
        raise RuntimeError(
            f"Job {MANUAL_JOB_NAME!r} was not found in {context}.{details}"
        )

    if expected_variant is not None:
        variant_name = expected_variant.casefold()
        variant_matches = [
            job
            for job in matching
            if variant_name in _matrix_job_values(job.get("name"))
        ]
        if variant_matches:
            matching = variant_matches
        else:
            plain_jobs = [
                job for job in matching if job.get("name") == MANUAL_JOB_NAME
            ]
            if plain_jobs:
                matching = plain_jobs
            else:
                available_variants = ", ".join(
                    sorted(
                        str(job.get("name"))
                        for job in matching
                        if job.get("name") != MANUAL_JOB_NAME
                    )
                )
                raise RuntimeError(
                    f"Job {MANUAL_JOB_NAME!r} has no {expected_variant!r} variant "
                    f"in {context}; found: {available_variants}."
                )
    else:
        plain_jobs = [
            job for job in matching if job.get("name") == MANUAL_JOB_NAME
        ]
        if plain_jobs:
            matching = plain_jobs

    runnable = [
        job
        for job in matching
        if job.get("status") == "manual"
        or (
            isinstance(job.get("status"), str)
            and job.get("status") in RETRYABLE_JOB_STATUSES
        )
    ]
    if len(runnable) > 1:
        job_names = ", ".join(sorted(str(job.get("name")) for job in runnable))
        raise RuntimeError(
            f"{context} has multiple matching runnable jobs ({job_names}); "
            "refusing to choose one."
        )
    if not runnable:
        statuses = ", ".join(
            sorted({str(job.get("status") or "unknown") for job in matching})
        )
        names = ", ".join(sorted({str(job.get("name")) for job in matching}))
        raise RuntimeError(
            f"Matching job(s) {names} are not runnable (status: {statuses}) in "
            f"{context}; expected manual, success, failed, or canceled."
        )
    return runnable[0]


def delete_branch(
    base_url: str,
    token: str,
    auth_header: str,
    project: dict,
    branch_name: str,
) -> None:
    encoded_branch = urllib.parse.quote(branch_name, safe="")
    api_request(
        base_url,
        token,
        auth_header,
        f"projects/{project_api_id(project)}/repository/branches/{encoded_branch}",
        method="DELETE",
    )


def create_branch(
    base_url: str,
    token: str,
    auth_header: str,
    project: dict,
    branch_name: str,
    ref: str,
) -> dict:
    response, _ = api_request(
        base_url,
        token,
        auth_header,
        f"projects/{project_api_id(project)}/repository/branches",
        {"branch": branch_name, "ref": ref},
        method="POST",
    )
    if not isinstance(response, dict) or response.get("name") != branch_name:
        raise RuntimeError(
            f"GitLab returned an unexpected response while creating branch "
            f"{branch_name!r} in {project_name(project)}."
        )
    return response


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


def retry_job(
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
        f"projects/{project_api_id(project)}/jobs/{job_id}/retry",
        method="POST",
    )
    if not isinstance(response, dict):
        raise RuntimeError(
            f"GitLab returned an unexpected response while retrying job {job_id}."
        )
    return response


@dataclass(frozen=True)
class MergeRequest:
    project: dict
    details: dict
    reference: str


@dataclass(frozen=True)
class ManifestBranchPlan:
    project: dict
    existing_branch: dict | None
    target_commit_id: str


@dataclass(frozen=True)
class JobAction:
    project: dict
    merge_request_reference: str
    pipeline_id: int
    job_id: int
    job_name: str = MANUAL_JOB_NAME
    operation: Literal["play", "retry"] = "play"


def discover_merge_requests(
    base_url: str,
    token: str,
    auth_header: str,
    projects: list[dict],
    branch: str,
    target_branch: str | None,
) -> list[MergeRequest]:
    matches: list[MergeRequest] = []
    for project in projects:
        try:
            merge_requests = list_merge_requests(
                base_url,
                token,
                auth_header,
                project,
                branch,
                target_branch,
            )
            for merge_request in merge_requests:
                iid = positive_id(
                    merge_request.get("iid"),
                    "merge request IID",
                    project_name(project),
                )
                matches.append(
                    MergeRequest(
                        project=project,
                        details=merge_request,
                        reference=f"{project_name(project)}!{iid}",
                    )
                )
        except (RuntimeError, ValueError) as error:
            raise RuntimeError(
                f"Could not scan merge requests in {project_name(project)}: {error}"
            ) from error
    return matches


def resolve_target_branch(
    merge_requests: list[MergeRequest],
    requested_target_branch: str | None,
) -> str:
    if requested_target_branch is not None:
        if any(
            merge_request.details.get("target_branch") != requested_target_branch
            for merge_request in merge_requests
        ):
            raise RuntimeError(
                "A matching MR does not target the requested --target-branch."
            )
        return requested_target_branch
    raw_targets = [
        merge_request.details.get("target_branch")
        for merge_request in merge_requests
    ]
    if any(
        not isinstance(target, str) or not target.strip()
        for target in raw_targets
    ):
        raise RuntimeError(
            "A matching MR has no valid target branch; specify --target-branch."
        )
    targets = {target for target in raw_targets if isinstance(target, str)}
    if len(targets) != 1:
        target_names = ", ".join(sorted(str(target) for target in targets))
        raise RuntimeError(
            f"Matching MRs target multiple branches ({target_names}); "
            "specify --target-branch to select one."
        )
    return next(iter(targets))


def prepare_manifest_branch_plans(
    base_url: str,
    token: str,
    auth_header: str,
    merge_requests: list[MergeRequest],
    manifest_projects: dict[str, dict],
    branch_name: str,
    target_branch: str,
) -> list[ManifestBranchPlan]:
    namespaces = sorted(
        {project_namespace(merge_request.project) for merge_request in merge_requests}
    )
    plans: list[ManifestBranchPlan] = []
    for namespace in namespaces:
        project = manifest_projects.get(namespace)
        if project is None:
            raise RuntimeError(
                f"No sibling project named 'manifests' was found under {namespace}."
            )
        existing_branch = find_branch(
            base_url,
            token,
            auth_header,
            project,
            branch_name,
        )
        target_ref = find_branch(
            base_url,
            token,
            auth_header,
            project,
            target_branch,
        )
        if target_ref is None:
            raise RuntimeError(
                f"Target branch {target_branch!r} was not found in "
                f"{project_name(project)}."
            )
        target_commit_id = branch_commit_id(
            target_ref,
            target_branch,
            project_name(project),
        )
        plans.append(
            ManifestBranchPlan(
                project=project,
                existing_branch=existing_branch,
                target_commit_id=target_commit_id,
            )
        )
    return plans


def prepare_job_actions(
    base_url: str,
    token: str,
    auth_header: str,
    merge_requests: list[MergeRequest],
) -> list[JobAction]:
    actions: list[JobAction] = []
    seen_jobs: set[tuple[str, int]] = set()
    for merge_request in merge_requests:
        context = merge_request.reference
        latest = latest_merge_request_pipeline(
            base_url,
            token,
            auth_header,
            merge_request.project,
            merge_request.details,
        )
        if latest is None:
            raise RuntimeError(f"No pipeline was found for {context}.")
        pipeline_id = positive_id(latest.get("id"), "pipeline ID", context)
        jobs = pipeline_jobs(
            base_url,
            token,
            auth_header,
            merge_request.project,
            latest,
            context,
        )
        expected_variant = expected_update_revision_variant(merge_request.project)
        job = select_update_revision_job(
            jobs,
            f"{context}, pipeline {pipeline_id}",
            expected_variant,
        )
        job_id = positive_id(job.get("id"), "job ID", context)
        operation: Literal["play", "retry"]
        if job.get("status") == "manual":
            operation = "play"
        else:
            operation = "retry"
        job_name = job.get("name")
        if not isinstance(job_name, str):
            raise RuntimeError(f"GitLab returned an invalid job name for {context}.")
        job_key = (str(merge_request.project.get("id")), job_id)
        if job_key in seen_jobs:
            continue
        seen_jobs.add(job_key)
        actions.append(
            JobAction(
                project=merge_request.project,
                merge_request_reference=context,
                pipeline_id=pipeline_id,
                job_id=job_id,
                job_name=job_name,
                operation=operation,
            )
        )
    return actions


def _run(args: argparse.Namespace) -> int:
    token, auth_header = resolve_token_details(args)
    projects, manifest_projects, missing_projects = list_configured_projects(
        args.url,
        token,
        auth_header,
    )
    if missing_projects:
        names = ", ".join(missing_projects)
        raise RuntimeError(
            f"Could not verify all configured projects under "
            f"{PROJECT_NAMESPACE_PATH}; missing: {names}."
        )
    if not projects:
        raise RuntimeError(
            "No source projects were found in the configured GitLab groups."
        )

    print(
        f"Searching {len(projects)} project(s) for opened MRs from "
        f"{args.branch!r}."
    )
    merge_requests = discover_merge_requests(
        args.url,
        token,
        auth_header,
        projects,
        args.branch,
        args.target_branch,
    )
    if not merge_requests:
        print(
            f"No opened MRs found for source branch {args.branch!r}"
            + (
                f" targeting {args.target_branch!r}."
                if args.target_branch
                else "."
            )
        )
        return 0

    target_branch = resolve_target_branch(merge_requests, args.target_branch)
    if args.branch == target_branch:
        raise RuntimeError(
            "--branch and the merge target branch cannot be the same; "
            "refusing to delete the target branch in manifests."
        )
    branch_plans = prepare_manifest_branch_plans(
        args.url,
        token,
        auth_header,
        merge_requests,
        manifest_projects,
        args.branch,
        target_branch,
    )
    job_actions = prepare_job_actions(
        args.url,
        token,
        auth_header,
        merge_requests,
    )

    print(
        f"Found {len(merge_requests)} opened MR(s); resetting branch "
        f"{args.branch!r} in {len(branch_plans)} manifests project(s) from "
        f"{target_branch!r}."
    )
    if args.dry_run:
        for plan in branch_plans:
            name = project_name(plan.project)
            if plan.existing_branch is not None:
                print(f"DRY-RUN would delete {name}:{args.branch}")
            else:
                print(f"DRY-RUN {name}:{args.branch} does not exist; nothing to delete")
            print(
                f"DRY-RUN would create {name}:{args.branch} from "
                f"{target_branch} @ {plan.target_commit_id}"
            )
        for action in job_actions:
            action_verb = "play" if action.operation == "play" else "retry"
            print(
                f"DRY-RUN would {action_verb} {action.job_name!r} for "
                f"{action.merge_request_reference} (pipeline {action.pipeline_id}, "
                f"job {action.job_id})"
            )
        print(
            f"Summary: merge_requests={len(merge_requests)}, "
            f"manifest_branches={len(branch_plans)}, "
            f"jobs_to_trigger={len(job_actions)}, "
            "deleted=0, created=0, triggered=0"
        )
        return 0

    try:
        for plan in branch_plans:
            if plan.existing_branch is None:
                continue
            delete_branch(
                args.url,
                token,
                auth_header,
                plan.project,
                args.branch,
            )
            print(f"DELETED {project_name(plan.project)}:{args.branch}")
    except (RuntimeError, ValueError) as error:
        raise RuntimeError(
            "Manifest branch deletion failed; no jobs were triggered and the "
            f"manifest state may be partially updated: {error}"
        ) from error

    try:
        for plan in branch_plans:
            create_branch(
                args.url,
                token,
                auth_header,
                plan.project,
                args.branch,
                plan.target_commit_id,
            )
            print(
                f"CREATED {project_name(plan.project)}:{args.branch} from "
                f"{target_branch} @ {plan.target_commit_id}"
            )
    except (RuntimeError, ValueError) as error:
        raise RuntimeError(
            "Manifest branch creation failed; no jobs were triggered and some "
            f"manifest branches may be missing: {error}"
        ) from error

    triggered = 0
    failed = 0
    for action in job_actions:
        try:
            if action.operation == "play":
                play_manual_job(
                    args.url,
                    token,
                    auth_header,
                    action.project,
                    action.job_id,
                )
            else:
                retry_job(
                    args.url,
                    token,
                    auth_header,
                    action.project,
                    action.job_id,
                )
        except (RuntimeError, ValueError) as error:
            print(
                f"ERROR {action.merge_request_reference}: {error}",
                file=sys.stderr,
            )
            failed += 1
            continue
        action_verb = "played" if action.operation == "play" else "retried"
        print(
            f"TRIGGERED {action.merge_request_reference}: {action_verb} "
            f"{action.job_name!r} (pipeline {action.pipeline_id}, job {action.job_id})"
        )
        triggered += 1

    print(
        f"Summary: merge_requests={len(merge_requests)}, "
        f"manifest_branches={len(branch_plans)}, "
        f"jobs_to_trigger={len(job_actions)}, "
        f"deleted={sum(plan.existing_branch is not None for plan in branch_plans)}, "
        f"created={len(branch_plans)}, triggered={triggered}, failed={failed}"
    )
    return 1 if failed else 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Find opened MRs by source branch, rebuild the same-named branch in "
            "each matching sibling manifests project from the MR target branch, "
            "then play or retry update_revision in each MR's latest pipeline."
        ),
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=(
            "Examples:\n"
            "  python -m pt_gitlab_rebuild_manifest_branch "
            "--branch multi_brop_b6/ZCSWUP-12966 --dry-run\n"
            "  python pt_gitlab_rebuild_manifest_branch.py "
            "--branch multi_brop_b6/ZCSWUP-12966 --target-branch main\n\n"
            "If --target-branch is omitted, all matching MRs must have the same "
            "target branch and that target is used. The branch named by --branch "
            "is deleted/recreated only in the sibling manifests project(s). "
            "CICD_TOKEN is preferred; use --token-env to select another variable. "
            "The token must read projects, MRs, pipelines and jobs, manage "
            "repository branches, play manual jobs, and retry completed jobs."
        ),
    )
    parser.add_argument(
        "--branch",
        required=True,
        help=(
            "Exact MR source branch to find and the branch name to rebuild in "
            "the matching manifests project(s)"
        ),
    )
    parser.add_argument(
        "--target-branch",
        help=(
            "Only include MRs targeting this branch; if omitted, infer the single "
            "common target branch from matching MRs"
        ),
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
        help="Read and print the branch and job actions without changing anything",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    if not args.branch.strip():
        parser.error("--branch cannot be empty.")
    if args.branch != args.branch.strip():
        parser.error("--branch cannot start or end with whitespace.")
    if args.target_branch is not None:
        if not args.target_branch.strip():
            parser.error("--target-branch cannot be empty.")
        if args.target_branch != args.target_branch.strip():
            parser.error("--target-branch cannot start or end with whitespace.")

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
