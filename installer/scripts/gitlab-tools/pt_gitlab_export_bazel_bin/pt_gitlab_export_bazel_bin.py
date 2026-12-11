#!/usr/bin/env python3
"""Select and export Bazel artifacts from GitLab pipelines or local caches."""

from __future__ import annotations

import argparse
import json
import os
import shutil
import sys
import webbrowser
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path, PurePosixPath
from zipfile import ZipFile


MTC_ROOT = Path(__file__).resolve().parents[4]
GITLAB_ROOT = MTC_ROOT / "artifacts" / "gitlab" / "ZC_D" / "manifests"
LOCAL_CACHE_ROOT = MTC_ROOT / "artifacts" / "locally_cached"
BAZEL_OUTPUT = ("bazel-out", "real_platform-fastbuild", "bin")
LOCAL_CACHE_METADATA = {
    "README.md",
    "copy-status.txt",
    "repo-manifest.xml",
    "repo-status.txt",
    "repo-diff.patch",
}
LOCAL_CACHE_METADATA_CASEFOLD = {name.casefold() for name in LOCAL_CACHE_METADATA}


@dataclass(frozen=True)
class Source:
    label: str
    path: Path
    archive: bool
    pipeline_url: str | None = None


@dataclass(frozen=True)
class Item:
    label: str
    relative_path: str
    source: Source


def picker(
    title: str,
    labels: list[str],
    multiple: bool = False,
    link_url: str | None = None,
) -> list[int]:
    try:
        import tkinter as tk
        from tkinter import messagebox
    except ImportError as error:
        raise RuntimeError("Tkinter is required for selection.") from error

    if not labels:
        raise RuntimeError(f"No entries available for {title}.")

    root = tk.Tk()
    root.title(title)
    root.geometry("1100x650")
    root.minsize(700, 400)
    result: list[int] = []
    visible: list[int] = []
    query = tk.StringVar()

    if link_url:
        link = tk.Label(
            root,
            text="Open pipeline in browser",
            fg="#0563c1",
            cursor="hand2",
            font=("Segoe UI", 10, "underline"),
        )
        link.pack(anchor=tk.W, padx=12, pady=(12, 0))

        def open_link(_: object) -> None:
            webbrowser.open(link_url)

        link.bind("<Button-1>", open_link)

    search = tk.Entry(root, textvariable=query, font=("Segoe UI", 11))
    search.pack(fill=tk.X, padx=12, pady=12)
    listbox = tk.Listbox(
        root,
        selectmode=tk.EXTENDED if multiple else tk.SINGLE,
        activestyle="none",
        font=("Consolas", 9),
    )
    listbox.pack(fill=tk.BOTH, expand=True, padx=12, pady=(0, 8))

    def refresh(*_: object) -> None:
        nonlocal visible
        needle = query.get().casefold()
        visible = [
            index for index, label in enumerate(labels)
            if not needle or needle in label.casefold()
        ]
        listbox.delete(0, tk.END)
        for index in visible:
            listbox.insert(tk.END, labels[index])
        if visible:
            listbox.selection_set(0)

    def accept() -> None:
        selected = listbox.curselection()
        if not selected:
            messagebox.showwarning("Selection required", "Select at least one entry.")
            return
        result.extend(visible[index] for index in selected)
        root.destroy()

    def cancel() -> None:
        root.destroy()

    def move_selection(event: object) -> str:
        if not visible:
            return "break"
        selected = listbox.curselection()
        current = selected[0] if selected else 0
        direction = 1 if getattr(event, "keysym", "") == "Down" else -1
        target = max(0, min(len(visible) - 1, current + direction))
        listbox.selection_clear(0, tk.END)
        listbox.selection_set(target)
        listbox.activate(target)
        listbox.see(target)
        return "break"

    def toggle_active(event: object) -> str:
        if not visible:
            return "break"
        active = listbox.index(tk.ACTIVE)
        if active in listbox.curselection():
            listbox.selection_clear(active)
        else:
            listbox.selection_set(active)
        return "break"

    def extend_selection(event: object) -> str:
        if not visible:
            return "break"
        selected = listbox.curselection()
        current = selected[-1] if selected else 0
        anchor = listbox.index(tk.ANCHOR)
        direction = 1 if getattr(event, "keysym", "") == "Down" else -1
        target = max(0, min(len(visible) - 1, current + direction))
        listbox.selection_clear(0, tk.END)
        listbox.selection_set(min(anchor, target), max(anchor, target))
        listbox.activate(target)
        listbox.see(target)
        return "break"

    def accept_event(_: object) -> str:
        accept()
        return "break"

    def cancel_event(_: object) -> str:
        cancel()
        return "break"

    def double_click(_: object) -> None:
        if not multiple:
            accept()

    def focus_window() -> None:
        root.lift()
        root.focus_force()
        search.focus_force()

    query.trace_add("write", refresh)
    listbox.bind("<Double-Button-1>", double_click)
    search.bind("<Return>", accept_event)
    search.bind("<Up>", move_selection)
    search.bind("<Down>", move_selection)
    listbox.bind("<Control-space>", toggle_active)
    listbox.bind("<Shift-Up>", extend_selection)
    listbox.bind("<Shift-Down>", extend_selection)
    root.bind("<Return>", accept_event)
    root.bind("<KP_Enter>", accept_event)
    root.bind("<Escape>", cancel_event)
    root.protocol("WM_DELETE_WINDOW", cancel)
    buttons = tk.Frame(root)
    buttons.pack(fill=tk.X, padx=12, pady=(0, 12))
    tk.Label(
        buttons,
        text="Search; arrows move; Ctrl+Space toggles; Shift+Arrow extends",
    ).pack(
        side=tk.LEFT
    )
    tk.Button(buttons, text="Select", command=accept, width=12).pack(side=tk.RIGHT)
    tk.Button(buttons, text="Cancel", command=cancel, width=12).pack(
        side=tk.RIGHT, padx=8
    )
    refresh()
    root.after_idle(focus_window)
    root.mainloop()
    if not result:
        raise RuntimeError("Selection cancelled.")
    return result


