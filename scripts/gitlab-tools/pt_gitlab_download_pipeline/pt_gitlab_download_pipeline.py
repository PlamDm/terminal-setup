#!/usr/bin/env python3
"""Select GitLab pipelines and download their jobs and artifacts."""

from __future__ import annotations

import argparse
import concurrent.futures
import fnmatch
import hashlib
import http.client
import json
import lzma
import os
import re
import shutil
import stat
import sys
import tempfile
import urllib.error
import urllib.parse
import webbrowser
import zipfile
import zlib
from datetime import datetime, timezone
from pathlib import Path

from pt_gitlab_api import (
    DEFAULT_URL,
    GitLabRedirectHandler,
    _make_request,
    _open_response,
    api_json as _gitlab_api_json,
    api_request as _gitlab_api_request,
    get_pages as _gitlab_get_pages,
    token_details,
)

DEFAULT_GROUP = "yangtze/zc"
ARTIFACT_ROOT = Path(__file__).resolve().parents[4] / "artifacts" / "gitlab"
ARTIFACT_EXTRACTION_MARKER = ".artifacts-extracted.json"
WINDOWS_RESERVED_DEVICE_NAMES = {
    "CON", "PRN", "AUX", "NUL",
    *(f"COM{number}" for number in range(1, 10)),
    *(f"LPT{number}" for number in range(1, 10)),
}
DOWNLOAD_CHUNK_SIZE = 1024 * 1024
DEFAULT_MAX_RESULTS = 100
DEFAULT_WORKERS = 4
PIPELINE_STATUSES = (
    "created", "waiting_for_resource", "preparing", "pending", "running",
    "success", "failed", "canceled", "skipped", "manual", "scheduled",
)
GROUPS = {
    "rl78": ["zc_rl78_appl", "zc_rl78_fbl"],
    "ZC_D": [
        "manifests", "testing", "zc_d_c0_appl", "zc_d_c0_bm", "zc_d_c0_fbl",
        "zc_d_c0_fbl_upd", "zc_d_c0_gi_blpa", "zc_d_c0_gi_hsm", "zc_d_c0_hsm",
        "zc_d_c0_hsm_upd", "zc_d_c1_appl", "zc_d_c1_bm", "zc_d_c1_fbl",
        "zc_d_c1_fbl_upd", "zc_d_c1_gi_blpa", "zc_d_c1_gi_hsm", "zc_d_c1_hsm",
        "zc_d_c1_hsm_upd", "zc_d_swt1", "zc_d_swt2",
    ],
    "ZC_F": [
        "manifests", "testing", "zc_f_c0_appl", "zc_f_c0_bm", "zc_f_c0_fbl",
        "zc_f_c0_fbl_upd", "zc_f_c0_gi_blpa", "zc_f_c0_gi_hsm", "zc_f_c0_hsm",
        "zc_f_c0_hsm_upd",
    ],
    "ZC_P": [
        "manifests", "testing", "zc_p_c0_appl", "zc_p_c0_bm", "zc_p_c0_fbl",
        "zc_p_c0_fbl_upd", "zc_p_c0_gi_blpa", "zc_p_c0_gi_hsm", "zc_p_c0_hsm",
        "zc_p_c0_hsm_upd",
    ],
    "ZC_R": [
        "manifests", "testing", "zc_r_c0_appl", "zc_r_c0_bm", "zc_r_c0_fbl",
        "zc_r_c0_fbl_upd", "zc_r_c0_gi_blpa", "zc_r_c0_gi_hsm", "zc_r_c0_hsm",
        "zc_r_c0_hsm_upd",
    ],
}


class SelectionCancelled(Exception):
    """Raised when the user closes a selection window without choosing."""


class ArgumentDefaultsRawDescriptionHelpFormatter(
    argparse.ArgumentDefaultsHelpFormatter,
    argparse.RawDescriptionHelpFormatter,
):
    pass


def api_request(
    base_url: str,
    token: str,
    auth_header: str,
    path: str,
    params: dict[str, str | int] | None = None,
    accept: str = "application/json",
) -> tuple[bytes, dict[str, str]]:
    return _gitlab_api_request(
        base_url,
        token,
        auth_header,
        path,
        params,
        accept,
    )


def api_download(
    base_url: str,
    token: str,
    auth_header: str,
    path: str,
    destination: Path,
    accept: str = "application/octet-stream",
) -> int:
    request = _make_request(base_url, token, auth_header, path, accept=accept)
    partial_path = destination.with_name(destination.name + ".part")
    size = 0
    try:
        with _open_response(request) as response, partial_path.open("wb") as file:
            while True:
                try:
                    chunk = response.read(DOWNLOAD_CHUNK_SIZE)
                except (
                    OSError,
                    urllib.error.URLError,
                    http.client.HTTPException,
                ) as error:
                    raise RuntimeError(
                        f"GitLab download response was interrupted: {error}"
                    ) from error
                if not chunk:
                    break
                file.write(chunk)
                size += len(chunk)
            content_length = response.headers.get("Content-Length")
            if content_length is not None:
                try:
                    expected_size = int(content_length)
                except ValueError as error:
                    raise RuntimeError(
                        "GitLab returned an invalid Content-Length header."
                    ) from error
                if size != expected_size:
                    raise RuntimeError(
                        f"Incomplete GitLab download: expected {expected_size} "
                        f"bytes, received {size}."
                    )
        partial_path.replace(destination)
        return size
    finally:
        partial_path.unlink(missing_ok=True)


def api_json(
    base_url: str,
    token: str,
    auth_header: str,
    path: str,
    params: dict[str, str | int] | None = None,
) -> object:
    return _gitlab_api_json(
        base_url,
        token,
        auth_header,
        path,
        params,
        request_function=api_request,
    )


def get_pages(
    base_url: str,
    token: str,
    auth_header: str,
    path: str,
    params: dict[str, str | int] | None = None,
    limit: int | None = None,
) -> list[dict]:
    return _gitlab_get_pages(
        base_url,
        token,
        auth_header,
        path,
        params,
        limit,
        request_function=api_request,
    )


def safe_name(value: str) -> str:
    cleaned = re.sub(r'[<>:"/\\|?*]+', "_", value).strip(" .")
    return cleaned or "unnamed"


