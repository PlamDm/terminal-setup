from __future__ import annotations

import argparse
import http.client
import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable


DEFAULT_URL = "https://git.swf.i.mercedes-benz.com"
REQUEST_TIMEOUT = 30
MAX_RETRIES = 3
RETRYABLE_STATUSES = {429, 500, 502, 503, 504}
ApiRequester = Callable[..., tuple[bytes, dict[str, str]]]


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
            sensitive_headers = {"private-token", "job-token", "authorization"}
            for header in list(redirected.headers):
                if header.casefold() in sensitive_headers:
                    redirected.remove_header(header)
            for header in list(redirected.unredirected_hdrs):
                if header.casefold() in sensitive_headers:
                    redirected.remove_header(header)
        return redirected


def _api_url(
    base_url: str,
    path: str,
    params: dict[str, str | int] | None = None,
) -> str:
    url = f"{base_url.rstrip('/')}/api/v4/{path.lstrip('/')}"
    query = urllib.parse.urlencode(params or {})
    return f"{url}?{query}" if query else url


def _make_request(
    base_url: str,
    token: str,
    auth_header: str,
    path: str,
    params: dict[str, str | int] | None = None,
    accept: str = "application/json",
    *,
    method: str = "GET",
    data: bytes | None = None,
    content_type: str | None = None,
) -> urllib.request.Request:
    headers = {
        auth_header: token,
        "Accept": accept,
        "User-Agent": "gitlab-pipeline-downloader/2.0",
    }
    if content_type:
        headers["Content-Type"] = content_type
    return urllib.request.Request(
        _api_url(base_url, path, params),
        data=data,
        headers=headers,
        method=method,
    )


def _retry_delay(attempt: int, retry_after: str | None = None) -> float:
    try:
        delay = float(retry_after) if retry_after else 0.5 * (2**attempt)
    except ValueError:
        delay = 0.5 * (2**attempt)
    return min(max(delay, 0.0), 15.0)


def _open_response(request: urllib.request.Request):
    for attempt in range(MAX_RETRIES + 1):
        try:
            opener = urllib.request.build_opener(GitLabRedirectHandler())
            return opener.open(request, timeout=REQUEST_TIMEOUT)
        except urllib.error.HTTPError as error:
            if error.code in RETRYABLE_STATUSES and attempt < MAX_RETRIES:
                delay = _retry_delay(attempt, error.headers.get("Retry-After"))
                error.close()
                time.sleep(delay)
                continue
            detail = error.read().decode("utf-8", errors="replace").strip()
            message = f"GitLab API request failed ({error.code})"
            if detail:
                message += f": {detail}"
            raise RuntimeError(message) from error
        except (urllib.error.URLError, OSError) as error:
            if attempt < MAX_RETRIES:
                time.sleep(_retry_delay(attempt))
                continue
            reason = getattr(error, "reason", error)
            raise RuntimeError(
                f"Could not connect to GitLab after {MAX_RETRIES + 1} attempts: {reason}"
            ) from error
    raise RuntimeError("GitLab API request failed after all retry attempts.")


def api_request(
    base_url: str,
    token: str,
    auth_header: str,
    path: str,
    params: dict[str, str | int] | None = None,
    accept: str = "application/json",
    *,
    method: str = "GET",
    data: bytes | None = None,
    content_type: str | None = None,
) -> tuple[bytes, dict[str, str]]:
    request = _make_request(
        base_url,
        token,
        auth_header,
        path,
        params,
        accept,
        method=method,
        data=data,
        content_type=content_type,
    )
    with _open_response(request) as response:
        try:
            payload = response.read()
        except (OSError, urllib.error.URLError, http.client.HTTPException) as error:
            raise RuntimeError(f"GitLab API response was interrupted: {error}") from error
        return payload, {key.lower(): value for key, value in response.headers.items()}


def api_json(
    base_url: str,
    token: str,
    auth_header: str,
    path: str,
    params: dict[str, str | int] | None = None,
    *,
    request_function: ApiRequester | None = None,
) -> object:
    requester = api_request if request_function is None else request_function
    payload, _ = requester(base_url, token, auth_header, path, params)
    return json.loads(payload)


def get_pages(
    base_url: str,
    token: str,
    auth_header: str,
    path: str,
    params: dict[str, str | int] | None = None,
    limit: int | None = None,
    *,
    request_function: ApiRequester | None = None,
) -> list[dict]:
    if limit is not None and limit < 1:
        raise ValueError("Page limit must be greater than zero.")
    requester = api_request if request_function is None else request_function
    result: list[dict] = []
    page = 1
    while True:
        request_params = dict(params or {})
        remaining = limit - len(result) if limit is not None else 100
        request_params.update({"per_page": min(100, remaining), "page": page})
        payload, headers = requester(
            base_url, token, auth_header, path, request_params
        )
        batch = json.loads(payload)
        if not isinstance(batch, list) or any(
            not isinstance(item, dict) for item in batch
        ):
            raise RuntimeError(f"Unexpected list response from {path}.")
        result.extend(batch)
        if limit is not None and len(result) >= limit:
            return result[:limit]
        next_page = headers.get("x-next-page", "")
        if not next_page:
            return result
        try:
            page = int(next_page)
        except ValueError as error:
            raise RuntimeError(f"Invalid pagination response from {path}.") from error


def token_details(args: argparse.Namespace) -> tuple[str, str]:
    variable = args.token_env
    if variable:
        token = os.environ.get(variable)
        header = "JOB-TOKEN" if variable == "CI_JOB_TOKEN" else "PRIVATE-TOKEN"
    else:
        token = ""
        header = "PRIVATE-TOKEN"
        for candidate in (
            "GITLAB_TOKEN",
            "PRIVATE_TOKEN",
            "CI_JOB_TOKEN",
            "GITHUB_TOKEN",
        ):
            token = os.environ.get(candidate, "")
            if token:
                header = "JOB-TOKEN" if candidate == "CI_JOB_TOKEN" else "PRIVATE-TOKEN"
                break
    if not token:
        if variable:
            raise RuntimeError(f"Environment variable {variable} is not set.")
        raise RuntimeError(
            "Set GITLAB_TOKEN, PRIVATE_TOKEN, or CI_JOB_TOKEN, or use --token-env."
        )
    return token, header