def read_pipeline_url(folder: Path) -> str | None:
    metadata = folder / "pipeline.json"
    if not metadata.is_file():
        return None
    try:
        value = json.loads(metadata.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    pipeline = value.get("pipeline", {}) if isinstance(value, dict) else {}
    url = pipeline.get("web_url") if isinstance(pipeline, dict) else None
    return str(url) if url else None


def discover_sources() -> list[Source]:
    sources: list[Source] = []
    if GITLAB_ROOT.is_dir():
        for archive in sorted(GITLAB_ROOT.rglob("*.zip")):
            with ZipFile(archive) as bundle:
                if not any(
                    name.replace("\\", "/").lower().startswith("bazel-bin/")
                    for name in bundle.namelist()
                ):
                    continue
            pipeline_folder = next(
                (parent for parent in archive.parents if parent.name.startswith("pipeline")),
                archive.parent,
            )
            sources.append(Source(
                label=f"GitLab {pipeline_folder.name} | {archive.name}",
                path=archive,
                archive=True,
                pipeline_url=read_pipeline_url(pipeline_folder),
            ))

    if LOCAL_CACHE_ROOT.is_dir():
        for cache in sorted(path for path in LOCAL_CACHE_ROOT.iterdir() if path.is_dir()):
            if any(path.is_file() for path in cache.rglob("*")):
                sources.append(Source(f"Local cache | {cache.name}", cache, False))
    return sources


def archive_items(source: Source) -> list[Item]:
    folders: set[str] = set()
    with ZipFile(source.path) as bundle:
        for entry in bundle.infolist():
            normalized = entry.filename.replace("\\", "/").lstrip("/")
            parts = PurePosixPath(normalized).parts
            if (
                len(parts) < 3
                or parts[0].casefold() != "bazel-bin"
                or entry.is_dir()
            ):
                continue
            folders.add(parts[1])
    return [
        Item(f"{source.label} | {folder}", folder, source)
        for folder in sorted(folders)
    ]


def local_items(source: Source) -> list[Item]:
    return [
        Item(f"{source.label} | {path.relative_to(source.path)}", str(path.relative_to(source.path)), source)
        for path in sorted(source.path.iterdir())
        if path.is_dir()
        and path.name.casefold() not in LOCAL_CACHE_METADATA_CASEFOLD
    ]


def items_for(source: Source) -> list[Item]:
    return archive_items(source) if source.archive else local_items(source)


def safe_destination(root: Path, relative: str) -> Path:
    destination = (root / Path(*PurePosixPath(relative).parts)).resolve()
    if destination != root.resolve() and root.resolve() not in destination.parents:
        raise RuntimeError(f"Unsafe artifact path: {relative}")
    return destination


def export_item(
    item: Item,
    destination_root: Path,
    overwrite: bool,
) -> tuple[Path, int, int]:
    destination = safe_destination(destination_root, item.relative_path)
    copied = 0
    skipped = 0
    if item.source.archive:
        with ZipFile(item.source.path) as bundle:
            prefix = "bazel-bin/" + item.relative_path.rstrip("/") + "/"
            for entry in bundle.infolist():
                normalized = entry.filename.replace("\\", "/")
                if entry.is_dir() or not normalized.startswith(prefix):
                    continue
                relative_file = normalized[len(prefix):]
                target = destination / Path(*PurePosixPath(relative_file).parts)
                if target.exists() and not overwrite:
                    skipped += 1
                    continue
                target.parent.mkdir(parents=True, exist_ok=True)
                with bundle.open(entry) as source, target.open("wb") as output:
                    shutil.copyfileobj(source, output)
                copied += 1
    else:
        destination.mkdir(parents=True, exist_ok=True)
        for source_file in item.source.path.joinpath(item.relative_path).rglob("*"):
            if not source_file.is_file():
                continue
            relative_file = source_file.relative_to(item.source.path.joinpath(item.relative_path))
            target = destination / relative_file
            if target.exists() and not overwrite:
                skipped += 1
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source_file, target)
            copied += 1
    return destination, copied, skipped