def ref_folder_name(
    kind: str,
    ref: str | None,
    commit: str,
) -> str:
    commit_token = re.sub(r"[^A-Za-z0-9]+", "", commit)[:12] or "unknown"
    if not ref:
        return f"c-{commit_token}"

    kind_token = {"branch": "b", "tag": "t"}.get(kind, "r")
    slug = re.sub(r"[^\w.-]+", "-", ref, flags=re.UNICODE).strip(" .-_")
    slug = slug or "ref"
    digest = hashlib.sha256(f"{kind}\0{ref}".encode("utf-8")).hexdigest()[:8]
    return f"{kind_token}-{slug}-{digest}-c{commit_token}"


def search_score(text: str, raw_query: str) -> tuple[int, int, int] | None:
    """Score a case-insensitive AND/fuzzy query; * enables wildcard matching."""
    normalized_text = text.casefold()
    query = raw_query.strip().casefold()
    if not query:
        return (0, 0, 0)

    if "*" in query:
        pattern = re.escape(query).replace(r"\*", ".*")
        match = re.search(pattern, normalized_text)
        if match is None:
            return None
        return 5, -match.start(), -(match.end() - match.start())

    total_quality = 0
    total_position = 0
    total_gaps = 0
    for term in query.split():
        position = normalized_text.find(term)
        if position >= 0:
            is_word_start = (
                position == 0 or not normalized_text[position - 1].isalnum()
            )
            quality = 5 if normalized_text == term else 4 if is_word_start else 3
            total_quality += quality
            total_position += position
            continue

        if len(term) < 3:
            return None
        positions: list[int] = []
        cursor = 0
        for character in term:
            position = normalized_text.find(character, cursor)
            if position < 0:
                return None
            positions.append(position)
            cursor = position + 1
        total_quality += 1
        total_position += positions[0]
        total_gaps += positions[-1] - positions[0] + 1 - len(term)

    return total_quality, -total_position, -total_gaps


