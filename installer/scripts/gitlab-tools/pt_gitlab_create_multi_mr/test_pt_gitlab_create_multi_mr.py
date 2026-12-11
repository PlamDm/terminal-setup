from __future__ import annotations

import io
import json
import os
import unittest
from contextlib import redirect_stderr, redirect_stdout
from unittest.mock import patch

from . import pt_gitlab_create_multi_mr as multi_mr


class UserArgumentTests(unittest.TestCase):
    def test_parse_user_values_accepts_at_names_and_removes_duplicates(self):
        self.assertEqual(
            multi_mr.parse_user_values("@alice, 42,alice", "--assigned"),
            ["alice", "42"],
        )

    def test_parse_user_values_rejects_empty_list_entries(self):
        with self.assertRaisesRegex(ValueError, "--reviewer"):
            multi_mr.parse_user_values("alice,,bob", "--reviewer")

    def test_resolve_user_ids_resolves_usernames_and_keeps_numeric_ids(self):
        with patch.object(
            multi_mr,
            "get_pages",
            return_value=[{"id": 7, "username": "alice"}],
        ) as get_pages:
            result = multi_mr.resolve_user_ids(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                "alice,42",
                "--assigned",
            )

        self.assertEqual(result, [7, 42])
        get_pages.assert_called_once_with(
            "https://gitlab.example",
            "token",
            "PRIVATE-TOKEN",
            "users",
            params={"username": "alice"},
        )


class TokenSelectionTests(unittest.TestCase):
    def test_cicd_token_is_preferred_by_default(self):
        args = multi_mr.argparse.Namespace(token_env=None)
        with (
            patch.dict(
                os.environ,
                {"CICD_TOKEN": "cicd-secret", "GITLAB_TOKEN": "fallback-secret"},
                clear=True,
            ),
            patch.object(multi_mr, "token_details") as fallback,
        ):
            result = multi_mr.resolve_token_details(args)

        self.assertEqual(result, ("cicd-secret", "PRIVATE-TOKEN"))
        fallback.assert_not_called()

    def test_explicit_token_env_overrides_cicd_token(self):
        args = multi_mr.argparse.Namespace(token_env="CUSTOM_TOKEN")
        with (
            patch.dict(os.environ, {"CICD_TOKEN": "cicd-secret"}, clear=True),
            patch.object(
                multi_mr,
                "token_details",
                return_value=("custom-secret", "PRIVATE-TOKEN"),
            ) as token_details,
        ):
            result = multi_mr.resolve_token_details(args)

        self.assertEqual(result, ("custom-secret", "PRIVATE-TOKEN"))
        token_details.assert_called_once_with(args)


