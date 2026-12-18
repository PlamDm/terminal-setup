#!/usr/bin/env python3
"""Offline checks. Full-flow checks use fixture executables, never real installers."""
import base64
from contextlib import redirect_stdout
import hashlib
from io import StringIO
import json
import os
from pathlib import Path
import runpy
import shlex
import shutil
import subprocess
import tempfile
import tarfile
import types
import zipfile
import sys
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
REPO_SCRIPTS = ROOT.parent / "scripts"
BASH = os.environ.get("TEST_BASH") or shutil.which("bash") or "/bin/bash"
REPO_INIT = runpy.run_path(REPO_SCRIPTS / "init/pt_init.py")
REPO_RESET = REPO_SCRIPTS / "reset/pt_reset.sh"


def executable(path, source):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(source)
    path.chmod(0o755)

def shell_path(path):
    value = str(path)
    if os.name == "nt":
        if len(value) >= 3 and value[0] == "/" and value[1].isalpha() and value[2] == "/":
            return value
        value = Path(path).resolve().as_posix()
        return "/" + value[0].lower() + value[2:]
    return Path(path).resolve().as_posix()


def launcher_command(path, *args):
    if os.name == "nt":
        return [BASH, shell_path(path), *args]
    return [str(path), *args]


class RepoResetChecks(unittest.TestCase):
    def test_reset_clears_repo_changes_and_optionally_ignored_files(self):
        git = shutil.which("git")
        if not git:
            self.skipTest("Git is required for the repo reset fixture.")

        with tempfile.TemporaryDirectory(prefix=".check-repo-reset-", dir=ROOT) as directory:
            base = Path(directory)
            client = base / "client"
            project = client / "project"
            missing_project = client / "missing-project"
            (client / ".repo").mkdir(parents=True)
            (client / ".repo/manifest.xml").write_text("<manifest />\n")
            project.mkdir()
            project_git_dir = client / ".repo/projects/project.git"
            project_git_dir.parent.mkdir(parents=True)
            git_environment = dict(
                os.environ,
                GIT_CONFIG_GLOBAL=os.devnull,
                GIT_CONFIG_NOSYSTEM="1",
            )

            def project_git(*args):
                subprocess.run(
                    [git, "-C", str(project), *args],
                    env=git_environment,
                    check=True,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )

            project_git("init", "-q", "--separate-git-dir", str(project_git_dir))
            project_git("config", "user.name", "Reset Test")
            project_git("config", "user.email", "reset@example.invalid")
            (project / ".gitignore").write_text("*.bin\n")
            tracked = project / "tracked.txt"
            tracked.write_text("original\n")
            project_git("add", ".")
            project_git("commit", "-qm", "base")

            fake_bin = base / "bin"
            executable(fake_bin / "repo", """#!/usr/bin/env python
import json
import os
import subprocess
import sys
from pathlib import Path

projects = [Path(path) for path in json.loads(os.environ["REPO_TEST_PROJECTS"])]
root = Path(os.environ["REPO_TEST_ROOT"])
arguments = sys.argv[1:]
if arguments[:2] == ["--no-pager", "status"]:
    for project in projects:
        if not project.is_dir():
            continue
        result = subprocess.run(
            ["git", "status", "--short", "--untracked-files=all"], cwd=project
        )
        if result.returncode:
            sys.exit(result.returncode)
    sys.exit(0)
if arguments[:1] == ["forall"] and "-c" in arguments:
    command = arguments[arguments.index("-c") + 1:]
    ignore_missing = "--ignore-missing" in arguments
    for project in projects:
        if not project.is_dir():
            if ignore_missing:
                continue
            sys.exit(1)
        environment = dict(os.environ)
        environment["REPO_PATH"] = project.relative_to(root).as_posix()
        environment["REPO_PROJECT"] = environment["REPO_PATH"]
        result = subprocess.run(
            command,
            cwd=project,
            env=environment,
        )
        if result.returncode:
            sys.exit(result.returncode)
    sys.exit(0)
sys.exit(2)
""")
            environment = dict(
                git_environment,
                PATH=str(fake_bin) + os.pathsep + os.environ.get("PATH", ""),
                REPO_TEST_ROOT=str(client),
                REPO_TEST_PROJECTS=json.dumps([str(project), str(missing_project)]),
            )

            tracked.write_text("staged\n")
            project_git("add", "tracked.txt")
            tracked.write_text("unstaged\n")
            (project / "untracked.txt").write_text("remove me\n")
            ignored = project / "output.bin"
            ignored.write_text("keep by default\n")
            project_lock = Path(subprocess.check_output(
                [git, "-C", str(project), "rev-parse", "--path-format=absolute", "--git-path", "index.lock"],
                env=git_environment,
                text=True,
            ).strip())
            project_lock.write_text("stale\n")

            result = subprocess.run(
                launcher_command(REPO_RESET, "--yes"),
                cwd=project,
                env=environment,
                capture_output=True,
                text=True,
                timeout=30,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(tracked.read_text(), "original\n")
            self.assertFalse((project / "untracked.txt").exists())
            self.assertTrue(ignored.exists())
            self.assertFalse(project_lock.exists())

            tracked.write_text("dirty again\n")
            ignored.write_text("delete when selected\n")
            (project / "untracked-again.txt").write_text("remove me too\n")
            result = subprocess.run(
                launcher_command(REPO_RESET, "--include-ignored", "--yes"),
                cwd=project,
                env=environment,
                capture_output=True,
                text=True,
                timeout=30,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(tracked.read_text(), "original\n")
            self.assertFalse((project / "untracked-again.txt").exists())
            self.assertFalse(ignored.exists())


class RepoInitChecks(unittest.TestCase):
    def test_data_root_finds_nested_output_directory(self):
        with tempfile.TemporaryDirectory(prefix=".check-init-data-root-", dir=ROOT) as directory:
            output = Path(directory) / "output"
            script = output / "scripts/init/pt_init.py"
            script.parent.mkdir(parents=True)
            with mock.patch.dict(REPO_INIT["_data_root"].__globals__, {"__file__": str(script)}):
                with mock.patch.dict(os.environ, {"PD_PLAYGROUND_ROOT": ""}):
                    self.assertEqual(REPO_INIT["_data_root"](), output)

    def test_repo_command_prefers_configured_native_python(self):
        with mock.patch.dict(os.environ, {"REPO_INIT_PYTHON": sys.executable}):
            self.assertEqual(
                REPO_INIT["_repo_command"](Path("repo")),
                [sys.executable, "repo"],
            )

    def test_repo_interpreter_is_found_next_to_shared_repo_tool(self):
        with tempfile.TemporaryDirectory(prefix=".check-repo-python-", dir=ROOT) as directory:
            base = Path(directory)
            launcher = base / "bin/repo/git-repo/repo"
            launcher.parent.mkdir(parents=True)
            launcher.write_text("# repo tool\n")
            interpreter = base / "bin/ppython/App/Python/python.exe"
            interpreter.parent.mkdir(parents=True)
            interpreter.write_text("native python fixture\n")

            with mock.patch.dict(os.environ, {
                "REPO_INIT_PYTHON": "",
                "PYTHONHOME": "",
            }):
                self.assertEqual(
                    REPO_INIT["_repo_interpreter"](launcher),
                    str(interpreter),
                )

    def test_remote_ref_parser_handles_default_branch_and_annotated_tags(self):
        output = "\n".join([
            "ref: refs/heads/main\tHEAD",
            "a1\tHEAD",
            "a1\trefs/heads/main",
            "b2\trefs/heads/release/next",
            "c3\trefs/tags/v2.0",
            "c3\trefs/tags/v2.0^{}",
        ])

        default_branch, branches, tags = REPO_INIT["parse_remote_refs"](output)

        self.assertEqual(default_branch, "main")
        self.assertEqual(branches, ["main", "release/next"])
        self.assertEqual(tags, ["v2.0"])

    def test_manifest_listing_returns_root_xmls_from_selected_branch(self):
        git = shutil.which("git")
        if not git:
            self.skipTest("Git is required for the local manifest fixture.")

        with tempfile.TemporaryDirectory(prefix=".check-manifest-list-", dir=ROOT) as directory:
            base = Path(directory)
            remote = base / "manifest.git"
            worktree = base / "worktree"
            git_environment = dict(
                os.environ,
                GIT_CONFIG_GLOBAL=os.devnull,
                GIT_CONFIG_NOSYSTEM="1",
            )
            subprocess.run(["git", "init", "-q", "--bare", str(remote)], check=True)
            subprocess.run(["git", "init", "-q", str(worktree)], check=True)
            subprocess.run(["git", "-C", str(worktree), "checkout", "-q", "-b", "main"], check=True)
            subprocess.run(
                ["git", "-C", str(worktree), "config", "user.name", "Manifest Test"],
                check=True,
            )
            subprocess.run(
                ["git", "-C", str(worktree), "config", "user.email", "manifest@example.invalid"],
                check=True,
            )
            (worktree / "common.xml").write_text("<manifest />\n")
            (worktree / "zc_d_c0.xml").write_text("<manifest />\n")
            nested = worktree / "nested"
            nested.mkdir()
            (nested / "ignored.xml").write_text("<manifest />\n")
            subprocess.run(
                ["git", "-C", str(worktree), "add", "."],
                env=git_environment,
                check=True,
            )
            subprocess.run(
                ["git", "-C", str(worktree), "commit", "-q", "-m", "manifests"],
                env=git_environment,
                check=True,
            )
            subprocess.run(
                ["git", "-C", str(worktree), "remote", "add", "origin", str(remote)],
                check=True,
            )
            subprocess.run(
                ["git", "-C", str(worktree), "push", "-q", "origin", "main"],
                check=True,
            )

            names = REPO_INIT["list_manifest_names"](
                str(remote),
                "main",
                base / "cache" / "manifest.git",
            )

            self.assertEqual(names, ["common.xml", "zc_d_c0.xml"])

    def test_main_passes_tags_as_qualified_refs(self):
        initialize = mock.Mock(return_value=0)
        remote_refs = mock.Mock(return_value="a1\trefs/heads/main\nb2\trefs/tags/v1.0\n")
        replacements = {
            "_prompt_for_variant": lambda: "p",
            "find_variant_root": lambda variant, cwd: None,
            "find_manifest_url": lambda root: "https://example.test/manifests.git",
            "_find_repo_launcher": lambda root, cwd: Path("repo"),
            "_run_git": remote_refs,
            "_prompt_for_revision_kind": lambda: ("tag", "Tags"),
            "_select_item": lambda title, items, label: "v1.0",
            "list_manifest_names": lambda manifest_url, revision, cache_dir, upstream_branch: [
                "zc_p_c0.xml"
            ],
            "_initialize_repo": initialize,
        }

        with mock.patch.dict(REPO_INIT["main"].__globals__, replacements):
            with redirect_stdout(StringIO()):
                self.assertEqual(REPO_INIT["main"](), 0)

        remote_refs.assert_called_once_with([
            "ls-remote",
            "--symref",
            "https://example.test/manifests.git",
            "HEAD",
            "refs/heads/*",
            "refs/tags/*",
        ])
        initialize.assert_called_once()
        self.assertEqual(initialize.call_args.args[4], "refs/tags/v1.0")
        self.assertIsNone(initialize.call_args.args[5])
        self.assertEqual(initialize.call_args.args[6], "zc_p_c0.xml")

    def test_main_uses_configured_manifest_remote_for_d_variant(self):
        manifest_url = "https://git.swf.i.mercedes-benz.com/yangtze/zc/zc_d/manifests.git"
        initialize = mock.Mock(return_value=0)
        existing_remote = mock.Mock(return_value="https://example.test/zc-p-manifests.git")
        select_revision = mock.Mock(return_value=("main", None))
        replacements = {
            "_prompt_for_variant": lambda: "d",
            "find_variant_root": lambda variant, cwd: Path("zc_d"),
            "find_manifest_url": existing_remote,
            "_find_repo_launcher": lambda root, cwd: Path("repo"),
            "_select_revision": select_revision,
            "list_manifest_names": lambda url, revision, cache_dir, upstream_branch: [
                "zc_d_c0.xml"
            ],
            "_initialize_repo": initialize,
        }

        with mock.patch.dict(REPO_INIT["main"].__globals__, replacements):
            with redirect_stdout(StringIO()):
                self.assertEqual(REPO_INIT["main"](), 0)

        existing_remote.assert_not_called()
        select_revision.assert_called_once_with(manifest_url, "d")
        initialize.assert_called_once_with(
            Path("repo"),
            Path.cwd().resolve(),
            manifest_url,
            "d",
            "main",
            None,
            "zc_d_c0.xml",
        )

    def test_common_init_uses_the_shared_manifest_for_every_variant(self):
        fake_init = types.ModuleType("pt_init")
        fake_init.main = mock.Mock(return_value=17)
        with mock.patch.dict(sys.modules, {"pt_init": fake_init}):
            common_init = runpy.run_path(REPO_SCRIPTS / "init/pt_init_common.py")
            self.assertEqual(common_init["main"](), 17)

        self.assertEqual(
            fake_init.VARIANT_MANIFEST_URLS,
            {
                variant: "https://git.swf.i.mercedes-benz.com/yangtze/zc/manifests"
                for variant in ("p", "r", "f", "d")
            },
        )
        fake_init.main.assert_called_once_with()

    def test_main_prompts_for_matching_manifest_remote_when_variant_is_missing(self):
        initialize = mock.Mock(return_value=0)
        manifest_names = mock.Mock(side_effect=[
            ["zc_p_c0.xml"],
            ["zc_r_c0.xml"],
        ])
        prompt_for_url = mock.Mock(return_value="https://example.test/zc-r-manifests.git")

        def choose_recovery(title, items, label):
            self.assertEqual(title, "Manifest recovery")
            return next(item for item in items if item[0] == "url")

        replacements = {
            "_prompt_for_variant": lambda: "r",
            "find_variant_root": lambda variant, cwd: None,
            "find_manifest_url": lambda root: "https://example.test/zc-p-manifests.git",
            "_find_repo_launcher": lambda root, cwd: Path("repo"),
            "_select_revision": lambda url, variant: ("main", None),
            "list_manifest_names": manifest_names,
            "_select_item": choose_recovery,
            "_prompt_for_manifest_url": prompt_for_url,
            "_initialize_repo": initialize,
        }

        with mock.patch.dict(REPO_INIT["main"].__globals__, replacements):
            with redirect_stdout(StringIO()):
                self.assertEqual(REPO_INIT["main"](), 0)

        prompt_for_url.assert_called_once_with("r")
        self.assertEqual(manifest_names.call_count, 2)
        initialize.assert_called_once_with(
            Path("repo"),
            Path.cwd().resolve(),
            "https://example.test/zc-r-manifests.git",
            "r",
            "main",
            None,
            "zc_r_c0.xml",
        )

    def test_repo_tool_bootstrap_reuses_local_checkout_without_overwriting(self):
        if not shutil.which("git"):
            self.skipTest("Git is required for the local repo-tool fixture.")

        with tempfile.TemporaryDirectory(prefix=".check-repo-tool-bootstrap-", dir=ROOT) as directory:
            base = Path(directory)
            source = base / "repo-tool"
            source.mkdir()
            subprocess.run(["git", "init", "--quiet", str(source)], check=True)
            subprocess.run(
                ["git", "-C", str(source), "checkout", "--quiet", "-b", "main"],
                check=True,
            )
            subprocess.run(
                ["git", "-C", str(source), "config", "user.name", "Repo Init Test"],
                check=True,
            )
            subprocess.run(
                ["git", "-C", str(source), "config", "user.email", "repo-init@example.test"],
                check=True,
            )
            (source / "main.py").write_text("# repo tool entry point\n")
            (source / "repo").write_text("#!/usr/bin/env python3\n")
            subprocess.run(["git", "-C", str(source), "add", "main.py", "repo"], check=True)
            subprocess.run(
                ["git", "-C", str(source), "commit", "--quiet", "-m", "repo tool"],
                check=True,
            )

            target = base / "workspace"
            target.mkdir()
            launcher = source / "repo"
            target_launcher = REPO_INIT["_prepare_repo_tool"](launcher, target)
            self.assertEqual(target_launcher, target / ".repo" / "repo" / "repo")
            self.assertEqual((target / ".repo" / "repo" / "main.py").read_text(),
                             "# repo tool entry point\n")

            (target / ".repo" / "repo" / "main.py").write_text("# user-owned tool checkout\n")
            self.assertEqual(REPO_INIT["_prepare_repo_tool"](launcher, target), target_launcher)
            self.assertEqual((target / ".repo" / "repo" / "main.py").read_text(),
                             "# user-owned tool checkout\n")

    def test_commit_init_uses_variant_manifest_and_upstream_branch(self):
        with tempfile.TemporaryDirectory(prefix=".check-repo-init-command-", dir=ROOT) as directory:
            base = Path(directory)
            target = base / "workspace"
            target.mkdir()
            launcher = base / "repo.py"
            arguments_file = base / "arguments.json"
            launcher.write_text(
                "import json, os, sys\n"
                "with open(os.environ['REPO_INIT_TEST_ARGS'], 'w', encoding='utf-8') as output:\n"
                "    json.dump(sys.argv[1:], output)\n"
            )

            with mock.patch.dict(os.environ, {
                "REPO_INIT_TEST_ARGS": str(arguments_file),
                "PYTHONHOME": "invalid-python-home",
                "PYTHONPATH": "invalid-python-path",
            }):
                with mock.patch("builtins.input", return_value="y"):
                    with redirect_stdout(StringIO()):
                        result = REPO_INIT["_initialize_repo"](
                            launcher,
                            target,
                            "https://example.test/manifests.git",
                            "p",
                            "0123456789abcdef",
                            "main",
                        )

            self.assertEqual(result, 0)
            self.assertEqual(json.loads(arguments_file.read_text()), [
                "init",
                "--manifest-url",
                "https://example.test/manifests.git",
                "--manifest-branch",
                "0123456789abcdef",
                "--manifest-name",
                "zc_p_c0.xml",
                "--manifest-depth",
                "1",
                "--no-clone-bundle",
                "--manifest-upstream-branch",
                "main",
            ])

    def test_commit_lookup_fetches_only_recent_history(self):
        if not shutil.which("git"):
            self.skipTest("Git is required for the local remote fixture.")

        with tempfile.TemporaryDirectory(prefix=".check-repo-init-", dir=ROOT) as directory:
            base = Path(directory)
            remote = base / "manifest.git"
            worktree = base / "worktree"
            subprocess.run(["git", "init", "--quiet", "--bare", str(remote)], check=True)
            subprocess.run(["git", "init", "--quiet", str(worktree)], check=True)
            subprocess.run(
                ["git", "-C", str(worktree), "checkout", "--quiet", "-b", "main"],
                check=True,
            )
            subprocess.run(
                ["git", "-C", str(worktree), "config", "user.name", "Repo Init Test"],
                check=True,
            )
            subprocess.run(
                ["git", "-C", str(worktree), "config", "user.email", "repo-init@example.test"],
                check=True,
            )

            expected = []
            for index in range(3):
                (worktree / "manifest.xml").write_text(f"<manifest>{index}</manifest>\n")
                subprocess.run(["git", "-C", str(worktree), "add", "manifest.xml"], check=True)
                subprocess.run(
                    ["git", "-C", str(worktree), "commit", "--quiet", "-m", f"commit-{index}"],
                    check=True,
                )
                commit = subprocess.check_output(
                    ["git", "-C", str(worktree), "rev-parse", "HEAD"],
                    text=True,
                ).strip()
                expected.insert(0, commit)

            subprocess.run(
                ["git", "-C", str(worktree), "remote", "add", "origin", str(remote)],
                check=True,
            )
            subprocess.run(
                ["git", "-C", str(worktree), "push", "--quiet", "origin", "main"],
                check=True,
            )

            commits = REPO_INIT["list_recent_commits"](
                str(remote),
                "main",
                base / "cache" / "zc_p.git",
                limit=3,
            )

            self.assertEqual([commit[0] for commit in commits], expected)
            self.assertEqual([commit[2] for commit in commits], ["commit-2", "commit-1", "commit-0"])


class PlaygroundChecks(unittest.TestCase):
    def test_shell_syntax(self):
        for shell in {BASH, "/bin/bash"}:
            if Path(shell).is_file():
                for script in ("install.sh", "lib/environment.sh", "lib/rustifiedgit.sh", "lib/portable.sh",
                               "lib/yazi.sh", "lib/msys2.sh", "lib/interactive.sh", "lib/packages.sh", "lib/unix.sh",
                               "templates/bash/bashrc"):
                    subprocess.run([shell, "-n", str(ROOT / script)], check=True)

    def test_bash_template_is_seeded_and_reports_missing_tools(self):
        with tempfile.TemporaryDirectory(prefix="pd-bashrc-") as directory:
            base = Path(directory)
            playground = base / "playground"
            generate = 'set -eu; PD_ROOT=$1; . "$2/lib/environment.sh"; pd_write_environment'
            subprocess.run([BASH, "-c", generate, "check", shell_path(playground), shell_path(ROOT)], check=True)
            bashrc = playground / "config/bash/bashrc"
            self.assertEqual(bashrc.read_bytes(), (ROOT / "templates/bash/bashrc").read_bytes())
            bashrc_text = bashrc.read_text()
            for machine_path in ("C:/MTC/playground", r"C:\MTC\playground", "/c/MTC/playground"):
                self.assertNotIn(machine_path, bashrc_text)
            helper = base / "personal-tools.bash"
            helper.write_text("printf 'external helper was sourced\\n'\n")
            environment = dict(os.environ, MSYSTEM="UCRT64", PERSONAL_TOOLS_BASH=shell_path(helper))
            environment.pop("PERSONAL_TOOLS_ROOT", None)
            environment.pop("PD_GHS_COMPDB_ROOT", None)
            script = r'''
command() {
  if [ "$#" -ge 2 ] && [ "$1" = -v ]; then
    case "$2" in cygpath|fzf|yazi|mktemp|rm|zoxide) return 1 ;; esac
  fi
  builtin command "$@"
}
uname() { printf 'Linux\n'; }
source "$1"
printf 'PD_PLAYGROUND_ROOT=%s\n' "$PD_PLAYGROUND_ROOT"
printf 'PERSONAL_TOOLS_ROOT=%s\n' "${PERSONAL_TOOLS_ROOT-unset}"
'''

            result = subprocess.run(
                [BASH, "--noprofile", "--norc", "-i", "-c", script, "check", shell_path(bashrc)],
                env=environment, capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            values = dict(line.split("=", 1) for line in result.stdout.splitlines() if "=" in line)
            self.assertEqual(values["PERSONAL_TOOLS_ROOT"], values["PD_PLAYGROUND_ROOT"])
            self.assertNotIn("external helper was sourced", result.stdout)
            for name in ("cygpath", "fzf", "yazi", "mktemp", "rm", "zoxide"):
                self.assertIn(f"{name} is not available", result.stderr)

            environment.pop("MSYSTEM", None)
            environment.pop("PERSONAL_TOOLS_ROOT", None)
            result = subprocess.run(
                [BASH, "--noprofile", "--norc", "-i", "-c", script, "check", shell_path(bashrc)],
                env=environment, capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("PERSONAL_TOOLS_ROOT=unset", result.stdout)
            self.assertNotIn("personal-tools:", result.stderr)

    def test_interactive_catalog_and_selected_msys2_packages(self):
        catalog = {}
        for line in (ROOT / "lib/interactive-tools.tsv").read_text().splitlines():
            if not line or line.startswith("#"):
                continue
            tool, _label, platforms = line.split("\t")
            catalog[tool] = set(platforms.split(","))
        self.assertIn("notepadpp", catalog)
        self.assertEqual(catalog["notepadpp"], {"windows"})
        self.assertNotIn("tmux", catalog)
        self.assertNotIn("pwsh", catalog)
        self.assertEqual(catalog["yazi"], {"macos", "linux", "windows"})

        with tempfile.TemporaryDirectory(prefix="pd-interactive-") as directory:
            base = Path(directory)
            msys = base / "msys2"
            pacman = msys / "usr" / "bin" / "pacman.exe"
            log = base / "pacman-args"
            pacman.parent.mkdir(parents=True)
            executable(pacman, "#!/bin/sh\nprintf '%s\\n' \"$@\" > " + shlex.quote(str(log)) + "\n")
            script = (
                'set -euo pipefail\n'
                'PD_MSYS2_ROOT="$1"\n'
                'PD_SELECTION_MODE=explicit\n'
                'PD_SELECTED_TOOLS=yazi,git,rustifiedgit,wezterm\n'
                'PD_YAZI_HELPERS=0\n'
                'PD_RUSTIFIEDGIT_DEV=0\n'
                'PD_MSYS2_PRESERVE_INSTALLED=0\n'
                'PD_MSYS2_READ_ONLY=0\n'
                '. "$2/lib/msys2.sh"\n'
                'pd_install_msys2_packages\n'
            )
            subprocess.run([BASH, "-c", script, "fixture", shell_path(msys), shell_path(ROOT)], check=True)
            packages = log.read_text().splitlines()
            self.assertEqual(packages[:3], ["-S", "--needed", "--noconfirm"])
            self.assertIn("bash", packages)
            self.assertIn("git", packages)
            self.assertEqual(len(packages), len(set(packages)))
            self.assertNotIn("tmux", packages)
            self.assertNotIn("mingw-w64-ucrt-x86_64-rust", packages)
            self.assertNotIn("mingw-w64-ucrt-x86_64-ffmpeg", packages)
            self.assertNotIn("mingw-w64-ucrt-x86_64-fzf", packages)

            log.write_text("")
            helper_script = script.replace("PD_YAZI_HELPERS=0", "PD_YAZI_HELPERS=1")
            subprocess.run([BASH, "-c", helper_script, "fixture", shell_path(msys), shell_path(ROOT)], check=True)
            helper_packages = log.read_text().splitlines()
            self.assertIn("mingw-w64-ucrt-x86_64-ffmpeg", helper_packages)
            self.assertNotIn("mingw-w64-ucrt-x86_64-rust", helper_packages)

    def test_previews_never_call_installers_or_create_root(self):
        with tempfile.TemporaryDirectory(prefix="pd-check-") as directory:
            base = Path(directory)
            marker = base / "forbidden"
            guards = base / "guards"
            guards.mkdir()
            for name in ("sudo", "brew", "git", "curl", "pacman", "powershell.exe"):
                executable(guards / name, "#!/bin/sh\ntouch " + shlex.quote(str(marker)) + "\nexit 99\n")
            environment = dict(os.environ, PATH=str(guards) + os.pathsep + os.environ["PATH"])
            for platform in ("macos", "linux", "windows"):
                result = subprocess.run(
                    [BASH, str(ROOT / "install.sh"), "--dry-run", "--platform", platform,
                     "--root", shell_path(base / "must-not-exist")],
                    env=environment, capture_output=True, text=True,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("Interactive selection is required", result.stdout)
                self.assertIn("/install", result.stdout)
                self.assertIn("/config", result.stdout)
                self.assertIn("/bin", result.stdout)
                self.assertFalse(marker.exists())
                self.assertFalse((base / "must-not-exist").exists())
                selection_environment = dict(
                    environment,
                    PD_SELECTION_MODE="explicit",
                    PD_SELECTED_TOOLS="bash,yazi,fzf,codex",
                )
                selected = subprocess.run(
                    [BASH, str(ROOT / "install.sh"), "--dry-run", "--platform", platform,
                     "--root", shell_path(base / "must-not-exist")],
                    env=selection_environment, capture_output=True, text=True,
                )
                self.assertEqual(selected.returncode, 0, selected.stderr)
                self.assertIn("Selected tools: bash,yazi,fzf,codex", selected.stdout)
                self.assertFalse(marker.exists())
                self.assertFalse((base / "must-not-exist").exists())

            removed_selector = subprocess.run(
                [BASH, str(ROOT / "install.sh"), "--dry-run", "--tools", "bash",
                 "--root", shell_path(base / "must-not-exist")],
                env=environment, capture_output=True, text=True,
            )
            self.assertNotEqual(removed_selector.returncode, 0)
            self.assertIn("Unknown option: --tools", removed_selector.stderr)
            self.assertFalse(marker.exists())
            self.assertFalse((base / "must-not-exist").exists())

    def test_codex_only_preview_skips_other_installs(self):
        result = subprocess.run(
            [BASH, str(ROOT / "install.sh"), "--dry-run", "--only-codex"],
            capture_output=True, text=True, check=True,
        )
        self.assertIn("Codex", result.stdout)
        self.assertNotIn("Create an isolated Homebrew", result.stdout)
        self.assertNotIn("Build https://", result.stdout)

    def test_rustifiedgit_dev_preview_and_invalid_modes(self):
        runtime_environment = dict(
            os.environ, PD_SELECTION_MODE="explicit", PD_SELECTED_TOOLS="rustifiedgit"
        )
        runtime = subprocess.run(
            [BASH, str(ROOT / "install.sh"), "--dry-run"],
            env=runtime_environment, capture_output=True, text=True, check=True,
        )
        if os.name == "nt":
            self.assertIn("RustifiedGit uses the pinned prebuilt Windows release", runtime.stdout)
        else:
            self.assertIn("RustifiedGit is cloned under", runtime.stdout)
            self.assertIn("latest origin/main", runtime.stdout)
        dev_environment = dict(
            os.environ, PD_SELECTION_MODE="explicit", PD_SELECTED_TOOLS="git"
        )
        result = subprocess.run(
            [BASH, str(ROOT / "install.sh"), "--dry-run", "--rustifiedgit-dev"],
            env=dev_environment, capture_output=True, text=True, check=True,
        )
        self.assertIn("Selected tools: git", result.stdout)
        self.assertIn("RustifiedGit development checkout:", result.stdout)
        for arguments in (
            ["--rustifiedgit-dev", "--only-codex"],
            ["--rustifiedgit-dev", "--download-only"],
        ):
            result = subprocess.run(
                [BASH, str(ROOT / "install.sh"), *arguments],
                capture_output=True, text=True,
            )
            self.assertNotEqual(result.returncode, 0, arguments)
        result = subprocess.run(
            [BASH, str(ROOT / "install.sh"), "--download-only"],
            env=runtime_environment, capture_output=True, text=True,
        )
        if os.name == "nt":
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("Verified offline bundle", result.stdout)
        else:
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("moving origin/main", result.stderr)

    def test_msys2_read_only_preview_is_windows_only(self):
        result = subprocess.run(
            [BASH, str(ROOT / "install.sh"), "--dry-run", "--platform", "windows", "--msys2-read-only"],
            capture_output=True, text=True, check=True,
        )
        self.assertIn("Read-only reuse fails explicitly", result.stdout)
        invalid = subprocess.run(
            [BASH, str(ROOT / "install.sh"), "--dry-run", "--platform", "linux", "--msys2-read-only"],
            capture_output=True, text=True,
        )
        self.assertNotEqual(invalid.returncode, 0)

    def test_manual_activation_preview_leaves_root_absent(self):
        with tempfile.TemporaryDirectory(prefix="terminal-preview-") as directory:
            target = Path(directory) / "not-installed"
            result = subprocess.run([BASH, str(ROOT / "install.sh"), "--dry-run", "--no-activate",
                                     "--root", shell_path(target)], capture_output=True, text=True, check=True)
            self.assertIn("Leave profiles and persistent PATH unchanged", result.stdout)
            self.assertNotIn("Register " + shell_path(target), result.stdout)
            self.assertFalse(target.exists())

    def test_default_is_source_only_and_registration_is_explicit(self):
        result = subprocess.check_output([BASH, str(ROOT / "install.sh"), "--dry-run"], text=True)
        expected_root = shell_path(ROOT.parent / "output")
        self.assertIn("Root: " + expected_root, result)
        self.assertIn("Leave profiles and persistent PATH unchanged", result)
        activated = subprocess.check_output([BASH, str(ROOT / "install.sh"), "--dry-run", "--activate"], text=True)
        self.assertIn("Opt in to registering ", activated)

    def test_invalid_arguments_fail(self):
        for arguments in (
            ["--wat"], ["--root"], ["--root", "relative"],
            ["--root", "/"], ["--platform", "windows"],
            ["--dry-run", "--platform", "unknown"],
            ["--dry-run", "--rustifiedgit-ref", "main; touch /tmp/forbidden"],
        ):
            result = subprocess.run([BASH, str(ROOT / "install.sh")] + arguments,
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0, arguments)

    def test_native_windows_only(self):
        for name in ("install.sh", "install.ps1", "wezterm.lua", "lib/environment.sh"):
            self.assertNotRegex(ROOT.joinpath(name).read_text().lower(), r"\bwsl(?:\.exe)?\b")

    def test_environment_and_launchers_handle_spaces_and_quotes(self):
        with tempfile.TemporaryDirectory(prefix=".check-environment-", dir=ROOT) as directory:
            base = Path(directory)
            playground = base / "play ground's"
            user = base / "user"
            target = playground / "install/mock/bin/codex"
            executable(target, '#!/bin/sh\nprintf "%s\\n" "$CODEX_HOME" "$@"\n')
            script = """
set -eu
die() { printf '%s' "$*" >&2; exit 1; }
PD_ROOT=$1
PD_USER_HOME=$2
PD_OS=macos
PD_SKIP_DESKTOP_PATH=1
mkdir -p "$PD_ROOT/bin" "$PD_ROOT/tmp" "$PD_USER_HOME"
. "$3/lib/environment.sh"
pd_write_environment
pd_write_launcher codex "$PD_ROOT/install/mock/bin/codex"
pd_register_path
pd_register_path
"""
            environment = dict(os.environ, XDG_CONFIG_HOME=shell_path(user / ".config"))
            executable(playground / "bin/codex", "#!/bin/sh\n# Managed playground launcher.\nexit 0\n")
            subprocess.run([BASH, "-c", script, "check", shell_path(playground), shell_path(user), shell_path(ROOT)],
                           env=environment, check=True)
            subprocess.run([BASH, "-c", script, "check", shell_path(playground), shell_path(user), shell_path(ROOT)],
                           env=environment, check=True)
            self.assertTrue((playground / "bin/codex").is_dir())
            self.assertTrue((playground / "bin/codex/codex").is_file())
            for name in (".bashrc", ".bash_profile", ".profile", ".zshrc", ".zprofile"):
                content = (user / name).read_text()
                self.assertEqual(content.count("# >>> pd-playground PATH >>>"), 1)
            argument = "one argument; $(must-not-run)"
            result = subprocess.run(launcher_command(playground / "bin/codex/codex", argument),
                                    env=environment, check=True, capture_output=True, text=True)
            codex_home = (playground / "config/codex").as_posix() if os.name == "nt" else str(playground / "config/codex")
            self.assertEqual(result.stdout.splitlines(),
                             [codex_home, argument])
            if shutil.which("zsh"):
                probe = '. ' + shlex.quote(shell_path(playground / "config/shell/env.sh")) + '; command -v codex'
                result = subprocess.run(["zsh", "-f", "-c", probe],
                                        check=True, capture_output=True, text=True)
                self.assertEqual(result.stdout.strip(), shell_path(playground / "bin/codex/codex"))

    def test_script_seeding_skips_generated_vscode_outputs(self):
        with tempfile.TemporaryDirectory(prefix="pd-script-seeding-") as directory:
            base = Path(directory)
            repository = base / "repository"
            installer = repository / "installer"
            scripts = repository / "scripts"
            playground = base / "playground"
            installer.mkdir(parents=True)
            (scripts / "compdb").mkdir(parents=True)
            (scripts / "vscode/compile_commands/r").mkdir(parents=True)
            (scripts / "vscode/zc_r").mkdir(parents=True)
            (scripts / "compdb/helper.py").write_text("source script", encoding="utf-8")
            (scripts / "vscode/compile_commands/r/database.json").write_text(
                "generated database", encoding="utf-8"
            )
            (scripts / "vscode/zc_r/appl.code-workspace").write_text(
                "generated workspace", encoding="utf-8"
            )

            seed_scripts = (
                'set -eu; PD_ROOT=$1; PD_DIR=$2; '
                '. "$3/lib/environment.sh"; pd_seed_scripts'
            )
            subprocess.run(
                [
                    BASH,
                    "-c",
                    seed_scripts,
                    "check",
                    shell_path(playground),
                    shell_path(installer),
                    shell_path(ROOT),
                ],
                check=True,
            )

            self.assertEqual(
                (playground / "scripts/compdb/helper.py").read_text(encoding="utf-8"),
                "source script",
            )
            self.assertFalse(
                (playground / "scripts/vscode/compile_commands/r/database.json").exists()
            )
            self.assertFalse(
                (playground / "scripts/vscode/zc_r/appl.code-workspace").exists()
            )

    def test_refuses_launcher_target_outside_playground(self):
        with tempfile.TemporaryDirectory(prefix=".check-launcher-", dir=ROOT) as directory:
            script = 'die() { exit 9; }; PD_ROOT=$1; . "$2/lib/environment.sh"; pd_write_launcher codex /usr/bin/codex'
            result = subprocess.run([BASH, "-c", script, "check", shell_path(directory), shell_path(ROOT)])
            self.assertEqual(result.returncode, 9)

    def test_ai_editor_and_yazi_launchers_isolate_data_and_preserve_arguments(self):
        if os.name == "nt":
            self.skipTest("Git Bash does not model native Unix process and path semantics.")
        with tempfile.TemporaryDirectory(prefix="terminal-apps-") as directory:
            playground = Path(directory) / "tool root's"
            for name in ("copilot", "code", "yazi", "git"):
                target = playground / "install/fixture" / name
                source = 'import json,os,sys; print(json.dumps({"env":dict(os.environ),"args":sys.argv[1:]}))'
                if os.name == "nt":
                    executable(target, "#!/bin/sh\nexec " + shlex.quote(shell_path(sys.executable)) +
                               " -c " + shlex.quote(source) + ' "$@"\n')
                else:
                    executable(target, '#!' + sys.executable + '\n' + source.replace("; ", "\n") + "\n")
            generate = '''
set -eu
PD_ROOT=$1
PD_OS=macos
mkdir -p "$PD_ROOT/bin"
. "$2/lib/environment.sh"
pd_write_environment
for name in copilot code yazi git; do pd_write_launcher "$name" "$PD_ROOT/install/fixture/$name"; done
'''
            subprocess.run([BASH, "-c", generate, "check", shell_path(playground), shell_path(ROOT)], check=True)
            argument = "file's name; $(must-not-run).txt"
            for name in ("copilot", "code", "yazi", "git"):
                launcher_groups = {"copilot": "copilot", "code": "code", "yazi": "yazi", "git": "git"}
                actual = json.loads(subprocess.check_output(
                    launcher_command(playground / "bin" / launcher_groups[name] / name, argument), text=True))
                self.assertEqual(actual["args"][-1], argument)
                for variable, relative in (("XDG_CONFIG_HOME", "config"), ("XDG_CACHE_HOME", "cache"),
                    ("XDG_STATE_HOME", "state"), ("TMPDIR", "tmp")):
                    if name == "git":
                        self.assertEqual(actual["env"].get(variable), os.environ.get(variable))
                    else:
                        self.assertEqual(shell_path(actual["env"][variable]), shell_path(playground / relative))
                self.assertEqual(actual["env"].get("GIT_CONFIG_GLOBAL"), os.environ.get("GIT_CONFIG_GLOBAL"))
                self.assertFalse((playground / "config/git").exists())
                if name == "copilot":
                    self.assertEqual(shell_path(actual["env"]["COPILOT_HOME"]), shell_path(playground / "config/copilot"))
                    self.assertEqual(shell_path(actual["env"]["COPILOT_CACHE_HOME"]), shell_path(playground / "cache/copilot"))
                    self.assertEqual(actual["env"]["COPILOT_AUTO_UPDATE"], "false")
                if name == "code":
                    self.assertEqual(shell_path(actual["env"]["VSCODE_PORTABLE"]), shell_path(playground / "config/vscode"))
                    self.assertEqual(actual["args"][0], "--user-data-dir")
                    self.assertEqual(actual["args"][2], "--extensions-dir")
                    self.assertEqual(shell_path(actual["args"][1]), shell_path(playground / "config/vscode/user-data"))
                    self.assertEqual(shell_path(actual["args"][3]), shell_path(playground / "config/vscode/extensions"))
                if name == "yazi":
                    self.assertEqual(shell_path(actual["env"]["YAZI_CONFIG_HOME"]),
                                     shell_path(playground / "config/yazi"))

    def test_rustifiedgit_launcher_selects_its_config_and_preserves_arguments(self):
        with tempfile.TemporaryDirectory(prefix=".check-rustifiedgit-launcher-", dir=ROOT) as directory:
            playground = Path(directory) / "play ground's"
            user = Path(directory) / "user"
            executable(playground / "install/rustifiedgit/bin/rustifiedgit",
                       '#!/bin/sh\nprintf "%s\\n" "$@"\n')
            script = '''
set -eu
die() { printf '%s' "$*" >&2; exit 1; }
PD_ROOT=$1
mkdir -p "$PD_ROOT/bin"
. "$2/lib/environment.sh"
pd_write_environment
pd_write_launcher rustifiedgit "$PD_ROOT/install/rustifiedgit/bin/rustifiedgit"
'''
            subprocess.run([BASH, "-c", script, "check", shell_path(playground), shell_path(ROOT)], check=True)
            argument = "repo's directory; $(must-not-run)"
            output = subprocess.check_output(
                launcher_command(playground / "bin/rustifiedgit/rustifiedgit", "-p", argument), text=True)
            self.assertEqual(output.splitlines(), ["--use-config-dir", shell_path(playground / "config/rustifiedgit"), "-p", argument])

    def test_rustifiedgit_copilot_config_is_seeded_and_user_config_is_preserved(self):
        template = ROOT / "templates/rustifiedgit/config.yml"
        template_text = template.read_text()
        self.assertIn("key: '<alt+c>'", template_text)
        self.assertIn("context: global", template_text)
        self.assertIn("wezterm cli split-pane --right --percent 40", template_text)
        self.assertIn("sh -c copilot", template_text)

        with tempfile.TemporaryDirectory(prefix="pd-rustifiedgit-copilot-") as directory:
            playground = Path(directory) / "managed tools root"
            seed = 'set -eu; PD_ROOT=$1; . "$2/lib/environment.sh"; pd_seed_templates'
            subprocess.run(
                [BASH, "-c", seed, "check", shell_path(playground), shell_path(ROOT)],
                check=True,
            )
            config = playground / "config/rustifiedgit/config.yml"
            self.assertEqual(config.read_bytes(), template.read_bytes())

            user_config = "customCommands: []\n"
            config.write_text(user_config)
            subprocess.run(
                [BASH, "-c", seed, "check", shell_path(playground), shell_path(ROOT)],
                check=True,
            )
            self.assertEqual(config.read_text(), user_config)

    def test_wezterm_launcher_is_grouped_and_selects_its_config(self):
        with tempfile.TemporaryDirectory(prefix=".check-wezterm-launcher-", dir=ROOT) as directory:
            playground = Path(directory) / "play ground's"
            executable(playground / "install/wezterm/bin/wezterm",
                       '#!/bin/sh\nprintf "%s\\n" "$@"\n')
            executable(playground / "bin/wezterm",
                       "#!/bin/sh\n# Managed playground launcher.\nexit 0\n")
            script = '''
set -eu
die() { printf '%s\\n' "$*" >&2; exit 1; }
PD_ROOT=$1
PD_OS=linux
. "$2/lib/environment.sh"
pd_write_environment
pd_write_launcher wezterm "$PD_ROOT/install/wezterm/bin/wezterm"
'''
            subprocess.run([BASH, "-c", script, "check", shell_path(playground), shell_path(ROOT)], check=True)
            launcher = playground / "bin/wezterm/wezterm"
            self.assertTrue(launcher.is_file())
            self.assertTrue((playground / "bin/wezterm").is_dir())
            argument = "repo's directory; $(must-not-run)"
            output = subprocess.check_output(launcher_command(launcher, argument), text=True)
            self.assertEqual(output.splitlines(), [
                "--config-file", shell_path(playground / "config/wezterm/wezterm.lua"), argument,
            ])

        with tempfile.TemporaryDirectory(prefix=".check-wezterm-unmanaged-", dir=ROOT) as directory:
            playground = Path(directory) / "playground"
            legacy_launcher = playground / "bin/wezterm"
            original = "#!/bin/sh\n# User-owned launcher.\nexit 0\n"
            executable(legacy_launcher, original)
            migration = subprocess.run(
                [BASH, "-c", script, "check", shell_path(playground), shell_path(ROOT)],
                capture_output=True, text=True,
            )
            self.assertNotEqual(migration.returncode, 0)
            self.assertIn("unmanaged launcher", migration.stderr)
            self.assertEqual(legacy_launcher.read_text(), original)

    def test_extra_activation_keeps_existing_commands_first_and_is_idempotent(self):
        with tempfile.TemporaryDirectory(prefix=".check-extra-activation-", dir=ROOT) as directory:
            base = Path(directory)
            playground = base / "play ground's"
            existing = base / "existing"
            executable(existing / "yazi", "#!/bin/sh\nexit 0\n")
            executable(playground / "bin/yazi/yazi", "#!/bin/sh\nexit 0\n")
            executable(playground / "bin/wezterm/terminal-nested-fixture", "#!/bin/sh\nexit 0\n")
            executable(playground / "bin/terminal-extra-fixture", "#!/bin/sh\nexit 0\n")
            generate = 'set -eu; PD_ROOT=$1; . "$2/lib/environment.sh"; pd_write_environment'
            subprocess.run([BASH, "-c", generate, "check", shell_path(playground), shell_path(ROOT)], check=True)
            script_tools = playground / "scripts/gitlab-tools"
            self.assertEqual((script_tools / "pt_gitlab_api.py").read_bytes(),
                             (REPO_SCRIPTS / "gitlab-tools/pt_gitlab_api.py").read_bytes())
            self.assertFalse((script_tools / "__pycache__").exists())
            executable(script_tools / "terminal-script-fixture", "#!/bin/sh\nexit 0\n")
            deep_script_directory = script_tools / "depth-fixture"
            executable(deep_script_directory / "terminal-script-deep-fixture", "#!/bin/sh\nexit 0\n")
            probe = (
                '. "$1"; . "$1"; type -P yazi; command -v terminal-extra-fixture; '
                'command -v terminal-script-fixture; '
                'command -v terminal-script-deep-fixture || printf "not-found\\n"; '
                'command -v terminal-nested-fixture; '
                'printf "%s\\n" "$PATH"'
            )
            environment = dict(
                os.environ,
                PATH=str(existing) + os.pathsep + str(playground / "bin") + os.pathsep + os.environ["PATH"],
                PD_PLAYGROUND_PATH_DEPTH="1",
            )
            environment.pop("PD_GHS_COMPDB_ROOT", None)
            ghs_compdb_root = None
            if os.name == "nt":
                ghs_compdb_root = base / "ghs-compdb"
                ghs_compdb_root.mkdir()
                environment["PD_GHS_COMPDB_ROOT"] = shell_path(ghs_compdb_root)
            shells = {BASH, "/bin/bash"}
            if shutil.which("zsh"):
                shells.add(shutil.which("zsh"))
            for shell in shells:
                if not Path(shell).is_file():
                    continue
                result = subprocess.check_output([shell, "-c", probe, "check", shell_path(playground / "config/shell/env-extra.sh")],
                                                 env=environment, text=True).splitlines()
                self.assertEqual(result[0], shell_path(existing / "yazi"))
                self.assertEqual(result[1], shell_path(playground / "bin/terminal-extra-fixture"))

                self.assertEqual(result[2], shell_path(script_tools / "terminal-script-fixture"))
                self.assertEqual(result[3], "not-found")
                self.assertEqual(result[4], shell_path(playground / "bin/wezterm/terminal-nested-fixture"))
                entries = result[5].split(":")
                managed = [
                    shell_path(playground / "bin"),
                    shell_path(playground / "scripts"),
                    shell_path(script_tools),
                    shell_path(playground / "scripts/init"),
                    shell_path(playground / "scripts/reset"),
                    shell_path(playground / "bin/wezterm"),
                    shell_path(playground / "bin/yazi"),
                ]
                if ghs_compdb_root is not None:
                    managed.append(shell_path(ghs_compdb_root))
                self.assertEqual(entries[-len(managed):], managed)
                for entry in managed:
                    self.assertEqual(entries.count(entry), 1)

            deep_environment = dict(environment, PD_PLAYGROUND_PATH_DEPTH="2")
            deep_probe = '. "$1"; command -v terminal-script-deep-fixture'
            deep_result = subprocess.check_output(
                [BASH, "-c", deep_probe, "check", shell_path(playground / "config/shell/env-extra.sh")],
                env=deep_environment, text=True,
            ).strip()
            self.assertEqual(deep_result, shell_path(deep_script_directory / "terminal-script-deep-fixture"))
            root_only_result = subprocess.check_output(
                [BASH, "-c",
                 '. "$1"; command -v terminal-script-fixture || printf "not-found\\n"',
                 "check", shell_path(playground / "config/shell/env-extra.sh")],
                env=dict(environment, PD_PLAYGROUND_PATH_DEPTH="0"), text=True,
            ).strip()
            self.assertEqual(root_only_result, "not-found")

            invalid_environment = dict(environment, PD_PLAYGROUND_PATH_DEPTH="invalid")
            invalid_depth = subprocess.run(
                [BASH, "-c", '. "$1" || exit $?; printf "unexpected success\\n"',
                 "check", shell_path(playground / "config/shell/env-extra.sh")],
                env=invalid_environment, capture_output=True, text=True,
            )
            self.assertNotEqual(invalid_depth.returncode, 0)
            self.assertIn("PD_PLAYGROUND_PATH_DEPTH", invalid_depth.stderr)

            primary_path = subprocess.check_output(
                [BASH, "-c", '. "$1"; command -v terminal-script-fixture; printf "%s\\n" "$PATH"',
                 "check", shell_path(playground / "config/shell/env.sh")],
                env=environment, text=True,
            ).splitlines()
            self.assertEqual(primary_path[0], shell_path(script_tools / "terminal-script-fixture"))
            self.assertEqual(primary_path[1].split(":")[:7], [
                shell_path(playground / "bin"),
                shell_path(playground / "scripts"),
                shell_path(script_tools),
                shell_path(playground / "scripts/init"),
                shell_path(playground / "scripts/reset"),
                shell_path(playground / "bin/wezterm"),
                shell_path(playground / "bin/yazi"),
            ])

            powershell = shutil.which("pwsh")
            if powershell:
                powershell_environment = dict(environment)
                if ghs_compdb_root is not None:
                    powershell_environment["PD_GHS_COMPDB_ROOT"] = str(ghs_compdb_root)
                expected_directories = [
                    playground / "bin",
                    playground / "scripts",
                    script_tools,
                    playground / "scripts/init",
                    playground / "scripts/reset",
                    playground / "bin/wezterm",
                    playground / "bin/yazi",
                ]
                if ghs_compdb_root is not None:
                    expected_directories.append(ghs_compdb_root)
                subprocess.run([powershell, "-NoProfile", "-File", str(ROOT / "tests/check-activation.ps1"),
                                "-ActivationFile", str(playground / "config/shell/env-extra.ps1"),
                                "-PathDepth", "1", "-ExpectedDirectoriesBase64",
                                base64.b64encode(json.dumps(
                                    [str(path) for path in expected_directories]).encode("utf-8")).decode("ascii")],
                               env=powershell_environment,
                               check=True)

    def test_personal_script_entrypoints_use_pt_prefix(self):
        scripts = REPO_SCRIPTS
        unprefixed = []
        for path in scripts.rglob("*"):
            if not path.is_file() or path.suffix not in {".cmd", ".py", ".ps1", ".sh"}:
                continue
            name = path.name
            if name in {"__init__.py", "__main__.py"}:
                continue
            if name.startswith("test_"):
                if not name.startswith("test_pt_"):
                    unprefixed.append(path.relative_to(scripts).as_posix())
            elif not name.startswith("pt_"):
                unprefixed.append(path.relative_to(scripts).as_posix())
        self.assertEqual(unprefixed, [])
        self.assertTrue((scripts / "pt").is_file())

        catalog = scripts / "pt.commands.tsv"
        self.assertTrue(catalog.is_file())
        for line in catalog.read_text(encoding="utf-8").splitlines():
            if not line or line.startswith("#"):
                continue
            command_id, _label, runner, target = line.split("\t", 3)
            if runner == "builtin":
                continue
            self.assertTrue(command_id.startswith("pt_"), command_id)
            self.assertTrue((scripts / target).is_file(), target)

    def test_remove_git_index_locks_only_under_git_directories(self):
        powershell = shutil.which("pwsh") or shutil.which("powershell")
        if not powershell:
            self.skipTest("PowerShell is required for the index-lock cleanup script.")

        script = REPO_SCRIPTS / "pt_remove-git-index-locks.ps1"
        with tempfile.TemporaryDirectory(prefix="pd-index-locks-", dir=ROOT) as directory:
            root = Path(directory)
            direct_lock = root / "repo/.git/index.lock"
            nested_lock = root / "nested/repo/.git/worktrees/linked/index.lock"
            unrelated_lock = root / "repo/index.lock"
            for lock in (direct_lock, nested_lock, unrelated_lock):
                lock.parent.mkdir(parents=True, exist_ok=True)
                lock.write_text("fixture", encoding="utf-8")

            command = [
                powershell,
                "-NoProfile",
                "-File",
                str(script),
                "-Path",
                str(root),
            ]
            subprocess.run([*command, "-WhatIf"], check=True, capture_output=True, text=True)
            self.assertTrue(direct_lock.exists())
            self.assertTrue(nested_lock.exists())
            self.assertTrue(unrelated_lock.exists())

            subprocess.run(command, check=True, capture_output=True, text=True)
            self.assertFalse(direct_lock.exists())
            self.assertFalse(nested_lock.exists())
            self.assertTrue(unrelated_lock.exists())

    def test_ghs_compdb_parser_converts_and_writes_clangd_database(self):
        parser_script = REPO_SCRIPTS / "compdb/pt_ghs_compdb.py"
        with tempfile.TemporaryDirectory(prefix="pd-ghs-compdb-") as directory:
            base = Path(directory)
            source_database = base / "compile_commands.json"
            output_database = base / "compile_commands_clangd.json"
            clangd_directory = base / "clangd"
            entry = {
                "directory": "/work",
                "file": "src/main.c",
                "arguments": [
                    "Build/Common/gh_wrapper/gh_wrapper.exe",
                    "-MD",
                    "-MF",
                    "out.d",
                    "-c",
                    "-cpu=rh850g4mh",
                    "-pragma_asm_inline",
                    "-registermode=32",
                    "--prototype_errors",
                    "-passsource",
                    "-gsize",
                    "-g",
                    "-inline_prologue",
                    "-reserve_r2",
                    "-additional_sda_reg=0",
                    "-rh850_abi=ghs2014",
                    "-no_callt",
                    "--no_commons",
                    "-ignore_callt_state_in_interrupts",
                    "-delete",
                    "-prepare_dispose",
                    "-shorten_moves",
                    "-shorten_loads",
                    "-large_sda",
                    "-sda=0",
                    "-dual_debug",
                    "--short_enum",
                    "-Ogeneral",
                    "-c99",
                    "-Wa,-preprocess_assembly_files",
                    "-preprocess_assembly_files",
                    "-Wall",
                    "-DTEST=1",
                    "-Iinclude",
                    "-c",
                    "src/main.c",
                    "-o",
                    "out.o",
                ],
            }
            source_database.write_text(json.dumps([entry]), encoding="utf-8")
            python_environment = dict(os.environ)
            python_environment.pop("PYTHONHOME", None)
            python_environment.pop("PYTHONPATH", None)

            subprocess.run(
                [
                    sys.executable,
                    str(parser_script),
                    str(source_database),
                    "--compiler",
                    "clang",
                    "--output",
                    str(output_database),
                    "--clangd-directory",
                    str(clangd_directory),
                ],
                env=python_environment,
                check=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )

            converted = json.loads(output_database.read_text(encoding="utf-8"))
            self.assertEqual(
                converted[0]["arguments"],
                [
                    "clang",
                    "-MD",
                    "-MF",
                    "out.d",
                    "-c",
                    "-g",
                    "-fshort-enums",
                    "-std=c99",
                    "-Wall",
                    "-DTEST=1",
                    "-Iinclude",
                    "-c",
                    "src/main.c",
                    "-o",
                    "out.o",
                ],
            )
            self.assertEqual(converted[0]["directory"], entry["directory"])
            self.assertEqual(converted[0]["file"], entry["file"])
            self.assertEqual(
                (clangd_directory / "compile_commands.json").read_bytes(),
                output_database.read_bytes(),
            )

    def test_pt_clangd_command_does_not_require_parser_environment(self):
        dispatcher = REPO_SCRIPTS / "pt"
        with tempfile.TemporaryDirectory(prefix="pd-pt-clangd-") as directory:
            fake_bin = Path(directory) / "bin"
            executable(
                fake_bin / "powershell.exe",
                '#!/usr/bin/env bash\nprintf "<%s>\\n" "$@"\n',
            )
            environment = dict(os.environ)
            environment["PATH"] = str(fake_bin) + os.pathsep + environment.get("PATH", "")
            environment.update(
                {
                    "PT_SERIES": "d",
                    "PT_PROJECT_SUFFIX": "Appl",
                    "PT_PROJECT_ROOT_DIRECTORY": "C:/MTC",
                    "PT_VARIANT_ROOT_DIRECTORY": "C:/MTC/zc_d",
                    "PT_WORKSPACE_DIRECTORY": "C:/MTC/vs_code_workspaces",
                }
            )
            environment.pop("PT_PARSER_PATH", None)

            result = subprocess.run(
                launcher_command(dispatcher, "clangd-cc"),
                env=environment,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=True,
            )

            self.assertIn("<-ParserPath>\n<>\n", result.stdout)
            self.assertNotIn("requires PT_PARSER_PATH", result.stderr)

    def test_workspace_generator_falls_back_to_bundled_parser(self):
        if os.name != "nt":
            self.skipTest("The workspace generator requires Windows paths.")
        powershell = shutil.which("pwsh")
        if not powershell:
            self.skipTest("PowerShell 7 is required for the workspace generator test.")

        with tempfile.TemporaryDirectory(prefix="pd-workspace-parser-") as directory:
            base = Path(directory)
            workspace_directory = base / "workspaces"
            project_root = base / "project"
            variant_root = project_root / "zc_d"
            for folder in (
                "ZC_D_C0_Appl",
                "SIP_Appl",
                "ZC_D_C0_Hsm",
                "Shared",
                "Dependencies",
                "Build",
                "Scripts",
                "Testing",
            ):
                (variant_root / folder).mkdir(parents=True, exist_ok=True)

            environment = dict(os.environ)
            environment["PT_PARSER_PATH"] = str(base / "missing-parser.py")
            environment.pop("PT_PERSONAL_TOOLS_SCRIPTS_DIRECTORY", None)
            subprocess.run(
                [
                    powershell,
                    "-NoLogo",
                    "-NoProfile",
                    "-File",
                    str(REPO_SCRIPTS / "vscode/pt_generate-vscode-workspaces.ps1"),
                    "-WorkspaceDirectory",
                    str(workspace_directory),
                    "-ProjectRootDirectory",
                    str(project_root),
                    "-Variants",
                    "d",
                    "-WorkspaceNames",
                    "appl",
                ],
                env=environment,
                check=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )

            workspace = json.loads(
                (workspace_directory / "zc_d/d_appl.code-workspace").read_text(
                    encoding="utf-8"
                )
            )
            for setting_name in (
                "files.exclude",
                "files.watcherExclude",
                "search.exclude",
            ):
                excludes = workspace["settings"][setting_name]
                self.assertIs(excludes.get("**/bazel_wsp"), True)
                self.assertIs(excludes.get("**/bazel_wsp/**"), True)
            task = next(item for item in workspace["tasks"]["tasks"] if item["label"] == "pt")
            self.assertEqual(
                task["options"]["env"]["PT_PARSER_PATH"].replace("\\", "/"),
                (REPO_SCRIPTS / "compdb/pt_ghs_compdb.py").as_posix(),
            )
            self.assertEqual(
                task["options"]["env"]["PT_PERSONAL_TOOLS_SCRIPTS_DIRECTORY"].replace(
                    "\\", "/"
                ),
                REPO_SCRIPTS.as_posix(),
            )
            clangd_folder = next(
                (
                    folder
                    for folder in workspace["folders"]
                    if folder["name"] == "clangd compile_commands"
                ),
                None,
            )
            self.assertIsNotNone(clangd_folder)
            expected_clangd_directory = (
                workspace_directory / "compile_commands" / "d" / "ZC_D_C0_Appl" / "clangd"
            )
            actual_clangd_directory = (
                workspace_directory / "zc_d" / clangd_folder["path"]
            )
            self.assertEqual(
                os.path.normcase(os.path.abspath(actual_clangd_directory)),
                os.path.normcase(os.path.abspath(expected_clangd_directory)),
            )
            self.assertTrue(expected_clangd_directory.is_dir())
            clangd_argument = next(
                argument
                for argument in workspace["settings"]["clangd.arguments"]
                if argument.startswith("--compile-commands-dir=")
            )
            self.assertEqual(
                os.path.normcase(
                    os.path.normpath(clangd_argument.split("=", 1)[1])
                ),
                os.path.normcase(os.path.normpath(str(expected_clangd_directory))),
            )

    def test_workspace_generator_supports_unified_roots_across_variants(self):
        if os.name != "nt":
            self.skipTest("The workspace generator requires Windows paths.")
        powershell = shutil.which("pwsh")
        if not powershell:
            self.skipTest("PowerShell 7 is required for the workspace generator test.")

        with tempfile.TemporaryDirectory(prefix="pd-workspace-unified-") as directory:
            base = Path(directory)
            workspace_directory = base / "workspaces"
            project_root = base / "project"
            unified_root = project_root / "ZC_Unified"
            scripts_directory = REPO_SCRIPTS
            generator_path = ROOT.parent / "scripts/vscode/pt_generate-vscode-workspaces.ps1"
            parser_path = scripts_directory / "compdb/pt_ghs_compdb.py"
            (project_root / "ZC_Releases").mkdir(parents=True)

            for folder in ("Shared", "Build", "Scripts", "bazel-out"):
                (unified_root / folder).mkdir(parents=True, exist_ok=True)
            for series in ("P", "R", "F", "D"):
                for folder in (
                    f"ZC_{series}_C0_Appl",
                    f"ZC_{series}_C0_Hsm",
                    "SIP_Appl",
                ):
                    (unified_root / folder).mkdir(parents=True, exist_ok=True)
            raw_database = unified_root / "ZC_R_C0_Appl" / "compile_commands.json"
            raw_database.write_text(
                json.dumps(
                    [
                        {
                            "directory": str(raw_database.parent),
                            "file": "src/main.c",
                            "arguments": ["ghs.exe", "-c", "src/main.c"],
                        }
                    ]
                ),
                encoding="utf-8",
            )

            def powershell_literal(value):
                return "'" + str(value).replace("'", "''") + "'"

            runner = base / "generate-unified-workspaces.ps1"
            runner.write_text(
                "$ErrorActionPreference = 'Stop'\n"
                "function global:Read-Host { param([string] $Prompt) "
                'throw "Unexpected prompt: $Prompt" }\n'
                f"& {powershell_literal(generator_path)} "
                f"-WorkspaceDirectory {powershell_literal(workspace_directory)} "
                f"-ProjectRootDirectory {powershell_literal(project_root)} "
                f"-PersonalToolsScriptsDirectory {powershell_literal(scripts_directory)} "
                f"-ParserPath {powershell_literal(parser_path)} "
                "-Variants @('p', 'r', 'f', 'd') -WorkspaceNames @('appl')\n",
                encoding="utf-8",
            )
            environment = dict(os.environ)
            for name in (
                "PT_WORKSPACE_DIRECTORY",
                "PT_PROJECT_ROOT_DIRECTORY",
                "PT_PERSONAL_TOOLS_SCRIPTS_DIRECTORY",
                "PT_PARSER_PATH",
            ):
                environment.pop(name, None)

            subprocess.run(
                [powershell, "-NoLogo", "-NoProfile", "-File", str(runner)],
                env=environment,
                check=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )

            refresh_task_environment = None
            for series in ("p", "r", "f", "d"):
                workspace_path = (
                    workspace_directory
                    / f"zc_{series}"
                    / f"{series}_appl_ZC_Unified.code-workspace"
                )
                workspace = json.loads(workspace_path.read_text(encoding="utf-8"))
                folder_names = {folder["name"] for folder in workspace["folders"]}
                self.assertIn(f"ZC_{series.upper()}_C0_Appl", folder_names)
                self.assertIn("Shared", folder_names)
                self.assertIn("Build", folder_names)
                self.assertIn("Scripts", folder_names)
                self.assertIn("bazel-out", folder_names)
                self.assertNotIn("Dependencies", folder_names)
                self.assertNotIn("Testing", folder_names)
                settings = workspace["settings"]
                for setting_name in (
                    "files.exclude",
                    "files.watcherExclude",
                    "search.exclude",
                ):
                    exclusions = settings[setting_name]
                    self.assertFalse(
                        any(
                            pattern == "**/bazel-out"
                            or pattern.startswith("**/bazel-out/")
                            for pattern in exclusions
                        ),
                        setting_name,
                    )
                    other_project_pattern = (
                        f"**/ZC_{series.upper()}_C0_Bm"
                    )
                    self.assertIn(other_project_pattern, exclusions)
                    self.assertIn(f"{other_project_pattern}/**", exclusions)
                    self.assertNotIn(
                        f"**/ZC_{series.upper()}_C0_Appl", exclusions
                    )
                    self.assertNotIn(
                        f"**/ZC_{series.upper()}_C0_Hsm", exclusions
                    )
                clangd_folder = next(
                    folder
                    for folder in workspace["folders"]
                    if folder["name"] == "clangd compile_commands"
                )
                expected_clangd_directory = (
                    workspace_directory
                    / "compile_commands"
                    / series
                    / "ZC_Unified"
                    / f"ZC_{series.upper()}_C0_Appl"
                    / "clangd"
                )
                actual_clangd_directory = (
                    workspace_directory / f"zc_{series}" / clangd_folder["path"]
                )
                self.assertEqual(
                    os.path.normcase(os.path.abspath(actual_clangd_directory)),
                    os.path.normcase(os.path.abspath(expected_clangd_directory)),
                )
                self.assertTrue(expected_clangd_directory.is_dir())

                task = next(
                    item
                    for item in workspace["tasks"]["tasks"]
                    if item["label"] == "pt"
                )
                task_environment = task["options"]["env"]
                self.assertEqual(task_environment["PT_SERIES"], series)
                self.assertEqual(task_environment["PT_PROJECT_SUFFIX"], "Appl")
                self.assertEqual(
                    os.path.normcase(
                        os.path.normpath(
                            task_environment["PT_PROJECT_ROOT_DIRECTORY"]
                        )
                    ),
                    os.path.normcase(os.path.normpath(str(project_root))),
                )
                self.assertEqual(
                    os.path.normcase(
                        os.path.normpath(
                            task_environment["PT_VARIANT_ROOT_DIRECTORY"]
                        )
                    ),
                    os.path.normcase(os.path.normpath(str(unified_root))),
                )
                if series == "r":
                    refresh_task_environment = task_environment
                    refresh_input = next(
                        item
                        for item in workspace["tasks"]["inputs"]
                        if item["id"] == "ptCommand"
                    )
                    self.assertIn(
                        "pt_refresh-clangd-databases", refresh_input["options"]
                    )
                    self.assertEqual(
                        os.path.normcase(
                            os.path.normpath(
                                task_environment["PT_WORKSPACE_DIRECTORY"]
                            )
                        ),
                        os.path.normcase(os.path.normpath(str(workspace_directory))),
                    )

            self.assertIsNotNone(refresh_task_environment)
            python_executable = Path(sys.executable)
            if python_executable.name.lower() != "python.exe":
                self.skipTest("The clangd refresh task requires python.exe on PATH.")
            fake_bin = base / "bin"
            fake_bin.mkdir()
            shutil.copy2(os.environ["COMSPEC"], fake_bin / "clang.exe")
            refresh_environment = dict(os.environ)
            for name, value in refresh_task_environment.items():
                if name.startswith("PT_"):
                    refresh_environment[name] = value
            refresh_environment["PATH"] = os.pathsep.join(
                (
                    str(fake_bin),
                    str(python_executable.parent),
                    refresh_environment.get("PATH", ""),
                )
            )
            refresh_environment.pop("PYTHONHOME", None)
            refresh_environment.pop("PYTHONPATH", None)
            subprocess.run(
                launcher_command(
                    REPO_SCRIPTS / "pt", "pt_refresh-clangd-databases"
                ),
                env=refresh_environment,
                check=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            database_store = (
                workspace_directory
                / "compile_commands"
                / "r"
                / "ZC_Unified"
                / "ZC_R_C0_Appl"
            )
            converted_database = database_store / "compile_commands_clangd.json"
            clangd_database = database_store / "clangd" / "compile_commands.json"
            self.assertTrue(converted_database.is_file())
            self.assertEqual(
                converted_database.read_bytes(), clangd_database.read_bytes()
            )
            converted_entry = json.loads(
                converted_database.read_text(encoding="utf-8")
            )[0]
            self.assertEqual(
                os.path.normcase(converted_entry["arguments"][0]),
                os.path.normcase(str(fake_bin / "clang.exe")),
            )

    def test_pt_dispatcher_supports_interactive_cancel_and_direct_dispatch(self):
        dispatcher = REPO_SCRIPTS / "pt"
        cancelled = subprocess.run(
            [
                BASH,
                "-c",
                'printf "q\\n" | bash "$1"',
                "check",
                shell_path(dispatcher),
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            check=True,
        )
        self.assertIn("Select a command number or name", cancelled.stdout)
        self.assertIn("pt_init_common", cancelled.stdout)

        with tempfile.TemporaryDirectory(prefix=".check-pt-dispatch-", dir=ROOT) as directory:
            scripts = Path(directory)
            fixture_dispatcher = scripts / "pt"
            shutil.copy2(dispatcher, fixture_dispatcher)
            (scripts / "pt.commands.tsv").write_text(
                "# command\tdescription\trunner\ttarget\n"
                "pt_echo\tEcho arguments\tbash\tpt_echo.sh\n"
                "pt_reset\tReset fixture\tbash\tpt_echo.sh\n",
                encoding="utf-8",
            )
            (scripts / "pt_echo.sh").write_text(
                'printf "%s\\n" "$@"\n',
                encoding="utf-8",
            )
            result = subprocess.run(
                launcher_command(fixture_dispatcher, "pt_echo", "argument with spaces"),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=True,
            )
            self.assertEqual(result.stdout, "argument with spaces\n")
            reset_result = subprocess.run(
                launcher_command(fixture_dispatcher, "reset", "--include-ignored"),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=True,
            )
            self.assertEqual(reset_result.stdout, "--include-ignored\n")

    def test_repo_init_scripts_are_seeded(self):
        with tempfile.TemporaryDirectory(prefix=".check-repo-init-seed-", dir=ROOT) as directory:
            playground = Path(directory) / "playground"
            seed_scripts = (
                'set -eu; PD_ROOT=$1; PD_DIR=$2; '
                '. "$PD_DIR/lib/environment.sh"; pd_seed_scripts'
            )
            subprocess.run(
                [BASH, "-c", seed_scripts, "check", shell_path(playground), shell_path(ROOT)],
                check=True,
            )

            for script in (
                "init/pt_init.py",
                "init/pt_init.cmd",
                "init/pt_init.sh",
                "init/pt_init_common.py",
                "init/pt_init_common.cmd",
                "init/pt_init_common.sh",
                "reset/pt_reset.sh",
                "pt",
                "pt.commands.tsv",
                "compdb/pt_ghs_compdb.py",
                "compdb/pt_refresh-clangd-databases.ps1",
                "vscode/pt_generate-vscode-workspaces.ps1",
            ):
                self.assertEqual(
                    (playground / "scripts" / script).read_bytes(),
                    (REPO_SCRIPTS / script).read_bytes(),
                )
            subprocess.run(
                [
                    BASH,
                    "-c",
                    'test -x "$1"',
                    "check",
                    shell_path(playground / "scripts/pt"),
                ],
                check=True,
            )
            listed = subprocess.run(
                launcher_command(playground / "scripts/pt", "--list"),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=True,
            )
            self.assertIn("pt_generate-vscode-workspaces", listed.stdout)
            self.assertIn("pt_refresh-clangd-databases", listed.stdout)
            self.assertFalse((playground / "scripts/__pycache__").exists())

    def test_yazi_empty_cwd_file_does_not_convert_empty_path(self):
        with tempfile.TemporaryDirectory(prefix="pd-yazi-cwd-") as directory:
            base = Path(directory)
            playground = base / "managed tools root"
            selected = playground / "selected directory"
            selected.mkdir(parents=True)
            cygpath_log = base / "cygpath-log"
            generate = 'set -eu; PD_ROOT=$1; PD_OS=macos; . "$2/lib/environment.sh"; pd_write_environment'
            subprocess.run([BASH, "-c", generate, "check", shell_path(playground), shell_path(ROOT)], check=True)
            script = r'''
. "$1" || exit
cygpath() {
  printf '%s\n' "$1" >> "$PD_TEST_CYGPATH_LOG"
  case "$1" in
    -m|-u)
      if [ -z "${2:-}" ]; then
        printf '%s\n' 'cygpath: called with an empty path' >&2
        return 1
      fi
      printf '%s\n' "$2" ;;
    *) return 2 ;;
  esac
}
command() {
  if [ "$#" -ge 2 ] && [ "$1" = -v ] && [ "$2" = yazi ]; then return 0; fi
  if [ "$1" = yazi ]; then
    shift
    local pd_test_cwd_file=
    while [ "$#" -gt 0 ]; do
      if [ "$1" = --cwd-file ] && [ "$#" -ge 2 ]; then
        pd_test_cwd_file=$2
        shift 2
      else
        shift
      fi
    done
    [ -n "$pd_test_cwd_file" ] || return 1
    if [ -n "$PD_TEST_YAZI_OUTPUT" ]; then
      printf '%s' "$PD_TEST_YAZI_OUTPUT" > "$pd_test_cwd_file"
    else
      printf '\n' > "$pd_test_cwd_file"
    fi
    return 0
  fi
  builtin command "$@"
}
uname() { printf 'MINGW64_NT\n'; }
before=$PWD
PD_TEST_YAZI_OUTPUT=
export PD_TEST_YAZI_OUTPUT
yazi || exit
[ "$PWD" = "$before" ] || exit 1
PD_TEST_YAZI_OUTPUT=$PD_TEST_SELECTED_CWD
export PD_TEST_YAZI_OUTPUT
yazi || exit
[ "$PWD" = "$PD_TEST_SELECTED_CWD" ]
'''
            environment = dict(
                os.environ,
                PD_TEST_CYGPATH_LOG=shell_path(cygpath_log),
                PD_TEST_SELECTED_CWD=shell_path(selected),
            )
            subprocess.run(
                [BASH, "-c", script, "check", shell_path(playground / "config/shell/env-extra.sh")],
                env=environment, check=True,
            )
            self.assertEqual(cygpath_log.read_text().splitlines(), ["-u"])

    def test_yazi_uses_managed_launcher_when_path_shadows_yazi(self):
        with tempfile.TemporaryDirectory(prefix="pd-yazi-shadow-") as directory:
            base = Path(directory)
            playground = base / "managed tools root"
            selected = playground / "selected directory"
            shadow_bin = base / "shadow-bin"
            selected.mkdir(parents=True)
            shadow_bin.mkdir()
            generate = 'set -eu; PD_ROOT=$1; PD_OS=macos; . "$2/lib/environment.sh"; pd_write_environment'
            subprocess.run([BASH, "-c", generate, "check", shell_path(playground), shell_path(ROOT)], check=True)

            managed_yazi = playground / "bin/yazi/yazi"
            managed_yazi.parent.mkdir(parents=True)
            managed_yazi.write_text(r'''#!/bin/sh
printf 'managed\n' >> "$PD_TEST_YAZI_LOG"
pd_cwd_file=
while [ "$#" -gt 0 ]; do
  if [ "$1" = --cwd-file ] && [ "$#" -ge 2 ]; then
    pd_cwd_file=$2
    shift 2
  else
    shift
  fi
done
[ -n "$pd_cwd_file" ] || exit 91
printf '%s\n' "$PD_TEST_SELECTED_CWD" > "$pd_cwd_file"
''')
            managed_yazi.chmod(0o755)
            shadow_yazi = shadow_bin / "yazi"
            shadow_yazi.write_text(r'''#!/bin/sh
printf 'shadow\n' >> "$PD_TEST_YAZI_LOG"
exit 92
''')
            shadow_yazi.chmod(0o755)

            script = r'''
export MSYSTEM=MSYS2
PATH="$PD_TEST_SHADOW_BIN:/usr/bin"
export PATH
. "$1" || exit
cygpath() {
  case "$1" in -u|-m) printf '%s\n' "$2" ;; *) return 64 ;; esac
}
uname() { printf 'MINGW64_NT\n'; }
[ "$(type -P yazi)" = "$PD_TEST_SHADOW_YAZI" ] || exit 2
yazi || exit
[ "$PWD" = "$PD_TEST_SELECTED_CWD" ]
'''
            log = base / "yazi-launcher.log"
            environment = dict(
                os.environ,
                PD_TEST_SELECTED_CWD=shell_path(selected),
                PD_TEST_SHADOW_BIN=shell_path(shadow_bin),
                PD_TEST_SHADOW_YAZI=shell_path(shadow_yazi),
                PD_TEST_YAZI_LOG=shell_path(log),
            )
            subprocess.run(
                [BASH, "-c", script, "check", shell_path(playground / "config/shell/env-extra.sh")],
                env=environment, check=True,
            )
            self.assertEqual(log.read_text().splitlines(), ["managed"])

    def test_copilot_inline_images_are_disabled_in_seeded_settings(self):
        with tempfile.TemporaryDirectory(prefix="pd-copilot-settings-") as directory:
            playground = Path(directory) / "managed tools root"
            generate = 'set -eu; PD_ROOT=$1; PD_OS=macos; . "$2/lib/environment.sh"; pd_write_environment'
            subprocess.run([BASH, "-c", generate, "check", shell_path(playground), shell_path(ROOT)], check=True)
            settings = json.loads((playground / "config/copilot/settings.json").read_text())
            self.assertIs(settings.get("inlineImages"), False)
            self.assertEqual(settings.get("model"), "gpt-6-luna")
            self.assertEqual(settings.get("effortLevel"), "max")
            self.assertEqual(settings.get("contextTier"), "long_context")

    def test_yazi_full_menu_and_helpers_are_seeded(self):
        with tempfile.TemporaryDirectory(prefix="pd-yazi-menu-") as directory:
            playground = Path(directory) / "managed tools root"
            generate = 'set -eu; PD_ROOT=$1; PD_OS=macos; . "$2/lib/environment.sh"; pd_write_environment'
            subprocess.run([BASH, "-c", generate, "check", shell_path(playground), shell_path(ROOT)], check=True)
            config = playground / "config/yazi"
            yazi_config = (config / "yazi.toml").read_text()
            self.assertIn('url = "*.{ps1,PS1}", use = [ "psexe",', yazi_config)
            self.assertIn(
                'wezterm.cmd cli spawn --pane-id "%WEZTERM_PANE%" --cwd "%d1" -- cmd.exe /d /c pwsh.cmd -NoLogo -NoExit -File "%s1"',
                yazi_config,
            )
            self.assertIn("open_offset = [0, 1, 80, 24]", yazi_config)
            self.assertNotIn(r"C:\MTC\d_t", yazi_config)
            for relative in (
                "scripts/open-copilot-tab.ps1",
                "scripts/run-copilot.ps1",
                "plugins/compare-menu.yazi/main.lua",
            ):
                self.assertTrue((config / relative).is_file(), relative)

    @unittest.skipUnless(shutil.which("tmux"), "tmux is unavailable")
    def test_tmux_template_keeps_system_shell_unless_managed_bash_exists(self):
        with tempfile.TemporaryDirectory(prefix=".check-tmux-shell-", dir=ROOT) as directory:
            playground = Path(directory) / "root space's"
            generate = 'set -eu; PD_ROOT=$1; . "$2/lib/environment.sh"; pd_write_environment'
            subprocess.run([BASH, "-c", generate, "check", shell_path(playground), shell_path(ROOT)], check=True)
            environment = dict(os.environ, PD_PLAYGROUND_ROOT=shell_path(playground),
                               HOME=shell_path(playground / "state/home"), BASH_ENV="", ENV="")
            environment.pop("TMUX", None)
            for managed_bash in (False, True):
                with self.subTest(managed_bash=managed_bash):
                    if managed_bash:
                        executable(playground / "bin/bash/bash", "#!/bin/sh\nexec " + shlex.quote(shell_path(BASH)) + ' "$@"\n')
                    command = [shutil.which("tmux"), "-S", str(Path(directory) / ("s1" if managed_bash else "s0"))]
                    try:
                        subprocess.run([*command, "-f", os.devnull, "new-session", "-d", "-s", "fixture", "sleep 60"],
                                       env=environment, check=True, capture_output=True, text=True, timeout=10)
                        baseline = subprocess.check_output([*command, "show-options", "-gqv", "default-shell"],
                                                           env=environment, text=True, timeout=10).strip()
                        subprocess.run([*command, "source-file", shell_path(playground / "config/tmux/tmux.conf")],
                                       env=environment, check=True, capture_output=True, text=True, timeout=10)
                        chosen = subprocess.check_output([*command, "show-options", "-gqv", "default-shell"],
                                                         env=environment, text=True, timeout=10).strip()
                        self.assertEqual(chosen, shell_path(playground / "bin/bash/bash") if managed_bash else baseline)
                    finally:
                        subprocess.run([*command, "kill-server"], env=environment,
                                       capture_output=True, timeout=10)

    @unittest.skipUnless(shutil.which("lua") or shutil.which("luajit"), "Lua runtime is unavailable")
    def test_wezterm_template_uses_default_shell_unless_managed_bash_exists(self):
        with tempfile.TemporaryDirectory(prefix=".check-wezterm-shell-", dir=ROOT) as directory:
            playground = Path(directory) / "root space's"
            config_file = playground / "config/wezterm/wezterm.lua"
            config_file.parent.mkdir(parents=True)
            shutil.copyfile(ROOT / "wezterm.lua", config_file)
            probe = Path(directory) / "probe.lua"
            probe.write_text("""
package.preload.wezterm = function()
  return {
    config_file = arg[1],
    target_triple = 'x86_64-unknown-linux-gnu',
    font = function(name) return name end,
  }
end
local config = dofile(arg[1])
assert(config.default_cwd == arg[2])
if arg[3] == 'managed' then
  assert(config.default_prog[1] == arg[2] .. '/bin/bash/bash')
  assert(config.default_prog[2] == '-i')
else
  assert(config.default_prog == nil)
end
""")
            for managed_bash in (False, True):
                with self.subTest(managed_bash=managed_bash):
                    if managed_bash:
                        executable(playground / "bin/bash/bash", "#!/bin/sh\nexit 0\n")
                    subprocess.run([shutil.which("lua") or shutil.which("luajit"), str(probe),
                                    config_file.as_posix(), playground.as_posix(),
                                    "managed" if managed_bash else "default"],
                                   check=True, capture_output=True, text=True, timeout=10)

    def test_folder_relocation_preserves_templates_activation_and_launcher_arguments(self):
        with tempfile.TemporaryDirectory(prefix=".check-relocation-", dir=ROOT) as directory:
            base = Path(directory)
            playground = base / "original root's"
            moved = base / "moved root's"
            existing = base / "existing"
            executable(existing / "codex", "#!/bin/sh\nexit 0\n")
            executable(playground / "bin/terminal-relocation-fixture", "#!/bin/sh\nexit 0\n")
            executable(playground / "install/fixture/bin/codex",
                       '#!/bin/sh\nprintf "%s\\n" "$CODEX_HOME" "$@"\n')
            executable(playground / "install/fixture/bin/bash",
                       "#!/bin/sh\nexec " + shlex.quote(shell_path(BASH)) + ' "$@"\n')
            executable(playground / "install/fixture/bin/git",
                       '#!/bin/sh\nprintf "%s\\n" "${HOME-}" "${XDG_CONFIG_HOME-}" "${GIT_CONFIG_GLOBAL-}" "$@"\n')
            executable(playground / "lib/relocate.sh",
                       '#!/bin/bash\nprintf "%s\\n" "$1" >> "$1/state/relocations"\n')
            generate = """
set -eu
die() { printf '%s\\n' "$*" >&2; exit 1; }
PD_ROOT=$1
PD_OS=macos
. "$2/lib/environment.sh"
pd_write_environment
for name in codex bash git; do pd_write_launcher "$name" "$PD_ROOT/install/fixture/bin/$name"; done
"""
            subprocess.run([BASH, "-c", generate, "check", shell_path(playground), shell_path(ROOT)], check=True)
            template = playground / "templates/yazi/yazi.toml"
            template.write_text(template.read_text() + "\n# customized template\n")
            yazi_config = playground / "config/yazi/yazi.toml"
            yazi_config.unlink()
            wezterm_config = playground / "config/wezterm/wezterm.lua"
            wezterm_config.write_text(wezterm_config.read_text() + "\n-- customized config\n")
            bashrc = playground / "config/bash/bashrc"
            bashrc.write_text(bashrc.read_text() + "\n# customized bashrc\n")
            before = {path.relative_to(playground): path.read_bytes()
                      for path in (template, wezterm_config, bashrc)}
            subprocess.run([BASH, "-c", generate, "check", shell_path(playground), shell_path(ROOT)], check=True)
            self.assertIn("# customized template", yazi_config.read_text())
            for relative, content in before.items():
                self.assertEqual((playground / relative).read_bytes(), content)
            self.assertFalse((playground / "config/git").exists())
            for relative in ("activate.sh", "config/shell/env.sh", "config/shell/env-extra.sh",
                             "config/shell/env-extra.ps1", "config/shell/env.fish",
                             "config/bash/bashrc", "config/tmux/tmux.conf", "bin/codex/codex"):
                self.assertNotIn(shell_path(playground), (playground / relative).read_text())
            shutil.move(str(playground), str(moved))
            for relative, content in before.items():
                self.assertEqual((moved / relative).read_bytes(), content)
            argument = 'file\'s name "double quote"; $(must-not-run)'
            output = subprocess.check_output(launcher_command(moved / "bin/codex/codex", argument), text=True)
            codex_home = (moved / "config/codex").as_posix() if os.name == "nt" else str(moved / "config/codex")
            self.assertEqual(output.splitlines(), [codex_home, argument])
            self.assertEqual((moved / "state/relocations").read_text().strip(), shell_path(moved))
            history = subprocess.check_output(
                launcher_command(moved / "bin/bash/bash", "-c", 'printf "%s\\n" "$HISTFILE"'), text=True)
            self.assertEqual(history.strip(), shell_path(moved / "state/bash/history"))
            environment = dict(os.environ, HOME=shell_path(base / "user"),
                               XDG_CONFIG_HOME=shell_path(base / "user-config"),
                               GIT_CONFIG_GLOBAL=shell_path(base / "user-git"),
                               PD_PLAYGROUND_ROOT=shell_path(playground),
                               PATH=str(existing) + os.pathsep + os.environ["PATH"])
            environment.pop("PD_GHS_COMPDB_ROOT", None)
            output = subprocess.check_output(launcher_command(moved / "bin/git/git", argument),
                                             env=environment, text=True).splitlines()
            self.assertEqual(output, [environment["HOME"], environment["XDG_CONFIG_HOME"],
                                      environment["GIT_CONFIG_GLOBAL"], argument])
            probe = """
. "$1" || exit
. "$1" || exit
command -v codex
command -v terminal-relocation-fixture
printf '%s\\n' "$PD_PLAYGROUND_ROOT" "$HOME" "$XDG_CONFIG_HOME" "$GIT_CONFIG_GLOBAL"
"""
            shells = {BASH}
            if shutil.which("zsh"):
                shells.add(shutil.which("zsh"))
            for shell in shells:
                for relative in ("activate.sh", "config/shell/env-extra.sh"):
                    output = subprocess.check_output(
                        [shell, "-c", probe, "check", shell_path(moved / relative)],
                        env=environment, text=True).splitlines()
                    self.assertEqual(output, [shell_path(existing / "codex"),
                                              shell_path(moved / "bin/terminal-relocation-fixture"), shell_path(moved),
                                              environment["HOME"], environment["XDG_CONFIG_HOME"],
                                              environment["GIT_CONFIG_GLOBAL"]])
            powershell = shutil.which("pwsh") or shutil.which("powershell")
            if powershell:
                expected_directories = [
                    moved / "bin",
                    moved / "scripts",
                    moved / "scripts/gitlab-tools",
                    moved / "scripts/init",
                    moved / "scripts/reset",
                    moved / "bin/bash",
                    moved / "bin/codex",
                    moved / "bin/git",
                ]
                subprocess.run([powershell, "-NoProfile", "-File", str(ROOT / "tests/check-activation.ps1"),
                                "-ActivationFile", str(moved / "config/shell/env-extra.ps1"),
                                "-PathDepth", "1", "-ExpectedDirectoriesBase64",
                                base64.b64encode(json.dumps(
                                    [str(path) for path in expected_directories]).encode("utf-8")).decode("ascii")],
                               env=environment,
                               check=True)
            executable(moved / "lib/relocate.sh", "#!/bin/bash\nexit 23\n")
            failed = subprocess.run(launcher_command(moved / "bin/codex/codex", argument),
                                    capture_output=True, text=True)
            self.assertNotEqual(failed.returncode, 0)
            self.assertEqual(failed.stdout, "")

    def test_posix_activation_requires_an_explicit_resolvable_root(self):
        with tempfile.TemporaryDirectory(prefix=".check-posix-", dir=ROOT) as directory:
            playground = Path(directory) / "root space's"
            generate = 'PD_ROOT=$1; . "$2/lib/environment.sh"; pd_write_environment'
            subprocess.run([BASH, "-c", generate, "check", shell_path(playground), shell_path(ROOT)], check=True)
            posix = shutil.which("dash")
            prefix = "" if posix else "unset BASH_VERSION ZSH_VERSION; "
            shell = [posix] if posix else [BASH, "--posix"]
            source = prefix + '. "$1"'
            for root in ("", shell_path(playground / "missing")):
                result = subprocess.run([*shell, "-c", source, "check",
                                         shell_path(playground / "config/shell/env-extra.sh")],
                                        env=dict(os.environ, PD_PLAYGROUND_ROOT=root), capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("terminal-setup:", result.stderr)
            output = subprocess.check_output(
                [*shell, "-c", source + '; printf "%s\\n" "$PD_PLAYGROUND_ROOT"', "check",
                 shell_path(playground / "config/shell/env-extra.sh")],
                env=dict(os.environ, PD_PLAYGROUND_ROOT=shell_path(playground)), text=True)
            self.assertEqual(output.strip(), shell_path(playground))

    def test_windows_shell_launchers_relocate_private_msys2_but_keep_external_msys2(self):
        with tempfile.TemporaryDirectory(prefix=".check-msys-relocation-", dir=ROOT) as directory:
            base = Path(directory)
            for external in (False, True):
                with self.subTest(external=external):
                    playground = base / ("external tools root" if external else "private tools root")
                    moved = base / ("moved external tools root" if external else "moved private tools root")
                    msys2 = base / "reused-msys2" if external else playground / "install/msys2"
                    executable(msys2 / "usr/bin/fixture.exe",
                               '#!/bin/sh\nprintf "%s\\n" "$PD_PLAYGROUND_MSYS2_ROOT" "$@"\n')
                    generate = """
set -eu
die() { printf '%s\\n' "$*" >&2; exit 1; }
PD_ROOT=$1
PD_MSYS2_ROOT=$2
PD_OS=windows
if ! command -v cygpath >/dev/null 2>&1; then cygpath() { printf '%s\\n' "$2"; }; fi
. "$3/lib/environment.sh"
pd_write_environment
pd_write_launcher rg "$PD_MSYS2_ROOT/usr/bin/fixture.exe"
"""
                    subprocess.run([BASH, "-c", generate, "check", shell_path(playground),
                                    shell_path(msys2), shell_path(ROOT)], check=True)
                    marker = (playground / "config/path/msys2-root.txt").read_text().strip()
                    expected = (msys2.as_posix() if os.name == "nt" else str(msys2)) if external else "install/msys2"
                    self.assertEqual(marker, expected)
                    self.assertNotIn(shell_path(playground), (playground / "bin/rg/rg").read_text())
                    shutil.move(str(playground), str(moved))
                    output = subprocess.check_output(launcher_command(moved / "bin/rg/rg", "one argument"),
                                                     text=True).splitlines()
                    runtime = msys2 if external else moved / "install/msys2"
                    self.assertEqual(output, [shell_path(runtime), "one argument"])

    def test_rustifiedgit_build_cache_and_failed_update_keep_the_previous_binary(self):
        with tempfile.TemporaryDirectory(prefix="terminal-build-") as directory:
            base = Path(directory)
            playground = base / "playground"
            source = base / "source"
            source.mkdir()
            git = shutil.which("git")
            environment = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")

            def source_git(*args):
                return subprocess.check_output([git, "-C", str(source), *args], env=environment, text=True).strip()

            source_git("init", "-qb", "main")
            source_git("config", "user.name", "Installer Test")
            source_git("config", "user.email", "fixture@example.invalid")
            source_git("config", "commit.gpgsign", "false")
            source_git("config", "core.hooksPath", ".test-hooks")
            (source / "Cargo.toml").write_text("fixture\n")
            source_git("add", ".")
            source_git("commit", "-qm", "first")
            first = source_git("rev-parse", "HEAD")
            executable(playground / "install/rust/bin/rustc", "#!/bin/sh\nexit 0\n")
            executable(playground / "install/rust/bin/cargo", r'''#!/bin/sh
set -eu
printf '%s\n' "$*" "$CARGO_HOME" "$RUSTUP_HOME" "$RUSTC" >> "$PD_ROOT/state/build-calls"
cat Cargo.toml >> "$PD_ROOT/state/built-sources"
[ "${PD_TEST_BUILD_FAIL:-0}" != 1 ] || exit 23
while [ "$1" != --target-dir ]; do shift; done
shift
mkdir -p "$1/release"
printf '#!/bin/sh\nprintf "rustifiedgit fixture\\n"\n' > "$1/release/rustifiedgit"
''')
            script = '''
set -euo pipefail
PD_ROOT=$1
PD_INSTALL="$PD_ROOT/install"
PD_TEMP="$PD_ROOT/tmp"
PD_REPO=$2
PD_OS=macos
export PD_ROOT
mkdir -p "$PD_ROOT/state" "$PD_TEMP"
log() { printf '%s\n' "$*"; }
die() { printf '%s' "$*" >&2; exit 1; }
fetch() { exit 91; }
. "$3/lib/rustifiedgit.sh"
install_rustifiedgit
'''

            def install(root=playground, fail=False, offline=False):
                return subprocess.run(
                    [BASH, "-c", script, "check", shell_path(root), source.as_uri(), shell_path(ROOT)],
                    env=dict(environment, PD_TEST_BUILD_FAIL=str(int(fail)), PD_OFFLINE=str(int(offline))),
                    capture_output=True, text=True,
                )

            missing_offline = base / "offline"
            result = install(missing_offline, offline=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Offline RustifiedGit installation requires an existing clone", result.stderr)
            self.assertFalse((missing_offline / "src/RustifiedGit").exists())

            result = install()
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            checkout = playground / "src/RustifiedGit"
            self.assertTrue((checkout / ".git").is_dir())
            self.assertEqual(
                subprocess.check_output(
                    [git, "-C", str(checkout), "config", "--get", "remote.origin.url"],
                    env=environment, text=True,
                ).strip(), source.as_uri(),
            )
            self.assertEqual(subprocess.check_output(
                [git, "-C", str(checkout), "rev-parse", "refs/remotes/origin/main"],
                env=environment, text=True,
            ).strip(), first)
            binary = playground / "install/rustifiedgit/bin/rustifiedgit"
            previous = binary.read_bytes()
            build_calls = playground / "state/build-calls"
            calls = build_calls.read_text()
            self.assertIn("build --release --locked --target-dir", calls)
            self.assertIn(shell_path(playground / "cache/cargo"), calls)
            self.assertIn(shell_path(playground / "install/rustup"), calls)
            (checkout / "Cargo.toml").write_text("local edit\n")
            (checkout / "untracked.txt").write_text("keep me\n")
            result = install()
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(build_calls.read_text(), calls)
            self.assertEqual((checkout / "Cargo.toml").read_text(), "local edit\n")
            self.assertEqual((checkout / "untracked.txt").read_text(), "keep me\n")

            result = install(offline=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("Using cached RustifiedGit origin/main", result.stdout)
            self.assertEqual(build_calls.read_text(), calls)

            (source / "Cargo.toml").write_text("updated fixture\n")
            source_git("add", "Cargo.toml")
            source_git("commit", "-qam", "second")
            second = source_git("rev-parse", "HEAD")
            result = install(fail=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(binary.read_bytes(), previous)
            self.assertEqual((playground / "state/rustifiedgit.commit").read_text().strip(), first)
            self.assertEqual(subprocess.check_output(
                [git, "-C", str(checkout), "rev-parse", "HEAD"], env=environment, text=True,
            ).strip(), first)
            self.assertEqual((checkout / "Cargo.toml").read_text(), "local edit\n")
            self.assertEqual((checkout / "untracked.txt").read_text(), "keep me\n")
            result = install(offline=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual((playground / "state/rustifiedgit.commit").read_text().strip(), second)
            self.assertIn("--offline", build_calls.read_text())
            self.assertNotIn("local edit", (playground / "state/built-sources").read_text())
            final_calls = build_calls.read_text()
            result = install()
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(build_calls.read_text(), final_calls)

    def test_rustifiedgit_dev_clone_preserves_changes_and_activates_after_relocation(self):
        git = shutil.which("git")
        if not git:
            self.skipTest("Git is required for the local clone fixture.")
        with tempfile.TemporaryDirectory(prefix="rustifiedgit-dev-") as directory:
            base = Path(directory)
            upstream = base / "upstream"
            upstream.mkdir()
            environment = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")

            def upstream_git(*args):
                return subprocess.check_output(
                    [git, "-C", str(upstream), *args], env=environment, text=True
                ).strip()

            upstream_git("init", "-qb", "main")
            upstream_git("config", "user.name", "Installer Test")
            upstream_git("config", "user.email", "fixture@example.invalid")
            upstream_git("config", "commit.gpgsign", "false")
            (upstream / "Cargo.toml").write_text("fixture\n")
            upstream_git("add", ".")
            upstream_git("commit", "-qm", "fixture")
            upstream_url = upstream.as_uri()
            playground = base / "playground"
            (playground / "config/shell").mkdir(parents=True)
            (playground / "config/path").mkdir(parents=True)
            (playground / "config/path/msys2-root.txt").write_text("install/msys2\n")
            (playground / "install/msys2/ucrt64/bin").mkdir(parents=True)
            (playground / "install/msys2/usr/bin").mkdir(parents=True)
            (playground / "config/shell/env.sh").write_text(r'''
_pd_playground_root="$(CDPATH= cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
export PD_PLAYGROUND_ROOT="$_pd_playground_root"
export PATH="$PD_PLAYGROUND_ROOT/bin:$PATH"
unset _pd_playground_root
''')
            shell_script = r'''
set -euo pipefail
PD_ROOT=$1
PD_INSTALL="$PD_ROOT/install"
PD_TEMP="$PD_ROOT/tmp"
PD_TOOL_BIN="$PD_INSTALL/conda/bin"
PD_OS=windows
PD_MSYS2_ROOT="$PD_INSTALL/msys2"
PD_REPO=$2
PD_OFFLINE=$3
export PD_ROOT
log() { :; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
fetch() { printf 'UNEXPECTED NETWORK ACCESS\n' >&2; exit 91; }
. "$4/lib/rustifiedgit.sh"
if [ "$PD_OFFLINE" != 1 ]; then pd_install_rust() { :; }; fi
pd_install_rustifiedgit_dev
'''

            def install_dev(root, offline=0):
                return subprocess.run(
                    [BASH, "-c", shell_script, "fixture", shell_path(root), upstream_url,
                     str(offline), shell_path(ROOT)],
                    env=environment, cwd=base, capture_output=True, text=True,
                )

            missing_offline = base / "offline"
            result = install_dev(missing_offline, offline=1)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Offline RustifiedGit development requires an existing clone", result.stderr)
            self.assertFalse(missing_offline.exists())

            result = install_dev(playground)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            checkout = playground / "src/RustifiedGit"
            local_change = checkout / "Cargo.toml"
            local_change.write_text("local edit\n")
            (checkout / "untracked.txt").write_text("keep me\n")
            result = install_dev(playground, offline=1)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Offline setup requires Cargo and rustc", result.stderr)
            self.assertNotIn("UNEXPECTED NETWORK ACCESS", result.stderr)
            self.assertEqual(local_change.read_text(), "local edit\n")
            result = install_dev(playground)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(local_change.read_text(), "local edit\n")
            self.assertEqual((checkout / "untracked.txt").read_text(), "keep me\n")

            moved = base / "relocated"
            shutil.move(str(playground), str(moved))
            checkout = moved / "src/RustifiedGit"
            local_change = checkout / "Cargo.toml"
            activation_script = r'''
set -euo pipefail
cd "$1"
uname() { printf 'Linux\n'; }
. "$2/activate-rustifiedgit.sh"
printf '%s\n' "$PWD" "$PD_PLAYGROUND_ROOT" "$CARGO_HOME" "$RUSTUP_HOME" "$CARGO_TARGET_DIR" "$PATH"
'''
            result = subprocess.run(
                [BASH, "-c", activation_script, "fixture", shell_path(base), shell_path(moved)],
                env=environment, cwd=base, capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            output = result.stdout.splitlines()
            self.assertEqual(output[:5], [
                shell_path(moved / "src/RustifiedGit"),
                shell_path(moved),
                shell_path(moved / "cache/cargo"),
                shell_path(moved / "install/rustup"),
                shell_path(moved / "cache/rustifiedgit-target"),
            ])
            self.assertTrue(output[5].startswith(shell_path(moved / "install/rust/bin") + ":"))

            if os.name == "nt":
                powershell = shutil.which("powershell.exe") or shutil.which("powershell")
                if powershell:
                    runner = base / "activate-check.ps1"
                    runner.write_text(r'''
param([string] $WorkingDirectory, [string] $ActivationScript)
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $WorkingDirectory
. $ActivationScript
[Console]::WriteLine((Get-Location).Path)
[Console]::WriteLine($env:PD_PLAYGROUND_ROOT)
[Console]::WriteLine($env:CARGO_HOME)
[Console]::WriteLine($env:RUSTUP_HOME)
[Console]::WriteLine($env:CARGO_TARGET_DIR)
[Console]::WriteLine(($env:Path -split ';')[0])
[Console]::WriteLine(($env:Path -split ';')[1])
''')
                    result = subprocess.run(
                        [powershell, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
                         "-File", str(runner), str(base), str(moved / "activate-rustifiedgit.ps1")],
                        cwd=base, capture_output=True, text=True,
                    )
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    output = result.stdout.splitlines()
                    expected = [
                        moved / "src/RustifiedGit",
                        moved,
                        moved / "cache/cargo",
                        moved / "install/rustup",
                        moved / "cache/rustifiedgit-target",
                        moved / "bin",
                        moved / "install/msys2/ucrt64/bin",
                    ]
                    self.assertEqual(
                        [os.path.normcase(os.path.normpath(value)) for value in output],
                        [os.path.normcase(os.path.normpath(str(value))) for value in expected],
                    )

            subprocess.run(
                [git, "-C", str(checkout), "remote", "set-url", "origin", (base / "other").as_uri()],
                env=environment, check=True,
            )
            result = install_dev(moved)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("origin does not match", result.stderr)
            self.assertEqual(local_change.read_text(), "local edit\n")

    def test_codex_packages_are_moved_into_install_and_relinked(self):
        if os.name == "nt":
            self.skipTest("Git Bash does not model Unix directory symlink semantics.")
        with tempfile.TemporaryDirectory(prefix="pd-check-") as directory:
            playground = Path(directory) / "playground"
            payload = playground / "config/codex/packages/standalone/payload"
            payload.parent.mkdir(parents=True)
            payload.write_text("existing package")
            script = '''
set -eu
die() { printf '%s' "$*" >&2; exit 1; }
PD_ROOT=$1
. "$2/lib/environment.sh"
pd_codex_packages
pd_codex_packages
'''
            subprocess.run([BASH, "-c", script, "check", shell_path(playground), shell_path(ROOT)], check=True)
            moved = playground / "install/codex/packages/standalone/payload"
            self.assertEqual(moved.read_text(), "existing package")
            self.assertEqual(payload.resolve(), moved.resolve())
            self.assertTrue((playground / "config/codex/packages").is_symlink())

    def test_full_flow_uses_only_rooted_fixture_installers(self):
        result = subprocess.run([BASH, str(ROOT / "tests/check-unix.sh")],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