def picker(
    title: str,
    items: list[object],
    labels: list[str],
    multiple: bool = False,
    link_url: str | None = None,
) -> list[int]:
    try:
        import tkinter as tk
        from tkinter import messagebox, ttk
    except ImportError as error:
        raise RuntimeError("Tkinter is required for the selection window.") from error

    if not items:
        raise RuntimeError(f"No entries available for {title}.")
    if len(items) != len(labels):
        raise ValueError("Picker items and labels must have the same length.")

    try:
        root = tk.Tk()
    except tk.TclError as error:
        raise RuntimeError(f"Could not open the selection window: {error}") from error
    root.title(title)
    root.geometry("980x640")
    root.minsize(680, 480)
    result: list[int] = []
    query = tk.StringVar()
    status = tk.StringVar()
    selected_indices: set[int] = set()
    visible: list[int] = []
    active_item: int | None = None

    style = ttk.Style(root)
    if "vista" in style.theme_names():
        style.theme_use("vista")
    elif "clam" in style.theme_names():
        style.theme_use("clam")
    style.configure("PickerTitle.TLabel", font=("Segoe UI", 16, "bold"))
    style.configure("PickerHint.TLabel", foreground="#586174")
    style.configure("PickerLink.TLabel", foreground="#0563c1")

    frame = ttk.Frame(root, padding=(18, 14, 18, 14))
    frame.pack(fill=tk.BOTH, expand=True)
    ttk.Label(frame, text=title, style="PickerTitle.TLabel").pack(anchor=tk.W)
    ttk.Label(
        frame,
        text=(
            "Search (* wildcards); Up/Down navigate; Enter selects."
            if not multiple
            else (
                "Search (* wildcards); Up/Down navigate; Space toggles; Enter selects."
            )
        ),
        style="PickerHint.TLabel",
    ).pack(anchor=tk.W, pady=(3, 12))

    if link_url:
        link = ttk.Label(
            frame,
            text="Open pipeline in browser",
            cursor="hand2",
            font=("Segoe UI", 10, "underline"),
            style="PickerLink.TLabel",
        )
        link.pack(anchor=tk.W, pady=(0, 10))
        link.bind("<Button-1>", lambda _: webbrowser.open(link_url))

    search = ttk.Entry(frame, textvariable=query, font=("Segoe UI", 11))
    search.pack(fill=tk.X, pady=(0, 10))

    list_frame = ttk.Frame(frame)
    list_frame.pack(fill=tk.BOTH, expand=True)
    listbox = tk.Listbox(
        list_frame,
        selectmode=tk.EXTENDED if multiple else tk.SINGLE,
        activestyle="dotbox",
        font=("Segoe UI", 10),
        exportselection=False,
        borderwidth=1,
        relief=tk.SOLID,
        selectbackground="#2f6fbd",
        selectforeground="white",
    )
    scrollbar = ttk.Scrollbar(list_frame, orient=tk.VERTICAL, command=listbox.yview)
    listbox.configure(yscrollcommand=scrollbar.set)
    listbox.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)
    scrollbar.pack(side=tk.RIGHT, fill=tk.Y)

    ttk.Label(frame, textvariable=status, style="PickerHint.TLabel").pack(
        anchor=tk.W, pady=(8, 10)
    )

    buttons = ttk.Frame(frame)
    buttons.pack(fill=tk.X)

    def update_status() -> None:
        if multiple:
            status.set(
                f"{len(selected_indices)} selected | "
                f"{len(visible)} shown of {len(items)}"
            )
        else:
            status.set(f"{len(visible)} shown of {len(items)}")

    def focus_window() -> None:
        root.lift()
        search.focus_set()

    root.after_idle(focus_window)

    def selection_changed(_: object = None) -> None:
        nonlocal active_item
        if multiple:
            if visible:
                active_row = listbox.index(tk.ACTIVE)
                if active_row < len(visible):
                    active_item = visible[active_row]
            selected_indices.difference_update(visible)
            selected_indices.update(
                visible[row] for row in listbox.curselection()
            )
        else:
            selected_indices.clear()
            selected = listbox.curselection()
            if selected:
                selected_indices.add(visible[selected[0]])
                active_item = visible[selected[0]]
        update_status()

    def refresh(*_: object) -> None:
        nonlocal active_item, visible
        selected_indices.update(visible[row] for row in listbox.curselection())
        search_text = query.get()
        ranked: list[tuple[tuple[int, int, int], int]] = []
        for index, label in enumerate(labels):
            score = search_score(label, search_text)
            if score is not None:
                ranked.append((score, index))
        ranked.sort(key=lambda item: item[0], reverse=True)
        visible = [index for _, index in ranked]
        listbox.delete(0, tk.END)
        for index in visible:
            listbox.insert(tk.END, labels[index])
        if multiple:
            for row, index in enumerate(visible):
                if index in selected_indices:
                    listbox.selection_set(row)
            if visible:
                if active_item is None or active_item not in visible:
                    active_item = next(
                        (index for index in visible if index in selected_indices),
                        visible[0],
                    )
                listbox.activate(visible.index(active_item))
            else:
                active_item = None
        elif visible:
            selected_index = next(
                (index for index in visible if index in selected_indices),
                visible[0],
            )
            selected_indices.clear()
            selected_indices.add(selected_index)
            listbox.selection_set(visible.index(selected_index))
            listbox.activate(visible.index(selected_index))
            active_item = selected_index
        else:
            selected_indices.clear()
            active_item = None
        update_status()

    def accept() -> None:
        selection_changed()
        if multiple:
            selected = sorted(selected_indices)
        else:
            selected = sorted(selected_indices)[:1]
        if not selected:
            messagebox.showwarning("Selection required", "Select at least one entry.")
            return
        result.extend(selected)
        root.destroy()

    def cancel() -> None:
        root.destroy()

    def select_visible() -> None:
        nonlocal active_item
        for row, index in enumerate(visible):
            selected_indices.add(index)
            listbox.selection_set(row)
        if visible:
            active_item = visible[0]
            listbox.activate(0)
        update_status()

    def clear_selection() -> None:
        selected_indices.clear()
        listbox.selection_clear(0, tk.END)
        update_status()

    def move_selection(event: object) -> str:
        nonlocal active_item
        if not visible:
            return "break"
        current = visible.index(active_item) if active_item in visible else 0
        if getattr(event, "keysym", "") == "Down":
            next_index = min(current + 1, len(visible) - 1)
        else:
            next_index = max(current - 1, 0)
        active_item = visible[next_index]
        listbox.activate(next_index)
        listbox.see(next_index)
        if not multiple:
            listbox.selection_clear(0, tk.END)
            listbox.selection_set(next_index)
            selection_changed()
        listbox.focus_set()
        return "break"

    def toggle_active(_: object = None) -> str:
        if not multiple or active_item is None or active_item not in visible:
            return "break"
        row = visible.index(active_item)
        if active_item in selected_indices:
            selected_indices.remove(active_item)
            listbox.selection_clear(row)
        else:
            selected_indices.add(active_item)
            listbox.selection_set(row)
        update_status()
        return "break"

    query.trace_add("write", refresh)
    listbox.bind("<<ListboxSelect>>", selection_changed)
    listbox.bind("<Double-Button-1>", lambda _: accept() if not multiple else None)
    listbox.bind("<Up>", move_selection)
    listbox.bind("<Down>", move_selection)
    listbox.bind("<Return>", lambda _: accept())
    listbox.bind("<Escape>", lambda _: cancel())
    search.bind("<Return>", lambda _: accept())
    search.bind("<Up>", move_selection)
    search.bind("<Down>", move_selection)
    search.bind("<Escape>", lambda _: cancel())
    if multiple:
        listbox.bind("<space>", toggle_active)
        listbox.bind("<Control-space>", toggle_active)
        search.bind("<Control-space>", toggle_active)
    listbox.bind("<Control-a>", lambda _: select_visible() if multiple else None)
    listbox.bind("<Control-A>", lambda _: select_visible() if multiple else None)
    root.protocol("WM_DELETE_WINDOW", cancel)
    if multiple:
        ttk.Button(buttons, text="Select visible", command=select_visible).pack(
            side=tk.LEFT
        )
        ttk.Button(buttons, text="Clear selection", command=clear_selection).pack(
            side=tk.LEFT, padx=(8, 0)
        )
    ttk.Button(buttons, text="Cancel", command=cancel).pack(side=tk.RIGHT)
    ttk.Button(buttons, text="Select", command=accept).pack(
        side=tk.RIGHT, padx=(0, 8)
    )
    refresh()
    root.mainloop()
    if not result:
        raise SelectionCancelled("Selection cancelled.")
    return result


def choose_group() -> str:
    names = list(GROUPS)
    labels = [f"{name} ({len(GROUPS[name])} projects)" for name in names]
    return names[picker("Select subgroup", names, labels)[0]]


def choose_project(group: str) -> str:
    projects = GROUPS[group]
    return projects[picker(f"Select project in {group}", projects, projects)[0]]


def project_path(group: str, project: str) -> str:
    group_slug = group.casefold()
    return f"{DEFAULT_GROUP}/{group_slug}/{project}"


def parse_pipeline_url(
    value: str,
) -> tuple[str, str, str, int] | None:
    parsed = urllib.parse.urlsplit(value)
    path = urllib.parse.unquote(parsed.path)
    if "/-/pipelines/" not in path:
        return None
    if parsed.scheme not in {"http", "https"} or not parsed.netloc:
        raise ValueError("A pipeline URL must be an absolute HTTP or HTTPS URL.")
    if parsed.username is not None or parsed.password is not None:
        raise ValueError("Pipeline URLs must not contain credentials.")

    match = re.fullmatch(
        r"/(?P<project_path>.+)/-/pipelines/(?P<pipeline_id>[0-9]+)/?",
        path,
    )
    if match is None:
        raise ValueError("Pipeline URL must end with /-/pipelines/<pipeline-id>.")

    project_parts = match.group("project_path").split("/")
    group_parts = DEFAULT_GROUP.split("/")
    if (
        len(project_parts) != len(group_parts) + 2
        or project_parts[:len(group_parts)] != group_parts
    ):
        raise ValueError(
            f"Pipeline URL must point to a project under '{DEFAULT_GROUP}'."
        )

    requested_group = project_parts[len(group_parts)]
    requested_project = project_parts[-1]
    group = next(
        (name for name in GROUPS if name.casefold() == requested_group.casefold()),
        None,
    )
    if group is None:
        raise ValueError(f"Unknown subgroup '{requested_group}' in pipeline URL.")

    project = next(
        (
            item for item in GROUPS[group]
            if item.casefold() == requested_project.casefold()
        ),
        None,
    )
    if project is None:
        raise ValueError(
            f"Project '{requested_project}' is not listed under subgroup '{group}'."
        )

    pipeline_id = int(match.group("pipeline_id"))
    if pipeline_id < 1:
        raise ValueError("Pipeline ID must be a positive integer.")
    return f"{parsed.scheme}://{parsed.netloc}", group, project, pipeline_id


