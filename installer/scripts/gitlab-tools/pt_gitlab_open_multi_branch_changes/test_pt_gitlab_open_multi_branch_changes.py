from __future__ import annotations

import io
import unittest
import webbrowser
from contextlib import redirect_stderr, redirect_stdout
from unittest.mock import patch

import pt_gitlab_open_multi_branch_changes as branch_changes


class CompareUrlTests(unittest.TestCase):
    def test_compare_url_uses_explicit_target_and_encodes_branch_slashes(self):
        project = {
            "path_with_namespace": "group/project",
            "web_url": "https://gitlab.example/group/project",
        }

        self.assertEqual(
            branch_changes.build_compare_url(
                project,
                "feature/ZCSWUP-1296",
                "release/11.2",
            ),
            "https://gitlab.example/group/project/-/compare/"
            "release%2F11.2...feature%2FZCSWUP-1296",
        )

    def test_compare_url_requires_project_url(self):
        with self.assertRaisesRegex(RuntimeError, "no project URL"):
            branch_changes.build_compare_url(
                {
                    "path_with_namespace": "group/project",
                },
                "feature/ZCSWUP-1296",
                "main",
            )


class TerminalLinkTests(unittest.TestCase):
    def test_terminal_link_uses_osc8_when_stdout_is_a_terminal(self):
        class TerminalOutput(io.StringIO):
            def isatty(self):
                return True

        url = "https://gitlab.example/group/project/-/compare/main...feature"
        terminal_output = TerminalOutput()
        with patch.object(branch_changes.sys, "stdout", terminal_output):
            link = branch_changes.format_terminal_link(url)

        self.assertEqual(
            link,
            f"\x1b]8;;{url}\x1b\\{url}\x1b]8;;\x1b\\",
        )

    def test_terminal_link_is_plain_when_stdout_is_redirected(self):
        url = "https://gitlab.example/group/project/-/compare/main...feature"
        with patch.object(branch_changes.sys, "stdout", io.StringIO()):
            self.assertEqual(branch_changes.format_terminal_link(url), url)


class PrintBranchChangesTests(unittest.TestCase):
    def test_main_prints_links_for_existing_branches_with_changes(self):
        projects = [
            {
                "id": 1,
                "path_with_namespace": "group/changed",
                "web_url": "https://gitlab.example/group/changed",
            },
            {
                "id": 2,
                "path_with_namespace": "group/missing_source",
                "web_url": "https://gitlab.example/group/missing_source",
            },
            {
                "id": 3,
                "path_with_namespace": "group/missing_target",
                "web_url": "https://gitlab.example/group/missing_target",
            },
            {
                "id": 4,
                "path_with_namespace": "group/no_changes",
                "web_url": "https://gitlab.example/group/no_changes",
            },
        ]
        output = io.StringIO()
        source = "feature/ZCSWUP-1296"
        target = "release/11.2"
        expected_url = (
            "https://gitlab.example/group/changed/-/compare/"
            "release%2F11.2...feature%2FZCSWUP-1296"
        )
        with (
            patch.object(
                branch_changes,
                "resolve_token_details",
                return_value=("token", "PRIVATE-TOKEN"),
            ),
            patch.object(
                branch_changes,
                "list_group_projects",
                return_value=projects,
            ),
            patch.object(
                branch_changes,
                "branch_exists",
                side_effect=[True, True, False, True, False, True, True],
            ) as branch_exists,
            patch.object(
                branch_changes,
                "project_has_changes",
                side_effect=[True, False],
            ) as project_has_changes,
            patch.object(webbrowser, "open_new_tab") as open_new_tab,
            redirect_stdout(output),
        ):
            result = branch_changes.main(
                [
                    "--source",
                    source,
                    "--target",
                    target,
                    "--url",
                    "https://gitlab.example",
                ]
            )

        self.assertEqual(result, 0)
        self.assertEqual(
            [call.args[4:] for call in project_has_changes.call_args_list],
            [
                (source, target),
                (source, target),
            ],
        )
        self.assertEqual(
            [call.args[4] for call in branch_exists.call_args_list],
            [source, target, source, source, target, source, target],
        )
        open_new_tab.assert_not_called()
        self.assertEqual(
            output.getvalue(),
            f"group/changed: {expected_url}\n",
        )

    def test_main_prints_links_without_ansi_when_stdout_is_redirected(self):
        project = {
            "id": 1,
            "path_with_namespace": "group/project",
            "web_url": "https://gitlab.example/group/project",
        }
        output = io.StringIO()
        with (
            patch.object(
                branch_changes,
                "resolve_token_details",
                return_value=("token", "PRIVATE-TOKEN"),
            ),
            patch.object(
                branch_changes,
                "list_group_projects",
                return_value=[project],
            ),
            patch.object(branch_changes, "branch_exists", return_value=True),
            patch.object(branch_changes, "project_has_changes", return_value=True),
            patch.object(webbrowser, "open_new_tab") as open_new_tab,
            redirect_stdout(output),
        ):
            result = branch_changes.main(
                [
                    "--source",
                    "feature/ZCSWUP-1296",
                    "--target",
                    "main",
                    "--url",
                    "https://gitlab.example",
                ]
            )

        self.assertEqual(result, 0)
        self.assertIn(
            "group/project: "
            "https://gitlab.example/group/project/-/compare/"
            "main...feature%2FZCSWUP-1296",
            output.getvalue(),
        )
        self.assertNotIn("\x1b", output.getvalue())
        open_new_tab.assert_not_called()

    def test_invalid_source_is_rejected_before_token_lookup(self):
        with (
            patch.object(branch_changes, "resolve_token_details") as resolve_token,
            redirect_stderr(io.StringIO()),
            self.assertRaises(SystemExit) as error,
        ):
            branch_changes.main(
                [
                    "--source",
                    " feature ",
                    "--target",
                    "main",
                ]
            )

        self.assertEqual(error.exception.code, 2)
        resolve_token.assert_not_called()


if __name__ == "__main__":
    unittest.main()
