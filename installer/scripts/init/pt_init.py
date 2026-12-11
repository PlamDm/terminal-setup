#!/usr/bin/env python3
"""Interactively initialize a repo workspace from a ZC manifest variant."""

import configparser
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

PAGE_SIZE = 25
COMMIT_LIMIT = 50
GIT_TIMEOUT = 30
VARIANT_MANIFEST_URLS = {
    "d": "https://git.swf.i.mercedes-benz.com/yangtze/zc/zc_d/manifests.git",
}


class RepoInitError(Exception):
    """An expected error that should be shown to the user."""


def _run_git(args, timeout=GIT_TIMEOUT, stderr=None):
    command = ["git"] + list(args)
    try:
        result = subprocess.run(
            command,
            check=True,
            stdout=subprocess.PIPE,
            stderr=stderr,
            text=True,
            timeout=timeout,
        )
    except FileNotFoundError as error:
        raise RepoInitError("Git was not found on PATH.") from error
    except subprocess.TimeoutExpired as error:
        raise RepoInitError(f"Git timed out after {timeout} seconds.") from error
    except subprocess.CalledProcessError as error:
        raise RepoInitError(f"Git failed with exit code {error.returncode}.") from error
    return result.stdout.strip()


def parse_remote_refs(output):
    default_branch = None
    branches = set()
    tags = set()

    for line in output.splitlines():
        value, separator, ref = line.partition("\t")
        if not separator:
            continue
        if value.startswith("ref: "):
            target = value[5:]
            if ref == "HEAD" and target.startswith("refs/heads/"):
                default_branch = target[len("refs/heads/"):]
            continue
        if ref.startswith("refs/heads/"):
            branches.add(ref[len("refs/heads/"):])
        elif ref.startswith("refs/tags/") and not ref.endswith("^{}"):
            tags.add(ref[len("refs/tags/"):])

    return default_branch, sorted(branches, key=str.casefold), sorted(tags, reverse=True)


def _candidate_variant_roots(variant, cwd):
    candidates = []
    configured_base = os.environ.get("ZC_WORKSPACE_BASE")
    if configured_base:
        base = Path(configured_base).expanduser()
        if base.name.casefold() == f"zc_{variant}":
            candidates.append(base)
        else:
            candidates.append(base / f"zc_{variant}")

    current = Path(cwd).resolve()
    for ancestor in (current,) + tuple(current.parents):
        if ancestor.name.casefold() == f"zc_{variant}":
            candidates.append(ancestor)
        candidates.append(ancestor / f"zc_{variant}")

    unique = []
    seen = set()
    for candidate in candidates:
        key = os.path.normcase(str(candidate))
        if key not in seen:
            seen.add(key)
            unique.append(candidate)
    return unique


def find_variant_root(variant, cwd=None):
    current = Path.cwd() if cwd is None else Path(cwd)
    for candidate in _candidate_variant_roots(variant, current):
        if (candidate / ".repo" / "manifests").is_dir():
            return candidate
    return None


def _git_directory(working_tree):
    marker = Path(working_tree) / ".git"
    if marker.is_dir():
        return marker
    if not marker.is_file():
        return None
    marker_text = marker.read_text(encoding="utf-8").strip()
    if not marker_text.startswith("gitdir: "):
        return None
    git_dir = Path(marker_text[len("gitdir: "):])
    if not git_dir.is_absolute():
        git_dir = (marker.parent / git_dir).resolve()
    return git_dir


def _read_git_config(config_path):
    config = configparser.ConfigParser(interpolation=None, strict=False)
    try:
        config.read(config_path, encoding="utf-8")
    except (OSError, configparser.Error):
        return None
    return config


def find_manifest_url(variant_root):
    if variant_root is None:
        return None
    manifest_worktree = variant_root / ".repo" / "manifests"
    git_dirs = [
        variant_root / ".repo" / "manifests.git",
        _git_directory(manifest_worktree),
    ]
    for git_dir in git_dirs:
        if git_dir is None:
            continue
        config = _read_git_config(git_dir / "config")
        if config is not None:
            url = config.get('remote "origin"', "url", fallback=None)
            if url:
                return url
    return None