class ProjectDiscoveryTests(unittest.TestCase):
    def test_group_project_listing_deduplicates_projects(self):
        def list_projects(_url, _token, _header, path, params=None):
            self.assertEqual(params["include_subgroups"], "true")
            if path.endswith("zc_d/projects"):
                return [
                    {"id": 1, "path_with_namespace": "yangtze/zc/zc_d/one"},
                    {"id": 2, "path_with_namespace": "yangtze/zc/zc_d/two"},
                ]
            return [
                {"id": 1, "path_with_namespace": "yangtze/zc/zc_d/one"},
                {"id": 3, "path_with_namespace": "yangtze/zc/zc_f/three"},
            ]

        with patch.object(multi_mr, "get_pages", side_effect=list_projects):
            result = multi_mr.list_group_projects(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                groups=("yangtze/zc/zc_d", "yangtze/zc/zc_f"),
            )

        self.assertEqual(
            [project["id"] for project in result],
            [1, 2, 3],
        )

    def test_group_project_listing_excludes_manifests_repositories(self):
        projects = [
            {
                "id": 1,
                "name": "manifests",
                "path": "manifests",
                "path_with_namespace": "yangtze/zc/zc_d/manifests",
            },
            {
                "id": 2,
                "name": "application",
                "path": "application",
                "path_with_namespace": "yangtze/zc/zc_d/application",
            },
            {
                "id": 3,
                "name": "manifests",
                "path_with_namespace": "yangtze/zc/zc_f/manifests",
            },
        ]
        with patch.object(multi_mr, "get_pages", return_value=projects):
            result = multi_mr.list_group_projects(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                groups=("yangtze/zc/zc_d",),
            )

        self.assertEqual(
            [project["id"] for project in result],
            [2],
        )

    def test_direct_project_listing_selects_named_projects_from_parent_group(self):
        projects = [
            {
                "id": 4,
                "name": "scripts",
                "path_with_namespace": "yangtze/zc/scripts",
            },
            {
                "id": 5,
                "name": "shared",
                "path_with_namespace": "yangtze/zc/shared",
            },
            {
                "id": 6,
                "name": "Project - Scripts",
                "path_with_namespace": "yangtze/zc/project-scripts",
            },
        ]
        with patch.object(multi_mr, "get_pages", return_value=projects) as get_pages:
            result, missing = multi_mr.list_direct_projects(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
            )

        self.assertEqual(
            [project["id"] for project in result],
            [4, 5],
        )
        self.assertEqual(missing, [])
        get_pages.assert_called_once_with(
            "https://gitlab.example",
            "token",
            "PRIVATE-TOKEN",
            "groups/yangtze%2Fzc/projects",
            params={"include_subgroups": "false", "with_shared": "true"},
        )

    def test_direct_project_listing_reports_unavailable_configured_projects(self):
        with patch.object(
            multi_mr,
            "get_pages",
            return_value=[
                {
                    "id": 4,
                    "name": "scripts",
                    "path_with_namespace": "yangtze/zc/scripts",
                },
            ],
        ):
            result, missing = multi_mr.list_direct_projects(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
            )

        self.assertEqual([project["id"] for project in result], [4])
        self.assertEqual(missing, ["shared"])

    def test_configured_project_listing_merges_groups_and_named_projects(self):
        group_projects = [
            {"id": 1, "path_with_namespace": "yangtze/zc/zc_d/one"},
            {"id": 2, "path_with_namespace": "yangtze/zc/scripts"},
        ]
        direct_projects = [
            {"id": 2, "path_with_namespace": "yangtze/zc/scripts"},
            {"id": 3, "path_with_namespace": "yangtze/zc/shared"},
        ]
        with (
            patch.object(
                multi_mr,
                "list_group_projects",
                return_value=group_projects,
            ),
            patch.object(
                multi_mr,
                "list_direct_projects",
                return_value=(direct_projects, []),
            ),
        ):
            result, missing = multi_mr.list_configured_projects(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
            )

        self.assertEqual({project["id"] for project in result}, {1, 2, 3})
        self.assertEqual(missing, [])

    def test_branch_search_requires_an_exact_name_match(self):
        project = {"id": 17, "path_with_namespace": "group/project"}
        with patch.object(
            multi_mr,
            "get_pages",
            return_value=[
                {"name": "multi/ZCSWUP-1999-extra"},
                {"name": "multi/ZCSWUP-1999"},
            ],
        ) as get_pages:
            found = multi_mr.branch_exists(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                project,
                "multi/ZCSWUP-1999",
            )

        self.assertTrue(found)
        self.assertEqual(
            get_pages.call_args.kwargs["params"],
            {"search": "multi/ZCSWUP-1999"},
        )