def pipeline_label(pipeline: dict) -> str:
    pipeline_id = pipeline.get("id", "?")
    status = pipeline.get("status") or "unknown"
    ref = pipeline.get("ref") or "detached"
    sha = str(pipeline.get("sha") or "")[:12]
    updated = pipeline.get("updated_at") or pipeline.get("created_at") or ""
    return f"#{pipeline_id} | {status} | {ref} | {sha} | {updated}"


def choose_ref(
    base_url: str,
    token: str,
    auth_header: str,
    project_id: str,
    max_results: int = DEFAULT_MAX_RESULTS,
    status: str | None = None,
    updated_after: str | None = None,
    updated_before: str | None = None,
) -> tuple[str | None, str | None, str | None]:
    filter_names = [
        "Branch",
        "Tag",
        "Commit",
        "Enter branch manually",
        "Enter commit manually",
    ]
    choice = picker("Pipeline filter", filter_names, filter_names)[0]
    encoded = urllib.parse.quote(project_id, safe="")

    if choice == 0:
        refs = get_pages(
            base_url, token, auth_header,
            f"projects/{encoded}/repository/branches",
            limit=max_results,
        )
        label = "branch"
    elif choice == 1:
        refs = get_pages(
            base_url, token, auth_header,
            f"projects/{encoded}/repository/tags",
            limit=max_results,
        )
        label = "tag"
    elif choice == 2:
        params: dict[str, str | int] = {
            "order_by": "updated_at",
            "sort": "desc",
        }
        if status:
            params["status"] = status
        if updated_after:
            params["updated_after"] = updated_after
        if updated_before:
            params["updated_before"] = updated_before
        pipelines = get_pages(
            base_url, token, auth_header, f"projects/{encoded}/pipelines",
            params,
            limit=max_results,
        )
        if not pipelines:
            raise RuntimeError("No pipelines were found for this project.")
        pipeline_labels = [pipeline_label(pipeline) for pipeline in pipelines]
        selected = pipelines[
            picker(
                f"Select commit (up to {max_results}; most recent first)",
                pipelines,
                pipeline_labels,
            )[0]
        ]
        return None, None, selected.get("sha")
    elif choice == 3:
        branch = input("Enter branch name: ").strip()
        if not branch:
            raise ValueError("Branch name cannot be empty.")
        return "branch", branch, None
    else:
        commit = input("Enter commit SHA: ").strip()
        if not commit:
            raise ValueError("Commit SHA cannot be empty.")
        return None, None, commit

    if not refs:
        raise RuntimeError(f"No {label}s were found for this project.")
    ref_labels = [str(ref.get("name", "")) for ref in refs]
    selected = refs[
        picker(
            f"Select {label} (up to {max_results})",
            refs,
            ref_labels,
        )[0]
    ]
    return label, selected.get("name"), None


def choose_pipeline(
    base_url: str,
    token: str,
    auth_header: str,
    project_id: str,
    ref_kind: str | None,
    ref: str | None,
    sha: str | None,
    status: str | None = None,
    updated_after: str | None = None,
    updated_before: str | None = None,
    max_results: int = DEFAULT_MAX_RESULTS,
) -> dict:
    encoded = urllib.parse.quote(project_id, safe="")
    params: dict[str, str | int] = {"order_by": "updated_at", "sort": "desc"}
    if ref:
        params["ref"] = ref
    if sha:
        params["sha"] = sha
    if status:
        params["status"] = status
    if updated_after:
        params["updated_after"] = updated_after
    if updated_before:
        params["updated_before"] = updated_before
    pipelines = get_pages(
        base_url, token, auth_header, f"projects/{encoded}/pipelines", params,
        limit=max_results,
    )
    if not pipelines:
        raise RuntimeError("No pipelines matched the selected criteria.")
    if len(pipelines) == 1:
        return pipelines[0]

    pipeline_labels = [pipeline_label(pipeline) for pipeline in pipelines]
    return pipelines[
        picker(
            f"Select pipeline (up to {max_results}; most recent first)",
            pipelines,
            pipeline_labels,
        )[0]
    ]


def select_job_scope(jobs: list[dict], pipeline_url: str | None = None) -> list[dict]:
    groups: dict[str, list[dict]] = {}
    for job in jobs:
        groups.setdefault(str(job.get("stage") or "ungrouped"), []).append(job)
    scope_items = ["All jobs", "Select batch(es)", "Select specific job(s)"]
    choice = picker(
        "Download scope",
        scope_items,
        scope_items,
        link_url=pipeline_url,
    )[0]
    if choice == 0:
        return jobs

    names = list(groups)
    batch_labels = [f"{name} ({len(groups[name])} jobs)" for name in names]
    if choice == 1:
        selected_indexes = picker("Select batch(es)", names, batch_labels, multiple=True)
        selected_names = {names[index] for index in selected_indexes}
        return [job for job in jobs if (job.get("stage") or "ungrouped") in selected_names]

    job_labels = [
        f"#{job.get('id')} | {job.get('stage') or 'ungrouped'} | "
        f"{job.get('name')} | {job.get('status')}"
        for job in jobs
    ]
    selected_indexes = picker("Select job(s)", jobs, job_labels, multiple=True)
    return [jobs[index] for index in selected_indexes]


def _matches_filter(value: str, pattern: str) -> bool:
    value = value.casefold()
    pattern = pattern.casefold()
    if any(character in pattern for character in "*?["):
        return fnmatch.fnmatchcase(value, pattern)
    return pattern in value