def _configured_repo_launcher(variant_root):
    if variant_root is None:
        return None
    metadata_path = variant_root / ".repo" / "manifests.git" / ".repo_config.json"
    try:
        with metadata_path.open(encoding="utf-8") as metadata_file:
            metadata = json.load(metadata_file)
    except (OSError, ValueError):
        return None

    arguments = metadata.get("repo.syncstate.sys.argv", [])
    if not isinstance(arguments, list):
        return None
    for argument in arguments:
        if isinstance(argument, str) and argument.startswith("--wrapper-path="):
            launcher = Path(argument.split("=", 1)[1])
            if launcher.is_file():
                return launcher
    return None


def _select_item(title, items, label):
    if not items:
        raise RepoInitError(f"No {title.lower()} are available.")

    query = ""
    page = 0
    while True:
        matches = [item for item in items if query.casefold() in label(item).casefold()]
        if not matches:
            print(f"No {title.lower()} match that filter.")
            query = ""
            page = 0
            continue

        pages = (len(matches) + PAGE_SIZE - 1) // PAGE_SIZE
        page = min(page, pages - 1)
        start = page * PAGE_SIZE
        visible = matches[start:start + PAGE_SIZE]
        print(f"\n{title} ({len(matches)} available; page {page + 1}/{pages}):")
        for offset, item in enumerate(visible, start + 1):
            print(f"  {offset:>3}. {label(item)}")

        choice = input("Number, text filter, n/p for pages, or q to cancel: ").strip()
        lowered = choice.casefold()
        if lowered in ("q", "quit", "cancel"):
            return None
        if lowered in ("n", "next") and page + 1 < pages:
            page += 1
            continue
        if lowered in ("p", "prev", "previous") and page > 0:
            page -= 1
            continue
        if choice.startswith("/"):
            query = choice[1:]
            page = 0
            continue
        if choice.isdigit():
            index = int(choice) - 1
            if start <= index < start + len(visible):
                return matches[index]
            print("Choose a number shown on the current page.")
            continue
        if choice:
            query = choice
            page = 0
        else:
            print("Choose an item, enter a filter, or q to cancel.")


def _data_root():
    configured_root = os.environ.get("PD_PLAYGROUND_ROOT")
    if configured_root:
        return Path(configured_root).expanduser()
    for parent in Path(__file__).resolve().parents:
        if parent.name.casefold() == "personal-tools":
            return parent
    return Path.home() / ".cache" / "terminal-setup"


def list_recent_commits(manifest_url, branch, cache_dir, limit=COMMIT_LIMIT):
    cache_dir = Path(cache_dir)
    cache_dir.parent.mkdir(parents=True, exist_ok=True)
    if not (cache_dir / "HEAD").is_file():
        _run_git(["init", "--bare", "--quiet", str(cache_dir)], timeout=GIT_TIMEOUT)

    _run_git(
        [
            "--git-dir",
            str(cache_dir),
            "fetch",
            "--quiet",
            "--no-tags",
            f"--depth={limit}",
            "--filter=blob:none",
            manifest_url,
            f"refs/heads/{branch}",
        ],
        timeout=GIT_TIMEOUT,
    )
    output = _run_git(
        [
            "--git-dir",
            str(cache_dir),
            "log",
            f"--max-count={limit}",
            "--format=%H%x09%cs%x09%s",
            "FETCH_HEAD",
        ],
        timeout=GIT_TIMEOUT,
    )

    commits = []
    for line in output.splitlines():
        fields = line.split("\t", 2)
        if len(fields) == 3:
            commits.append(tuple(fields))
    return commits