def cache_existing_folders(
    selected: list[Item],
    destination_root: Path,
) -> Path | None:
    existing = [
        safe_destination(destination_root, item.relative_path)
        for item in selected
        if safe_destination(destination_root, item.relative_path).is_dir()
    ]
    if not existing:
        return None

    LOCAL_CACHE_ROOT.mkdir(parents=True, exist_ok=True)
    cache_root = LOCAL_CACHE_ROOT / (
        datetime.now().strftime("%Y-%m-%d_%H-%M-%S") + "_pre_export"
    )
    suffix = 1
    while cache_root.exists():
        cache_root = LOCAL_CACHE_ROOT / (
            datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
            + f"_pre_export_{suffix}"
        )
        suffix += 1
    cache_root.mkdir()
    for folder in existing:
        shutil.copytree(folder, cache_root / folder.name)
    (cache_root / "README.md").write_text(
        "Automatic pre-export cache of existing target folders.\n"
        f"Source: {destination_root}\n",
        encoding="utf-8",
    )
    return cache_root


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--group", help="Group directory name, for example zc_d")
    parser.add_argument("--overwrite", action="store_true")
    args = parser.parse_args()

    try:
        groups = sorted(
            path for path in MTC_ROOT.iterdir()
            if path.is_dir() and path.name.casefold().startswith("zc_")
        )
        if not groups:
            raise RuntimeError(f"No zc_* group directories found under {MTC_ROOT}.")
        if args.group:
            group = next(
                (path for path in groups if path.name.casefold() == args.group.casefold()),
                None,
            )
            if group is None:
                raise RuntimeError(f"Group not found: {args.group}")
        else:
            group = groups[picker("Select target group", [path.name for path in groups])[0]]

        sources = discover_sources()
        if not sources:
            raise RuntimeError("No pipeline archives or local caches were found.")
        source_indexes = picker(
            "Select pipeline or local cache",
            [source.label for source in sources],
        )
        source = sources[source_indexes[0]]
        items = items_for(source)
        if not items:
            raise RuntimeError(f"No files under bazel-bin were found in {source.label}.")

        selected_indexes = picker(
            "Select folders to copy",
            [item.label for item in items],
            multiple=True,
            link_url=source.pipeline_url,
        )
        selected = [items[index] for index in selected_indexes]
        destination_root = group.joinpath(*BAZEL_OUTPUT)
        cache_root = cache_existing_folders(selected, destination_root)
        if cache_root:
            print(f"Cached previous contents at: {cache_root}")
        copied = 0
        skipped = 0
        for item in selected:
            _, item_copied, item_skipped = export_item(
                item, destination_root, args.overwrite
            )
            copied += item_copied
            skipped += item_skipped
        print(f"Copied {copied} file(s) to: {destination_root}")
        if skipped:
            print(f"Kept {skipped} existing file(s) with matching paths.")
        if input("Open the export folder in File Explorer? [y/N]: ").strip().casefold() in {"y", "yes"}:
            if os.name != "nt":
                raise RuntimeError("File Explorer is only supported on Windows.")
            os.startfile(destination_root)  # type: ignore[attr-defined]
        return 0
    except (OSError, RuntimeError, ValueError, json.JSONDecodeError) as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("\nCancelled.", file=sys.stderr)
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
