from __future__ import annotations

import argparse
import io
import json
import unittest
from contextlib import ExitStack, redirect_stdout
from unittest.mock import patch

import pt_gitlab_api
import pt_gitlab_set_multi_mr_reviewer as reviewer_tool


class MergeRequestDiscoveryTests(unittest.TestCase):
    def test_search_uses_open_state_and_exact_source_branch(self):
        project = {"id": 17}
        merge_requests = [
            {"iid": 1, "state": "opened", "source_branch": "feature/task"},
            {"iid": 2, "state": "opened", "source_branch": "feature/task-extra"},
            {"iid": 3, "state": "merged", "source_branch": "feature/task"},
        ]
        with patch.object(
            reviewer_tool,
            "get_pages",
            return_value=merge_requests,
        ) as get_pages:
            result = reviewer_tool.list_open_merge_requests(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                project,
                "feature/task",
            )

        self.assertEqual(result, [merge_requests[0]])
        get_pages.assert_called_once_with(
            "https://gitlab.example",
            "token",
            "PRIVATE-TOKEN",
            "projects/17/merge_requests",
            params={
                "scope": "all",
                "state": "opened",
                "source_branch": "feature/task",
            },
        )


class ReviewerHandlingTests(unittest.TestCase):
    def test_reviewer_ids_accept_api_objects_and_deduplicate(self):
        self.assertEqual(
            reviewer_tool.reviewer_ids_from_merge_request(
                {
                    "reviewers": [
                        {"id": 7},
                        {"id": 8},
                        {"id": 7},
                    ]
                }
            ),
            [7, 8],
        )

    def test_missing_reviewer_data_is_not_treated_as_an_empty_list(self):
        with self.assertRaisesRegex(RuntimeError, "omitted reviewer information"):
            reviewer_tool.reviewer_ids_from_merge_request({"iid": 4})

    def test_merge_reviewer_ids_preserves_existing_reviewers(self):
        self.assertEqual(
            reviewer_tool.merge_reviewer_ids([3, 7], [7, 9]),
            [3, 7, 9],
        )

    def test_update_sends_all_existing_and_requested_reviewer_ids(self):
        project = {"id": 17}
        response = {"reviewers": [{"id": 3}, {"id": 7}, {"id": 9}]}
        with patch.object(
            reviewer_tool,
            "api_request",
            return_value=(json.dumps(response).encode("utf-8"), {}),
        ) as api_request:
            result = reviewer_tool.update_merge_request_reviewers(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                project,
                4,
                [3, 7, 9],
            )

        self.assertEqual(result, [3, 7, 9])
        args, kwargs = api_request.call_args
        self.assertEqual(args[3], "projects/17/merge_requests/4")
        self.assertEqual(kwargs["method"], "PUT")
        self.assertEqual(kwargs["content_type"], "application/json")
        self.assertEqual(
            json.loads(kwargs["data"]),
            {"reviewer_ids": [3, 7, 9]},
        )

    def test_shared_api_request_supports_json_put_without_network_access(self):
        class FakeResponse:
            headers: dict[str, str] = {}

            def __enter__(self):
                return self

            def __exit__(self, *_args):
                return None

            def read(self) -> bytes:
                return b"{}"

        with patch.object(
            pt_gitlab_api,
            "_open_response",
            return_value=FakeResponse(),
        ) as open_response:
            payload, _ = pt_gitlab_api.api_request(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                "projects/17/merge_requests/4",
                method="PUT",
                data=b'{"reviewer_ids":[7]}',
                content_type="application/json",
            )

        request = open_response.call_args.args[0]
        self.assertEqual(payload, b"{}")
        self.assertEqual(request.get_method(), "PUT")
        self.assertEqual(request.data, b'{"reviewer_ids":[7]}')
        self.assertEqual(request.get_header("Content-type"), "application/json")


class RunTests(unittest.TestCase):
    def setUp(self):
        self.args = argparse.Namespace(
            url="https://gitlab.example",
            token_env=None,
            source_branch="feature/task",
            reviewer="alice",
            dry_run=True,
        )
        self.project = {
            "id": 17,
            "path_with_namespace": "group/project",
        }
        self.merge_request = {
            "iid": 4,
            "state": "opened",
            "source_branch": "feature/task",
            "web_url": "https://gitlab.example/group/project/-/merge_requests/4",
            "reviewers": [{"id": 3}],
        }

    def _patch_run_dependencies(self):
        return (
            patch.object(
                reviewer_tool,
                "resolve_token_details",
                return_value=("token", "PRIVATE-TOKEN"),
            ),
            patch.object(
                reviewer_tool,
                "resolve_user_ids",
                return_value=[7],
            ),
            patch.object(
                reviewer_tool,
                "list_configured_projects",
                return_value=([self.project], []),
            ),
            patch.object(
                reviewer_tool,
                "list_open_merge_requests",
                return_value=[self.merge_request],
            ),
        )

    def test_dry_run_does_not_update_merge_requests(self):
        with ExitStack() as stack:
            for dependency_patch in self._patch_run_dependencies():
                stack.enter_context(dependency_patch)
            update = stack.enter_context(
                patch.object(reviewer_tool, "update_merge_request_reviewers")
            )
            output = io.StringIO()
            stack.enter_context(redirect_stdout(output))
            result = reviewer_tool._run(self.args)

        self.assertEqual(result, 0)
        self.assertIn("DRY-RUN", output.getvalue())
        update.assert_not_called()

    def test_run_adds_to_existing_reviewers_without_removing_them(self):
        self.args.dry_run = False
        with ExitStack() as stack:
            for dependency_patch in self._patch_run_dependencies():
                stack.enter_context(dependency_patch)
            update = stack.enter_context(
                patch.object(
                    reviewer_tool,
                    "update_merge_request_reviewers",
                    return_value=[3, 7],
                )
            )
            stack.enter_context(redirect_stdout(io.StringIO()))
            result = reviewer_tool._run(self.args)

        self.assertEqual(result, 0)
        update.assert_called_once_with(
            "https://gitlab.example",
            "token",
            "PRIVATE-TOKEN",
            self.project,
            4,
            [3, 7],
        )

    def test_run_skips_merge_requests_where_reviewer_is_already_assigned(self):
        self.merge_request["reviewers"] = [{"id": 7}]
        self.args.dry_run = False
        with ExitStack() as stack:
            for dependency_patch in self._patch_run_dependencies():
                stack.enter_context(dependency_patch)
            update = stack.enter_context(
                patch.object(reviewer_tool, "update_merge_request_reviewers")
            )
            output = io.StringIO()
            stack.enter_context(redirect_stdout(output))
            result = reviewer_tool._run(self.args)

        self.assertEqual(result, 0)
        self.assertIn("UNCHANGED", output.getvalue())
        update.assert_not_called()


if __name__ == "__main__":
    unittest.main()