def list_manifest_names(manifest_url, revision, cache_dir, upstream_branch=None):
    cache_dir = Path(cache_dir)
    cache_dir.parent.mkdir(parents=True, exist_ok=True)
    if not (cache_dir / "HEAD").is_file():
        _run_git(["init", "--bare", "--quiet", str(cache_dir)], timeout=GIT_TIMEOUT)

    if upstream_branch:
        fetch_ref = f"refs/heads/{upstream_branch}"
        fetch_depth = COMMIT_LIMIT
        tree_ref = revision
    elif revision.startswith("refs/tags/"):
        fetch_ref = revision
        fetch_depth = 1
        tree_ref = "FETCH_HEAD"
    else:
        fetch_ref = f"refs/heads/{revision}"
        fetch_depth = 1
        tree_ref = "FETCH_HEAD"

    _run_git(
        [
            "--git-dir",
            str(cache_dir),
            "fetch",
            "--quiet",
            "--no-tags",
            f"--depth={fetch_depth}",
            manifest_url,
            fetch_ref,
        ],
        timeout=GIT_TIMEOUT,
    )
    output = _run_git(
        ["--git-dir", str(cache_dir), "ls-tree", "--name-only", tree_ref],
        timeout=GIT_TIMEOUT,
    )
    return sorted(
        (name for name in output.splitlines() if name.casefold().endswith(".xml")),
        key=str.casefold,
    )


def _find_repo_launcher(variant_root, cwd):
    candidates = []
    configured_launcher = os.environ.get("REPO_LAUNCHER")
    if configured_launcher:
        candidates.append(Path(configured_launcher).expanduser())
    metadata_launcher = _configured_repo_launcher(variant_root)
    if metadata_launcher is not None:
        candidates.append(metadata_launcher)
    if variant_root is not None:
        candidates.append(variant_root / ".repo" / "repo" / "repo")
    candidates.append(Path(cwd) / ".repo" / "repo" / "repo")

    on_path = shutil.which("repo")
    if on_path:
        candidates.append(Path(on_path))

    for candidate in candidates:
        if candidate.is_file():
            return candidate
    return None


def _prepare_repo_tool(source_launcher, target):
    target_repo = Path(target) / ".repo" / "repo"
    target_launcher = target_repo / "repo"
    if target_repo.exists():
        if (target_repo / "main.py").is_file() and target_launcher.is_file():
            return target_launcher
        raise RepoInitError(
            f"{target_repo} exists but is not a complete repo tool checkout; preserving it."
        )

    source_repo = Path(source_launcher).resolve().parent
    if not (source_repo / "main.py").is_file():
        return source_launcher
    source_git_dir = _git_directory(source_repo)
    if source_git_dir is None:
        return source_launcher

    try:
        head = (source_git_dir / "HEAD").read_text(encoding="utf-8").strip()
    except OSError:
        return source_launcher
    branch_prefix = "ref: refs/heads/"
    if not head.startswith(branch_prefix):
        return source_launcher
    branch = head[len(branch_prefix):]

    target_repo.parent.mkdir(parents=True, exist_ok=True)
    print(f"Preparing the local repo tool in {target_repo}...")
    try:
        with tempfile.TemporaryDirectory(prefix="repo-init-", dir=target_repo.parent) as temporary:
            temporary_repo = Path(temporary) / "repo"
            _run_git(
                [
                    "clone",
                    "--quiet",
                    "--local",
                    "--single-branch",
                    "--no-tags",
                    "--branch",
                    branch,
                    str(source_repo),
                    str(temporary_repo),
                ],
                timeout=GIT_TIMEOUT,
            )
            if not (temporary_repo / "main.py").is_file() or not (temporary_repo / "repo").is_file():
                raise RepoInitError("The nearby repo tool checkout is incomplete.")
            temporary_repo.rename(target_repo)
    except OSError as error:
        raise RepoInitError(f"Could not install the local repo tool in {target_repo}: {error}") from error
    return target_launcher


def _repo_interpreter(launcher):
    configured_python = os.environ.get("REPO_INIT_PYTHON")
    if configured_python and Path(configured_python).is_file():
        return configured_python
    python_home = os.environ.get("PYTHONHOME")
    if python_home:
        candidate = Path(python_home) / "python.exe"
        if candidate.is_file():
            return str(candidate)
    if os.name == "nt":
        for parent in Path(launcher).resolve().parents:
            candidate = parent / "ppython" / "App" / "Python" / "python.exe"
            if candidate.is_file():
                return str(candidate)
    return sys.executable