def filter_jobs(
    jobs: list[dict],
    stages: list[str] | None = None,
    name_patterns: list[str] | None = None,
) -> list[dict]:
    stages = stages or []
    name_patterns = name_patterns or []
    return [
        job
        for job in jobs
        if (
            not stages
            or any(
                _matches_filter(str(job.get("stage") or "ungrouped"), pattern)
                for pattern in stages
            )
        )
        and (
            not name_patterns
            or any(
                _matches_filter(str(job.get("name") or ""), pattern)
                for pattern in name_patterns
            )
        )
    ]


def write_json(path: Path, value: object) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary_path = path.with_name(f".{path.name}.tmp")
    try:
        temporary_path.write_text(
            json.dumps(value, indent=2) + "\n",
            encoding="utf-8",
        )
        temporary_path.replace(path)
    finally:
        temporary_path.unlink(missing_ok=True)


def write_shortcut(folder: Path, name: str, url: str) -> None:
    folder.mkdir(parents=True, exist_ok=True)
    (folder / f"{safe_name(name)}.url").write_text(
        "[InternetShortcut]\n"
        f"URL={url}\n"
        "IconIndex=0\n",
        encoding="utf-8",
    )


def artifact_extraction_complete(
    marker_path: Path,
    job_id: str,
    artifact_name: str,
) -> bool:
    if marker_path.is_symlink():
        raise RuntimeError(f"Artifact extraction marker is a symbolic link: {marker_path}")
    if not marker_path.exists():
        return False
    if not marker_path.is_file():
        raise RuntimeError(f"Artifact extraction marker is not a file: {marker_path}")
    try:
        marker = json.loads(marker_path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        raise RuntimeError(
            f"Could not read artifact extraction marker {marker_path}: {error}"
        ) from error
    if not isinstance(marker, dict):
        raise RuntimeError(f"Invalid artifact extraction marker: {marker_path}")
    return (
        marker.get("job_id") == job_id
        and marker.get("artifact_name") == artifact_name
    )


def extract_artifact_archive(
    archive_path: Path,
    destination: Path,
    reserved_names: set[str],
) -> None:
    root = destination.resolve()
    extracted: list[tuple[zipfile.ZipInfo, Path, bool]] = []
    seen_paths: dict[str, bool] = {}

    try:
        with zipfile.ZipFile(archive_path) as archive:
            for info in archive.infolist():
                member_name = info.filename.replace("\\", "/")
                if not member_name or member_name.startswith("/"):
                    raise RuntimeError(
                        f"Archive contains an absolute or empty path: {info.filename!r}"
                    )

                raw_parts = member_name.split("/")
                if any(part == ".." for part in raw_parts):
                    raise RuntimeError(
                        f"Archive contains a parent-directory path: {info.filename!r}"
                    )
                parts = [part for part in raw_parts if part not in {"", "."}]
                if not parts:
                    continue
                for part in parts:
                    if (
                        part.endswith((" ", "."))
                        or any(
                            ord(character) < 32 or character in '<>:"\\|?*'
                            for character in part
                        )
                    ):
                        raise RuntimeError(
                            f"Archive contains an invalid Windows path: {info.filename!r}"
                        )
                    device_name = part.split(".", 1)[0].rstrip(" .").upper()
                    if device_name in WINDOWS_RESERVED_DEVICE_NAMES:
                        raise RuntimeError(
                            f"Archive contains a reserved Windows path: {info.filename!r}"
                        )
                if parts[0].casefold() in reserved_names:
                    raise RuntimeError(
                        f"Archive would overwrite downloader metadata: {info.filename!r}"
                    )

                mode_type = stat.S_IFMT(info.external_attr >> 16)
                if mode_type == stat.S_IFLNK:
                    raise RuntimeError(
                        f"Archive contains an unsupported symbolic link: {info.filename!r}"
                    )
                if mode_type not in {0, stat.S_IFREG, stat.S_IFDIR}:
                    raise RuntimeError(
                        f"Archive contains an unsupported special file: {info.filename!r}"
                    )
                is_directory = member_name.endswith("/") or mode_type == stat.S_IFDIR
                if mode_type == stat.S_IFREG and is_directory:
                    raise RuntimeError(
                        f"Archive has inconsistent file metadata: {info.filename!r}"
                    )

                path_key = "/".join(parts).casefold()
                if path_key in seen_paths:
                    if is_directory and seen_paths[path_key]:
                        continue
                    raise RuntimeError(
                        f"Archive contains a duplicate path: {info.filename!r}"
                    )
                for index in range(1, len(parts)):
                    parent_key = "/".join(parts[:index]).casefold()
                    if seen_paths.get(parent_key) is False:
                        raise RuntimeError(
                            f"Archive uses a file as a directory: {info.filename!r}"
                        )
                if not is_directory and any(
                    seen_path.startswith(f"{path_key}/")
                    for seen_path in seen_paths
                ):
                    raise RuntimeError(
                        f"Archive uses a directory as a file: {info.filename!r}"
                    )
                seen_paths[path_key] = is_directory

                target = destination.joinpath(*parts)
                current = destination
                for part in parts:
                    current = current / part
                    if current.is_symlink():
                        raise RuntimeError(
                            f"Archive path traverses a symbolic link: {info.filename!r}"
                        )
                    if not current.resolve(strict=False).is_relative_to(root):
                        raise RuntimeError(
                            f"Archive path escapes the job folder: {info.filename!r}"
                        )
                extracted.append((info, target, is_directory))

            for info, target, is_directory in extracted:
                if is_directory:
                    if target.is_symlink() or (
                        target.exists() and not target.is_dir()
                    ):
                        raise RuntimeError(
                            f"Archive directory conflicts with an existing file: {info.filename!r}"
                        )
                    target.mkdir(parents=True, exist_ok=True)
                    continue

                target.parent.mkdir(parents=True, exist_ok=True)
                if target.is_symlink() or target.is_dir():
                    raise RuntimeError(
                        f"Archive file conflicts with an existing directory: {info.filename!r}"
                    )
                temporary_path: Path | None = None
                try:
                    with tempfile.NamedTemporaryFile(
                        mode="wb",
                        dir=target.parent,
                        prefix=".pd-artifact-",
                        suffix=".part",
                        delete=False,
                    ) as temporary_file:
                        temporary_path = Path(temporary_file.name)
                        with archive.open(info) as archive_file:
                            shutil.copyfileobj(archive_file, temporary_file)
                    if temporary_path is None:
                        raise RuntimeError("Could not create a temporary extraction file.")
                    os.replace(temporary_path, target)
                finally:
                    if temporary_path is not None:
                        temporary_path.unlink(missing_ok=True)
    except RuntimeError as error:
        raise RuntimeError(
            f"Could not extract artifact archive '{archive_path.name}': {error}"
        ) from error
    except (
        OSError,
        zipfile.BadZipFile,
        zipfile.LargeZipFile,
        NotImplementedError,
        EOFError,
        zlib.error,
        lzma.LZMAError,
    ) as error:
        raise RuntimeError(
            f"Could not extract artifact archive '{archive_path.name}': {error}"
        ) from error


def download_job(
    base_url: str,
    token: str,
    auth_header: str,
    project_id: str,
    job: dict,
    output: Path,
    download_traces: bool,
    force: bool,
    project_url: str,
) -> dict:
    job_id = str(job["id"])
    job_dir = output / f"j{job_id}"
    job_dir.mkdir(parents=True, exist_ok=True)
    write_json(job_dir / "job.json", job)
    write_shortcut(
        job_dir,
        "job",
        f"{project_url}/-/jobs/{urllib.parse.quote(job_id)}",
    )
    trace_path = job_dir / "trace.log"
    trace_error_path = job_dir / "trace.error.txt"
    artifact_error_path = job_dir / "artifacts.error.txt"
    result = {
        "id": job_id,
        "name": job.get("name"),
        "status": job.get("status"),
        "trace": False,
        "trace_status": "disabled" if not download_traces else "pending",
        "artifacts": False,
        "artifacts_status": "unavailable",
        "errors": [],
    }
    encoded = urllib.parse.quote(project_id, safe="")

    if download_traces and trace_path.is_file() and not force:
        trace_error_path.unlink(missing_ok=True)
        result["trace"] = True
        result["trace_status"] = "skipped"
    elif download_traces:
        trace_error_path.unlink(missing_ok=True)
        try:
            api_download(
                base_url, token, auth_header,
                f"projects/{encoded}/jobs/{job_id}/trace",
                trace_path,
                accept="text/plain",
            )
        except RuntimeError as error:
            result["trace_status"] = "failed"
            result["errors"].append({"resource": "trace", "message": str(error)})
            trace_error_path.write_text(str(error) + "\n", encoding="utf-8")
        else:
            result["trace"] = True
            result["trace_status"] = "downloaded"

    artifact_name = (job.get("artifacts_file") or {}).get("filename")
    if artifact_name:
        artifact_path = job_dir / safe_name(artifact_name)
        marker_path = job_dir / ARTIFACT_EXTRACTION_MARKER
        try:
            if artifact_path.is_symlink():
                raise RuntimeError(
                    f"Artifact archive path is a symbolic link: {artifact_path}"
                )
            if artifact_path.exists() and not artifact_path.is_file():
                raise RuntimeError(
                    f"Artifact archive path is not a file: {artifact_path}"
                )
            if marker_path.is_symlink():
                raise RuntimeError(
                    f"Artifact extraction marker is a symbolic link: {marker_path}"
                )
            if artifact_path.name.casefold() in {
                marker_path.name.casefold(),
                f".{marker_path.name}.tmp".casefold(),
            }:
                raise RuntimeError(
                    f"Artifact filename conflicts with extraction metadata: "
                    f"{artifact_path.name}"
                )

            artifact_error_path.unlink(missing_ok=True)
            if (
                not force
                and not artifact_path.is_file()
                and artifact_extraction_complete(
                    marker_path,
                    job_id,
                    str(artifact_name),
                )
            ):
                result["artifacts"] = True
                result["artifacts_status"] = "skipped"
            else:
                downloaded = False
                if force or not artifact_path.is_file():
                    api_download(
                        base_url, token, auth_header,
                        f"projects/{encoded}/jobs/{job_id}/artifacts",
                        artifact_path,
                    )
                    downloaded = True
                reserved_names = {
                    "job.json",
                    "job.url",
                    "trace.log",
                    "trace.error.txt",
                    "artifacts.error.txt",
                    artifact_path.name.casefold(),
                    marker_path.name.casefold(),
                    f".{marker_path.name}.tmp".casefold(),
                }
                extract_artifact_archive(
                    artifact_path,
                    job_dir,
                    reserved_names,
                )
                write_json(
                    marker_path,
                    {
                        "job_id": job_id,
                        "artifact_name": str(artifact_name),
                    },
                )
                result["artifacts"] = True
                result["artifacts_status"] = (
                    "downloaded" if downloaded else "extracted"
                )
                try:
                    artifact_path.unlink()
                except OSError as error:
                    result["artifacts_status"] = "failed"
                    result["errors"].append(
                        {"resource": "artifacts", "message": str(error)}
                    )
                    artifact_error_path.write_text(
                        str(error) + "\n",
                        encoding="utf-8",
                    )
        except (RuntimeError, OSError) as error:
            result["artifacts_status"] = "failed"
            result["errors"].append({"resource": "artifacts", "message": str(error)})
            artifact_error_path.write_text(
                str(error) + "\n",
                encoding="utf-8",
            )
    return result


def positive_int(value: str) -> int:
    try:
        number = int(value)
    except ValueError as error:
        raise argparse.ArgumentTypeError("must be a positive integer") from error
    if number < 1:
        raise argparse.ArgumentTypeError("must be a positive integer")
    return number


def parse_iso_datetime(value: str) -> datetime:
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError as error:
        raise argparse.ArgumentTypeError(
            "must be an ISO-8601 date or datetime"
        ) from error
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed.astimezone(timezone.utc)


def format_iso_datetime(value: datetime) -> str:
    return value.isoformat().replace("+00:00", "Z")


def open_output_folder(path: Path) -> None:
    if os.name != "nt":
        raise RuntimeError("Opening the output folder is only supported on Windows.")
    os.startfile(str(path))  # type: ignore[attr-defined]


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Search GitLab pipelines and download selected job traces and artifacts.",
        formatter_class=ArgumentDefaultsRawDescriptionHelpFormatter,
        epilog=(
            "Examples:\n"
            "  pt_gitlab_download_pipeline "
            "https://gitlab.example/yangtze/zc/zc_f/manifests/-/pipelines/123\n"
            "  pt_gitlab_download_pipeline --subgroup ZC_D --project manifests "
            "--branch main --status failed\n"
            "  pt_gitlab_download_pipeline --subgroup ZC_D --project manifests "
            "--pipeline 25412725 --all-jobs --workers 6\n"
            "  pt_gitlab_download_pipeline --subgroup ZC_D --project manifests "
            "--branch main --stage build --job-name '*bazel*'"
        ),
    )
    parser.add_argument(
        "pipeline_url",
        nargs="?",
        default=argparse.SUPPRESS,
        metavar="PIPELINE_URL",
        help="GitLab pipeline URL; open the download selector for that pipeline",
    )
    parser.add_argument(
        "--url",
        default=argparse.SUPPRESS,
        help=(
            "GitLab instance base URL or full pipeline URL "
            f"(default: {DEFAULT_URL})"
        ),
    )
    parser.add_argument(
        "--subgroup",
        help="Subgroup name, e.g. ZC_D; required with direct pipeline/ref filters",
    )
    parser.add_argument("--project", help="Project name within the selected subgroup")
    parser.add_argument(
        "--pipeline",
        type=positive_int,
        metavar="ID",
        help="Download a specific pipeline by ID without searching pipeline history",
    )
    parser.add_argument("--branch", help="Filter pipelines by branch name")
    parser.add_argument("--tag", help="Filter pipelines by tag name")
    parser.add_argument("--commit", help="Filter pipelines by full or abbreviated SHA")
    parser.add_argument(
        "--status",
        choices=PIPELINE_STATUSES,
        help="Filter pipelines by GitLab status",
    )
    parser.add_argument(
        "--updated-after",
        type=parse_iso_datetime,
        metavar="ISO_DATETIME",
        help="Only show pipelines updated after this ISO-8601 date/time",
    )
    parser.add_argument(
        "--updated-before",
        type=parse_iso_datetime,
        metavar="ISO_DATETIME",
        help="Only show pipelines updated before this ISO-8601 date/time",
    )
    parser.add_argument(
        "--max-results",
        type=positive_int,
        default=DEFAULT_MAX_RESULTS,
        help="Maximum refs or matching pipelines to load",
    )
    parser.add_argument(
        "--job-name",
        action="append",
        default=[],
        metavar="PATTERN",
        help="Filter jobs by case-insensitive name substring or glob; repeatable",
    )
    parser.add_argument(
        "--stage",
        action="append",
        default=[],
        metavar="PATTERN",
        help="Filter jobs by case-insensitive stage substring or glob; repeatable",
    )
    parser.add_argument(
        "--all-jobs",
        action="store_true",
        help="Download every job without opening the job selector",
    )
    parser.add_argument(
        "--workers",
        type=positive_int,
        default=DEFAULT_WORKERS,
        help="Number of jobs to download concurrently (1-32)",
    )
    parser.add_argument("--token-env", help="Environment variable containing the GitLab token")
    parser.add_argument("--output", type=Path, default=ARTIFACT_ROOT)
    parser.add_argument("--no-traces", action="store_true", help="Skip job trace downloads")
    parser.add_argument("--force", action="store_true", help="Redownload existing files")
    parser.add_argument(
        "--open-output",
        action="store_true",
        help="Open the output folder in File Explorer when downloads finish",
    )
    args = parser.parse_args()

    pipeline_url = getattr(args, "pipeline_url", None)
    explicit_url = getattr(args, "url", None)
    if pipeline_url is not None and explicit_url is not None:
        parser.error("Provide the pipeline URL positionally or with --url, not both.")
    supplied_url = (
        pipeline_url
        if pipeline_url is not None
        else explicit_url
    )
    pipeline_details = None
    if supplied_url is not None:
        try:
            pipeline_details = parse_pipeline_url(supplied_url)
        except ValueError as error:
            parser.error(str(error))
    if pipeline_url is not None and pipeline_details is None:
        parser.error("The positional argument must be a complete GitLab pipeline URL.")
    if pipeline_details is not None:
        if any(
            value is not None
            for value in (
                args.subgroup,
                args.project,
                args.pipeline,
                args.branch,
                args.tag,
                args.commit,
                args.status,
                args.updated_after,
                args.updated_before,
            )
        ):
            parser.error(
                "A pipeline URL cannot be combined with project or pipeline filters."
            )
        args.url, args.subgroup, args.project, args.pipeline = pipeline_details
    else:
        args.url = DEFAULT_URL if explicit_url is None else explicit_url

    filters = [args.branch, args.tag, args.commit]
    if sum(value is not None for value in filters) > 1:
        parser.error("Use only one of --branch, --tag, or --commit.")
    if args.workers > 32:
        parser.error("--workers must be between 1 and 32.")
    if args.pipeline and (
        any(filters)
        or args.status
        or args.updated_after
        or args.updated_before
    ):
        parser.error("--pipeline cannot be combined with pipeline search filters.")
    if args.all_jobs and (args.stage or args.job_name):
        parser.error("--all-jobs cannot be combined with --stage or --job-name.")
    if (
        args.updated_after
        and args.updated_before
        and args.updated_after > args.updated_before
    ):
        parser.error("--updated-after must not be later than --updated-before.")
    if args.pipeline or any(filters):
        if not args.subgroup or not args.project:
            parser.error("--subgroup and --project are required with direct selection.")

    try:
        parsed_url = urllib.parse.urlsplit(args.url)
        if parsed_url.scheme not in {"http", "https"} or not parsed_url.netloc:
            raise ValueError("--url must be an absolute HTTP or HTTPS URL.")
        args.url = args.url.rstrip("/")
        args.output = args.output.expanduser()
        token, auth_header = token_details(args)
        requested_group = args.subgroup or choose_group()
        group = next(
            (name for name in GROUPS if name.casefold() == requested_group.casefold()),
            None,
        )
        if group is None:
            raise RuntimeError(f"Unknown subgroup '{requested_group}'.")
        requested_project = args.project or choose_project(group)
        project = next(
            (
                item for item in GROUPS[group]
                if item.casefold() == requested_project.casefold()
            ),
            None,
        )
        if project is None:
            raise RuntimeError(
                f"Project '{requested_project}' is not listed under subgroup '{group}'."
            )
        project_id = project_path(group, project)
        encoded = urllib.parse.quote(project_id, safe="")
        updated_after = (
            format_iso_datetime(args.updated_after)
            if args.updated_after
            else None
        )
        updated_before = (
            format_iso_datetime(args.updated_before)
            if args.updated_before
            else None
        )

        if args.pipeline:
            pipeline_value = api_json(
                args.url, token, auth_header,
                f"projects/{encoded}/pipelines/{args.pipeline}",
            )
            if not isinstance(pipeline_value, dict):
                raise RuntimeError(f"Unexpected pipeline response for ID {args.pipeline}.")
            pipeline = pipeline_value
            ref_kind = "branch" if pipeline.get("ref") else None
            ref = pipeline.get("ref")
            sha = pipeline.get("sha")
        else:
            if args.branch:
                ref_kind, ref, sha = "branch", args.branch, None
            elif args.tag:
                ref_kind, ref, sha = "tag", args.tag, None
            elif args.commit:
                ref_kind, ref, sha = None, None, args.commit
            else:
                ref_kind, ref, sha = choose_ref(
                    args.url,
                    token,
                    auth_header,
                    project_id,
                    args.max_results,
                    status=args.status,
                    updated_after=updated_after,
                    updated_before=updated_before,
                )
            pipeline = choose_pipeline(
                args.url,
                token,
                auth_header,
                project_id,
                ref_kind,
                ref,
                sha,
                status=args.status,
                updated_after=updated_after,
                updated_before=updated_before,
                max_results=args.max_results,
            )

        jobs = get_pages(
            args.url, token, auth_header,
            f"projects/{encoded}/pipelines/{pipeline['id']}/jobs",
            {"include_retried": "true"},
        )
        if not jobs:
            raise RuntimeError(f"Pipeline {pipeline.get('id')} has no jobs.")
        project_url = (
            f"{args.url.rstrip('/')}/"
            f"{urllib.parse.quote(project_id, safe='/')}"
        )
        pipeline_url = f"{project_url}/-/pipelines/{pipeline['id']}"
        if args.all_jobs:
            selected_jobs = jobs
        elif args.stage or args.job_name:
            selected_jobs = filter_jobs(jobs, args.stage, args.job_name)
            if not selected_jobs:
                raise RuntimeError("No jobs matched the supplied stage/name filters.")
        else:
            selected_jobs = select_job_scope(jobs, pipeline_url)
        project_folder = args.output / safe_name(group) / safe_name(project)
        write_shortcut(project_folder.parent, project_folder.name, project_url)
        commit = str(pipeline.get("sha", "unknown"))
        folder_ref_kind = ref_kind or ("tag" if args.tag else "branch" if args.branch else "commit")
        folder_ref = ref or args.commit or pipeline.get("ref") or "detached"
        if ref:
            if ref_kind == "tag":
                ref_url = f"{project_url}/-/tags/{urllib.parse.quote(ref, safe='')}"
            else:
                ref_url = f"{project_url}/-/tree/{urllib.parse.quote(ref, safe='')}"
        commit_folder_name = ref_folder_name(
            folder_ref_kind,
            str(folder_ref) if ref else None,
            commit,
        )
        commit_folder = project_folder / commit_folder_name
        output = commit_folder / f"p{pipeline['id']}"
        output.mkdir(parents=True, exist_ok=True)
        write_json(output / "pipeline.json", {
            "subgroup": group, "project": project, "project_path": project_id,
            "pipeline": pipeline, "selection": {
                "branch": args.branch, "tag": args.tag, "commit": args.commit,
                "ref_kind": ref_kind, "ref": ref,
                "status": args.status,
                "updated_after": updated_after,
                "updated_before": updated_before,
            },
            "download_options": {
                "all_jobs": args.all_jobs,
                "stages": args.stage,
                "job_name_patterns": args.job_name,
                "workers": args.workers,
                "download_traces": not args.no_traces,
                "force": args.force,
            },
        })
        if ref:
            write_shortcut(commit_folder, "ref", ref_url)
        write_shortcut(
            commit_folder,
            "commit",
            f"{project_url}/-/commit/{urllib.parse.quote(commit)}",
        )
        write_shortcut(
            output,
            "pipeline",
            pipeline_url,
        )
        write_json(output / "selected-jobs.json", selected_jobs)
        results_by_index: dict[int, dict] = {}
        with concurrent.futures.ThreadPoolExecutor(
            max_workers=args.workers,
            thread_name_prefix="gitlab-download",
        ) as executor:
            future_indexes = {
                executor.submit(
                    download_job,
                    args.url,
                    token,
                    auth_header,
                    project_id,
                    job,
                    output,
                    not args.no_traces,
                    args.force,
                    project_url,
                ): index
                for index, job in enumerate(selected_jobs)
            }
            for number, future in enumerate(
                concurrent.futures.as_completed(future_indexes),
                1,
            ):
                index = future_indexes[future]
                result = future.result()
                results_by_index[index] = result
                state = "failed" if result["errors"] else "complete"
                print(
                    f"[{number}/{len(selected_jobs)}] "
                    f"{result.get('name') or result['id']} - {state}"
                )
        results = [results_by_index[index] for index in range(len(selected_jobs))]
        write_json(output / "download-results.json", results)
        errors = sum(len(result["errors"]) for result in results)
        traces = sum(bool(result["trace"]) for result in results)
        artifacts = sum(bool(result["artifacts"]) for result in results)
        print(
            f"Finished {len(results)} jobs: {traces} traces, "
            f"{artifacts} artifact sets, {errors} errors."
        )
        print(f"Output: {output.resolve()}")
        if args.open_output:
            open_output_folder(output)
        elif sys.stdin.isatty() and not args.cd:
            open_in_explorer = input("Open the output folder in File Explorer? [y/N]: ")
            if open_in_explorer.strip().casefold() in {"y", "yes"}:
                open_output_folder(output)
        return 1 if errors else 0
    except SelectionCancelled:
        print("Cancelled.", file=sys.stderr)
        return 130
    except (RuntimeError, OSError, ValueError, json.JSONDecodeError) as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("\nCancelled.", file=sys.stderr)
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