class MergeRequestTests(unittest.TestCase):
    def test_payload_uses_source_branch_ticket_for_title_and_description(self):
        payload = multi_mr.build_merge_request_payload(
            "multi_brop_b6/ZCSWUP-1296",
            "main",
            [],
            [],
        )

        self.assertEqual(
            payload["title"],
            "Resolve multi_brop_b6/ZCSWUP-1296",
        )
        self.assertEqual(
            payload["description"],
            "### QA Code Review Checklist\n\n"
            "- [ ] 1.1 Does the functionality works as expected?\n"
            "- [ ] 1.2 Can the logic further be optimized without changing logic?\n"
            "- [ ] 1.3 Is the implementation consistent with requirements (SWE.1)/ detailed design (SWE.3) ?\n"
            "- [ ] 1.4 There are no-compiler warnings from the updated implementation?\n"
            "- [ ] 1.5 Is the implementation readable and maintainable?\n"
            "- [ ] 1.6 Does the implementation is as per Coding Guidelines? "
            "(https://mercedes-benz.atlassian.net/wiki/x/2IAmXQ)\n"
            "- [ ] 1.7 Are all Static Code Analysis warnings fixed/justified?\n"
            "- [ ] 1.8 If the implementation differs from detailed design, is necessary update for SWE.3 Detail Design triggered ?\n"
            "- [ ] 1.9 Are all unit test review comments are resolved/justified ?\n"
            "- [ ] 2.0 Is the added functionality causing any problem in the existing SW ?\n\n"
            "If any of these QA checks are not fulfilled, please comment why and involve the QA team\n\n"
            "Closes ZCSWUP-1296",
        )
        self.assertEqual(payload["description"].count("Closes"), 1)

    def test_payload_rejects_source_branches_without_one_prefix_and_ticket(self):
        for source_branch in (
            "ZCSWUP-1296",
            "/ZCSWUP-1296",
            "multi_brop_b6/",
            "multi/brop_b6/ZCSWUP-1296",
        ):
            with self.subTest(source_branch=source_branch):
                with self.assertRaisesRegex(ValueError, "<prefix>/<ticket>"):
                    multi_mr.build_merge_request_payload(
                        source_branch,
                        "main",
                        [],
                        [],
                    )

    def test_main_rejects_invalid_source_branch_before_api_calls(self):
        with (
            patch.object(multi_mr, "_run") as run,
            redirect_stderr(io.StringIO()),
            self.assertRaises(SystemExit) as error,
        ):
            multi_mr.main(
                [
                    "--source-branch",
                    "ZCSWUP-1296",
                    "--target-branch",
                    "main",
                ]
            )

        self.assertEqual(error.exception.code, 2)
        run.assert_not_called()

    def test_compare_detects_empty_comparison(self):
        with patch.object(
            multi_mr,
            "api_json",
            return_value={
                "compare_timeout": False,
                "compare_same_ref": False,
                "commits": [],
                "diffs": [],
            },
        ):
            self.assertFalse(
                multi_mr.project_has_changes(
                    "https://gitlab.example",
                    "token",
                    "PRIVATE-TOKEN",
                    {"id": 17, "path_with_namespace": "group/project"},
                    "source",
                    "target",
                )
            )

    def test_compare_timeout_is_not_treated_as_no_changes(self):
        with patch.object(
            multi_mr,
            "api_json",
            return_value={"compare_timeout": True, "commits": [], "diffs": []},
        ):
            with self.assertRaisesRegex(RuntimeError, "timed out"):
                multi_mr.project_has_changes(
                    "https://gitlab.example",
                    "token",
                    "PRIVATE-TOKEN",
                    {"id": 17, "path_with_namespace": "group/project"},
                    "source",
                    "target",
                )

    def test_payload_contains_assignee_and_reviewer_ids(self):
        payload = multi_mr.build_merge_request_payload(
            "multi/ZCSWUP-1999",
            "release/11.2",
            [7],
            [8, 9],
        )

        self.assertEqual(payload["source_branch"], "multi/ZCSWUP-1999")
        self.assertEqual(payload["target_branch"], "release/11.2")
        self.assertEqual(payload["assignee_ids"], [7])
        self.assertEqual(payload["reviewer_ids"], [8, 9])

    def test_preview_url_prefills_merge_request_fields(self):
        project = {
            "path_with_namespace": "group/project",
            "web_url": "https://gitlab.example/group/project",
        }
        payload = multi_mr.build_merge_request_payload(
            "multi/ZCSWUP-1296",
            "main",
            [7],
            [8, 9],
        )

        preview_url = multi_mr.build_merge_request_preview_url(project, payload)
        parsed_url = multi_mr.urllib.parse.urlsplit(preview_url)
        query = multi_mr.urllib.parse.parse_qs(parsed_url.query)

        self.assertEqual(
            parsed_url.path,
            "/group/project/-/merge_requests/new",
        )
        self.assertEqual(
            query["merge_request[source_branch]"],
            ["multi/ZCSWUP-1296"],
        )
        self.assertEqual(query["merge_request[target_branch]"], ["main"])
        self.assertEqual(
            query["merge_request[title]"],
            ["Resolve multi/ZCSWUP-1296"],
        )
        self.assertEqual(
            query["merge_request[description]"],
            [payload["description"].removesuffix("\n\nCloses ZCSWUP-1296")],
        )
        self.assertIn("- [ ] 2.0", query["merge_request[description]"][0])
        self.assertNotIn("Closes", query["merge_request[description]"][0])
        self.assertEqual(query["merge_request[assignee_ids][]"], ["7"])
        self.assertEqual(
            query["merge_request[reviewer_ids][]"],
            ["8", "9"],
        )

    def test_preview_link_is_compact_and_clickable_in_wezterm(self):
        url = "https://gitlab.example/group/project/-/merge_requests/new?query=long"
        with (
            patch.object(multi_mr.sys, "stdout") as stdout,
            patch.dict(
                os.environ,
                {"WEZTERM_PANE": "1", "TERM": "xterm-256color"},
            ),
        ):
            stdout.isatty.return_value = True
            result = multi_mr.format_preview_link(url)

        self.assertEqual(
            result,
            f"\x1b]8;;{url}\x1b\\Open MR form (Ctrl+click)\x1b]8;;\x1b\\",
        )

    def test_preview_link_is_compact_and_clickable_in_mintty(self):
        url = "https://gitlab.example/group/project/-/merge_requests/new?query=long"
        with (
            patch.object(multi_mr.sys, "stdout") as stdout,
            patch.dict(
                os.environ,
                {
                    "MSYSTEM": "MINGW64",
                    "TERM": "xterm",
                },
                clear=True,
            ),
        ):
            stdout.isatty.return_value = True
            result = multi_mr.format_preview_link(url)

        self.assertEqual(
            result,
            f"\x1b]8;;{url}\x1b\\Open MR form (Ctrl+click)\x1b]8;;\x1b\\",
        )

    def test_preview_link_keeps_full_url_when_hyperlinks_are_unavailable(self):
        url = "https://gitlab.example/group/project/-/merge_requests/new?query=long"
        with (
            patch.object(multi_mr.sys, "stdout") as stdout,
            patch.dict(
                os.environ,
                {
                    "WEZTERM_PANE": "",
                    "WT_SESSION": "",
                    "TERM_PROGRAM": "",
                    "TERM": "xterm-256color",
                },
                clear=True,
            ),
        ):
            stdout.isatty.return_value = True
            result = multi_mr.format_preview_link(url)

        self.assertEqual(result, url)

    def test_dry_run_does_not_post_merge_requests(self):
        args = [
            "--source-branch",
            "multi/ZCSWUP-1999",
            "--target-branch",
            "main",
            "--dry-run",
        ]
        project = {
            "id": 17,
            "path_with_namespace": "group/project",
            "web_url": "https://gitlab.example/group/project",
        }
        output = io.StringIO()
        with (
            patch.object(
                multi_mr,
                "resolve_token_details",
                return_value=("token", "PRIVATE-TOKEN"),
            ),
            patch.object(multi_mr, "resolve_user_ids", return_value=[]),
            patch.object(
                multi_mr,
                "list_configured_projects",
                return_value=([project], []),
            ),
            patch.object(multi_mr, "branch_exists", return_value=True),
            patch.object(multi_mr, "open_merge_requests", return_value=[]),
            patch.object(multi_mr, "project_has_changes", return_value=True),
            patch.object(multi_mr, "post_json") as post_json,
            redirect_stdout(output),
        ):
            result = multi_mr.main(args)

        self.assertEqual(result, 0)
        output_lines = output.getvalue().splitlines()
        preview_lines = [
            line for line in output_lines
            if line.startswith("DRY-RUN-PREVIEW ")
        ]
        self.assertEqual(len(preview_lines), 1)
        self.assertTrue(
            preview_lines[0].startswith("DRY-RUN-PREVIEW group/project: ")
        )
        self.assertIn(
            "https://gitlab.example/group/project/-/merge_requests/new?",
            preview_lines[0],
        )
        self.assertFalse(
            any(
                line.startswith(("DRY-RUN ", "PREVIEW "))
                for line in output_lines
            )
        )
        self.assertEqual(
            output_lines[-1],
            "Summary: created=0, would_create=1, skipped=0, failed=0",
        )
        post_json.assert_not_called()

    def test_dry_run_scans_available_projects_when_a_named_project_is_missing(self):
        project = {
            "id": 17,
            "path_with_namespace": "yangtze/zc/scripts",
            "web_url": "https://gitlab.example/yangtze/zc/scripts",
        }
        output = io.StringIO()
        errors = io.StringIO()
        with (
            patch.object(
                multi_mr,
                "resolve_token_details",
                return_value=("token", "PRIVATE-TOKEN"),
            ),
            patch.object(multi_mr, "resolve_user_ids", return_value=[]),
            patch.object(
                multi_mr,
                "list_configured_projects",
                return_value=([project], ["shared"]),
            ),
            patch.object(multi_mr, "branch_exists", return_value=True),
            patch.object(multi_mr, "open_merge_requests", return_value=[]),
            patch.object(multi_mr, "project_has_changes", return_value=True),
            patch.object(multi_mr, "post_json") as post_json,
            redirect_stdout(output),
            redirect_stderr(errors),
        ):
            result = multi_mr.main(
                [
                    "--source-branch",
                    "multi/ZCSWUP-1999",
                    "--target-branch",
                    "main",
                    "--dry-run",
                ]
            )

        self.assertEqual(result, 1)
        self.assertIn("DRY-RUN-PREVIEW yangtze/zc/scripts", output.getvalue())
        self.assertIn("shared", errors.getvalue())
        self.assertIn("would_create=1", output.getvalue())
        self.assertIn("failed=1", output.getvalue())
        post_json.assert_not_called()

    def test_main_creates_an_mr_with_resolved_assignee_and_reviewer(self):
        args = [
            "--source-branch",
            "multi/ZCSWUP-1999",
            "--target-branch",
            "main",
            "--assigned",
            "alice",
            "--reviewer",
            "bob",
        ]
        project = {"id": 17, "path_with_namespace": "group/project"}
        output = io.StringIO()
        with (
            patch.object(
                multi_mr,
                "resolve_token_details",
                return_value=("token", "PRIVATE-TOKEN"),
            ),
            patch.object(multi_mr, "resolve_user_ids", side_effect=[[7], [8]]),
            patch.object(
                multi_mr,
                "list_configured_projects",
                return_value=([project], []),
            ),
            patch.object(multi_mr, "branch_exists", return_value=True),
            patch.object(multi_mr, "open_merge_requests", return_value=[]),
            patch.object(multi_mr, "project_has_changes", return_value=True),
            patch.object(
                multi_mr,
                "post_json",
                return_value={
                    "iid": 3,
                    "web_url": "https://gitlab.example/group/project/-/merge_requests/3",
                },
            ) as post_json,
            redirect_stdout(output),
        ):
            result = multi_mr.main(args)

        self.assertEqual(result, 0)
        payload = post_json.call_args.args[4]
        self.assertEqual(payload["assignee_ids"], [7])
        self.assertEqual(payload["reviewer_ids"], [8])
        self.assertIn("created=1", output.getvalue())


class PostRequestTests(unittest.TestCase):
    def test_post_json_sends_json_to_gitlab_and_parses_response(self):
        class FakeResponse:
            def __enter__(self):
                return self

            def __exit__(self, *_args):
                return False

            def read(self):
                return b'{"iid": 3, "web_url": "https://gitlab.example/mr/3"}'

        class FakeOpener:
            def open(self, request, timeout):
                self.request = request
                self.timeout = timeout
                return FakeResponse()

        opener = FakeOpener()
        with patch.object(multi_mr.urllib.request, "build_opener", return_value=opener):
            result = multi_mr.post_json(
                "https://gitlab.example/",
                "token",
                "PRIVATE-TOKEN",
                "projects/17/merge_requests",
                {"source_branch": "source", "target_branch": "target"},
            )

        self.assertEqual(result["iid"], 3)
        self.assertEqual(opener.request.get_method(), "POST")
        self.assertEqual(opener.request.get_header("Private-token"), "token")
        self.assertEqual(
            json.loads(opener.request.data.decode("utf-8")),
            {"source_branch": "source", "target_branch": "target"},
        )


if __name__ == "__main__":
    unittest.main()