def _repo_command(launcher, python_path=None):
    launcher = Path(launcher)
    suffix = launcher.suffix.casefold()
    if suffix in (".cmd", ".bat"):
        return [os.environ.get("COMSPEC", "cmd.exe"), "/d", "/c", str(launcher)]
    if suffix == ".exe":
        return [str(launcher)]
    return [python_path or _repo_interpreter(launcher), str(launcher)]


def _repo_environment():
    environment = os.environ.copy()
    environment.pop("PYTHONHOME", None)
    environment.pop("PYTHONPATH", None)
    return environment


def _prompt_for_variant():
    items = [
        ("p", "P - zc_p"),
        ("r", "R - zc_r"),
        ("f", "F - zc_f"),
        ("d", "D - zc_d"),
    ]
    selected = _select_item("Manifest variants", items, lambda item: item[1])
    return None if selected is None else selected[0]


def _prompt_for_manifest_url(variant):
    value = input(
        f"Manifest repository URL for variant {variant.upper()} "
        "(leave blank to cancel): "
    ).strip()
    return value or None


def _prompt_for_revision_kind():
    items = [
        ("branch", "Branches"),
        ("commit", "Commits"),
        ("tag", "Tags"),
    ]
    return _select_item("Revision types", items, lambda item: item[1])


def _initialize_repo(
    launcher,
    target,
    manifest_url,
    variant,
    revision,
    upstream_branch=None,
    manifest_name=None,
):
    if manifest_name is None:
        manifest_name = f"zc_{variant}_c0.xml"
    command = [
        "init",
        "--manifest-url",
        manifest_url,
        "--manifest-branch",
        revision,
        "--manifest-name",
        manifest_name,
        "--manifest-depth",
        "1",
        "--no-clone-bundle",
    ]
    if upstream_branch:
        command.extend(["--manifest-upstream-branch", upstream_branch])

    print(f"\nInitializing {target} with {manifest_name} at {revision}.")
    if upstream_branch:
        print(f"Commit upstream branch: {upstream_branch}")
    if input("Continue? [y/N]: ").strip().casefold() not in ("y", "yes"):
        print("Cancelled.")
        return 0

    try:
        repo_interpreter = _repo_interpreter(launcher)
        repo_launcher = _prepare_repo_tool(launcher, target)
        result = subprocess.run(
            _repo_command(repo_launcher, repo_interpreter) + command,
            cwd=target,
            env=_repo_environment(),
            check=False,
        )
    except FileNotFoundError as error:
        raise RepoInitError("The repo launcher or Python interpreter could not be started.") from error
    if result.returncode:
        return result.returncode
    return 0


def _select_revision(manifest_url, variant):
    print("\nLoading manifest branches and tags...")
    refs_output = _run_git(
        ["ls-remote", "--symref", manifest_url, "HEAD", "refs/heads/*", "refs/tags/*"]
    )
    default_branch, branches, tags = parse_remote_refs(refs_output)
    if default_branch in branches:
        branches.sort(key=lambda branch: (branch != default_branch, branch.casefold()))
    if not branches and not tags:
        raise RepoInitError("The manifest remote returned no branches or tags.")

    kind = _prompt_for_revision_kind()
    if kind is None:
        return None

    upstream_branch = None
    if kind[0] == "branch":
        selected = _select_item("Branches", branches, lambda item: item)
        if selected is None:
            return None
        revision = selected
    elif kind[0] == "tag":
        selected = _select_item("Tags", tags, lambda item: item)
        if selected is None:
            return None
        revision = f"refs/tags/{selected}"
    else:
        if not branches:
            raise RepoInitError("No manifest branches are available for commit lookup.")
        branch_items = [(branch, branch) for branch in branches]
        if default_branch in branches:
            branch_items.sort(key=lambda item: (item[0] != default_branch, item[0].casefold()))
        selected_branch = _select_item(
            "Commit history branches",
            branch_items,
            lambda item: item[1],
        )
        if selected_branch is None:
            return None

        print(f"\nLoading the latest {COMMIT_LIMIT} commits from {selected_branch}...")
        cache_dir = _data_root() / "cache" / "repo-init" / f"zc_{variant}.git"
        commits = list_recent_commits(
            manifest_url,
            selected_branch[0],
            cache_dir,
        )
        selected_commit = _select_item(
            "Commits",
            commits,
            lambda item: f"{item[0][:12]}  {item[1]}  {item[2]}",
        )
        if selected_commit is None:
            return None
        revision = selected_commit[0]
        upstream_branch = selected_branch[0]

    return revision, upstream_branch


def main():
    try:
        variant = _prompt_for_variant()
        if variant is None:
            print("Cancelled.")
            return 0

        target = Path.cwd().resolve()
        variant_root = find_variant_root(variant, target)
        manifest_url = VARIANT_MANIFEST_URLS.get(variant)
        if manifest_url:
            print(f"Using the configured manifest remote for variant {variant.upper()}.")
        else:
            manifest_url = find_manifest_url(variant_root)
            if manifest_url:
                print("Using the existing manifest remote.")
            else:
                manifest_url = _prompt_for_manifest_url(variant)
        if not manifest_url:
            print("Cancelled.")
            return 0

        repo_launcher = _find_repo_launcher(variant_root, target)
        if repo_launcher is None:
            raise RepoInitError(
                "Could not find a repo launcher. Add repo to PATH, set REPO_LAUNCHER, "
                "or run from a parent of an initialized variant workspace."
            )
        cache_dir = _data_root() / "cache" / "repo-init" / f"zc_{variant}.git"
        expected_manifest = f"zc_{variant}_c0.xml"
        while True:
            selected_revision = _select_revision(manifest_url, variant)
            if selected_revision is None:
                print("Cancelled.")
                return 0
            revision, upstream_branch = selected_revision
            manifest_names = list_manifest_names(
                manifest_url,
                revision,
                cache_dir,
                upstream_branch,
            )
            manifest_name = next(
                (
                    name
                    for name in manifest_names
                    if name.casefold() == expected_manifest.casefold()
                ),
                None,
            )
            if manifest_name is not None:
                break

            variant_manifests = [
                name
                for name in manifest_names
                if name.casefold().startswith(f"zc_{variant}_")
            ]
            print(
                f"\nThe selected revision on this manifest remote does not contain "
                f"{expected_manifest}."
            )
            if manifest_names:
                print("Available root XML manifests: " + ", ".join(manifest_names))
            else:
                print("No root-level XML manifests were found.")

            recovery_options = []
            if variant_manifests:
                recovery_options.append((
                    "manifest",
                    f"Choose an available {variant.upper()} manifest",
                ))
            recovery_options.extend([
                ("revision", "Choose another branch, commit, or tag from this remote"),
                ("url", "Enter a different manifest repository URL"),
                ("cancel", "Cancel"),
            ])
            recovery = _select_item(
                "Manifest recovery",
                recovery_options,
                lambda item: item[1],
            )
            if recovery is None or recovery[0] == "cancel":
                print("Cancelled.")
                return 0
            if recovery[0] == "manifest":
                manifest_name = _select_item(
                    "Manifest files",
                    variant_manifests,
                    lambda item: item,
                )
                if manifest_name is None:
                    print("Cancelled.")
                    return 0
                break
            if recovery[0] == "revision":
                continue
            manifest_url = _prompt_for_manifest_url(variant)
            if not manifest_url:
                print("Cancelled.")
                return 0

        return _initialize_repo(
            repo_launcher,
            target,
            manifest_url,
            variant,
            revision,
            upstream_branch,
            manifest_name,
        )
    except (EOFError, KeyboardInterrupt):
        print("\nCancelled.")
        return 130
    except RepoInitError as error:
        print(f"repo-init: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
