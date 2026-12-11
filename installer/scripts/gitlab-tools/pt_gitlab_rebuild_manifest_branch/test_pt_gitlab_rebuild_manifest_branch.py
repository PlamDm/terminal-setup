from __future__ import annotations

import argparse
import io
import os
import unittest
from contextlib import redirect_stdout
from unittest.mock import patch

from . import pt_gitlab_rebuild_manifest_branch as tool


PROJECT = {
    "id": 17,
    "name": "application",
    "path_with_namespace": "yangtze/zc/zc_d/application",
}
MANIFEST_PROJECT = {
    "id": 18,
    "name": "manifests",
    "path": "manifests",
    "path_with_namespace": "yangtze/zc/zc_d/manifests",
}
MERGE_REQUEST = {
    "iid": 4,
    "source_branch": "feature/task",
    "target_branch": "main",
    "state": "opened",
}


class PaginationTests(unittest.TestCase):
    def test_get_pages_follows_next_page_header(self):
        responses = iter(
            [
                ([{"id": 1}], {"x-next-page": "2"}),
                ([{"id": 2}], {}),
            ]
        )
        with patch.object(tool, "api_request", side_effect=lambda *args: next(responses)):
            result = tool.get_pages(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                "projects",
            )

        self.assertEqual(result, [{"id": 1}, {"id": 2}])


class TokenSelectionTests(unittest.TestCase):
    def test_cicd_token_is_preferred(self):
        args = argparse.Namespace(token_env=None)
        with patch.dict(
            os.environ,
            {"CICD_TOKEN": "cicd-secret", "GITLAB_TOKEN": "fallback-secret"},
            clear=True,
        ):
            result = tool.resolve_token_details(args)

        self.assertEqual(result, ("cicd-secret", "PRIVATE-TOKEN"))

    def test_job_token_uses_job_token_header(self):
        args = argparse.Namespace(token_env=None)
        with patch.dict(os.environ, {"CI_JOB_TOKEN": "job-secret"}, clear=True):
            result = tool.resolve_token_details(args)

        self.assertEqual(result, ("job-secret", "JOB-TOKEN"))

    def test_explicit_missing_token_variable_fails(self):
        args = argparse.Namespace(token_env="CUSTOM_TOKEN")
        with patch.dict(os.environ, {}, clear=True):
            with self.assertRaisesRegex(RuntimeError, "CUSTOM_TOKEN"):
                tool.resolve_token_details(args)


class ProjectDiscoveryTests(unittest.TestCase):
    def test_configured_projects_separates_sources_and_sibling_manifests(self):
        direct_projects = [
            {
                "id": 31,
                "name": "scripts",
                "path_with_namespace": "yangtze/zc/scripts",
            },
            {
                "id": 32,
                "name": "shared",
                "path_with_namespace": "yangtze/zc/shared",
            },
        ]

        def pages(_url, _token, _header, path, params=None):
            if path.endswith("zc_d/projects"):
                return [PROJECT, MANIFEST_PROJECT]
            if path.endswith("zc_f/projects"):
                return []
            if path.endswith("zc_p/projects"):
                return []
            if path.endswith("zc_r/projects"):
                return []
            if path.endswith("yangtze%2Fzc/projects"):
                return direct_projects
            raise AssertionError(f"Unexpected endpoint: {path}, {params}")

        with patch.object(tool, "get_pages", side_effect=pages):
            projects, manifests, missing = tool.list_configured_projects(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
            )

        self.assertEqual({project["id"] for project in projects}, {17, 31, 32})
        self.assertEqual(manifests["yangtze/zc/zc_d"], MANIFEST_PROJECT)
        self.assertEqual(missing, [])


class MergeRequestTests(unittest.TestCase):
    def test_search_uses_open_state_and_exact_source_and_target_branches(self):
        candidates = [
            MERGE_REQUEST,
            {"iid": 5, "source_branch": "feature/task-extra", "state": "opened"},
            {
                "iid": 6,
                "source_branch": "feature/task",
                "target_branch": "release",
                "state": "opened",
            },
            {
                "iid": 7,
                "source_branch": "feature/task",
                "target_branch": "main",
                "state": "merged",
            },
        ]
        with patch.object(tool, "get_pages", return_value=candidates) as get_pages:
            result = tool.list_merge_requests(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                PROJECT,
                "feature/task",
                "main",
            )

        self.assertEqual(result, [MERGE_REQUEST])
        get_pages.assert_called_once_with(
            "https://gitlab.example",
            "token",
            "PRIVATE-TOKEN",
            "projects/17/merge_requests",
            params={
                "scope": "all",
                "state": "opened",
                "source_branch": "feature/task",
                "target_branch": "main",
            },
        )

    def test_mixed_mr_targets_require_an_explicit_target_filter(self):
        merge_requests = [
            tool.MergeRequest(PROJECT, MERGE_REQUEST, "application!4"),
            tool.MergeRequest(
                PROJECT,
                {**MERGE_REQUEST, "target_branch": "release"},
                "application!5",
            ),
        ]

        with self.assertRaisesRegex(RuntimeError, "multiple branches"):
            tool.resolve_target_branch(merge_requests, None)

        self.assertEqual(tool.resolve_target_branch(merge_requests[:1], "main"), "main")
        with self.assertRaisesRegex(RuntimeError, "--target-branch"):
            tool.resolve_target_branch(merge_requests, "main")


class PipelineTests(unittest.TestCase):
    def test_latest_pipeline_is_selected_by_creation_time(self):
        latest = {
            "id": 71,
            "created_at": "2026-10-27T11:30:00Z",
        }
        older = {
            "id": 72,
            "created_at": "2026-10-27T11:20:00Z",
        }

        self.assertEqual(
            tool.latest_pipeline([older, latest], "application!4"),
            latest,
        )

    def test_select_manual_update_revision_job(self):
        manual = {"id": 20, "name": "update_revision", "status": "manual"}
        jobs = [
            {"id": 19, "name": "build", "status": "success"},
            manual,
        ]

        self.assertIs(tool.select_update_revision_job(jobs, "application!4"), manual)

    def test_select_manual_matrix_job_matching_expected_manifest_variant(self):
        d_variant = {
            "id": 20,
            "name": "update_revision: [ZC_D_MANIFEST]",
            "status": "manual",
        }
        f_variant = {
            "id": 21,
            "name": "update_revision: [ZC_F_MANIFEST]",
            "status": "manual",
        }

        selected = tool.select_update_revision_job(
            [f_variant, d_variant],
            "application!4",
            expected_variant="ZC_D_MANIFEST",
        )

        self.assertIs(selected, d_variant)

    def test_prepare_job_actions_uses_project_group_matrix_variant(self):
        merge_request = tool.MergeRequest(PROJECT, MERGE_REQUEST, "application!4")
        pipeline = {"id": 71}
        d_variant = {
            "id": 20,
            "name": "update_revision: [ZC_D_MANIFEST]",
            "status": "manual",
        }
        f_variant = {
            "id": 21,
            "name": "update_revision: [ZC_F_MANIFEST]",
            "status": "manual",
        }

        with (
            patch.object(
                tool,
                "latest_merge_request_pipeline",
                return_value=pipeline,
            ),
            patch.object(
                tool,
                "pipeline_jobs",
                return_value=[f_variant, d_variant],
            ),
        ):
            actions = tool.prepare_job_actions(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                [merge_request],
            )

        self.assertEqual(len(actions), 1)
        self.assertEqual(actions[0].job_id, 20)
        self.assertEqual(actions[0].job_name, "update_revision: [ZC_D_MANIFEST]")
        self.assertEqual(actions[0].operation, "play")

    def test_successful_update_revision_is_selected_for_retry(self):
        successful = {
            "id": 20,
            "name": "update_revision: [ZC_D_MANIFEST]",
            "status": "success",
        }

        selected = tool.select_update_revision_job(
            [successful],
            "application!4",
            expected_variant="ZC_D_MANIFEST",
        )

        self.assertIs(selected, successful)

    def test_prepare_job_actions_marks_successful_job_for_retry(self):
        merge_request = tool.MergeRequest(PROJECT, MERGE_REQUEST, "application!4")
        pipeline = {"id": 71}
        successful = {
            "id": 20,
            "name": "update_revision: [ZC_D_MANIFEST]",
            "status": "success",
        }

        with (
            patch.object(
                tool,
                "latest_merge_request_pipeline",
                return_value=pipeline,
            ),
            patch.object(tool, "pipeline_jobs", return_value=[successful]),
        ):
            actions = tool.prepare_job_actions(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                [merge_request],
            )

        self.assertEqual(len(actions), 1)
        self.assertEqual(actions[0].operation, "retry")

    def test_running_update_revision_is_not_runnable(self):
        with self.assertRaisesRegex(RuntimeError, "not runnable"):
            tool.select_update_revision_job(
                [{"name": "update_revision", "status": "running"}],
                "application!4",
            )


class ManifestBranchTests(unittest.TestCase):
    def test_plan_uses_target_tip_in_each_matching_sibling_manifest_project(self):
        merge_request = tool.MergeRequest(PROJECT, MERGE_REQUEST, "application!4")
        old_branch = {"name": "feature/task"}
        target_branch = {
            "name": "main",
            "commit": {"id": "target-tip"},
        }
        with patch.object(
            tool,
            "find_branch",
            side_effect=[old_branch, target_branch],
        ) as find_branch:
            plans = tool.prepare_manifest_branch_plans(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                [merge_request],
                {"yangtze/zc/zc_d": MANIFEST_PROJECT},
                "feature/task",
                "main",
            )

        self.assertEqual(len(plans), 1)
        self.assertEqual(plans[0].project, MANIFEST_PROJECT)
        self.assertEqual(plans[0].existing_branch, old_branch)
        self.assertEqual(plans[0].target_commit_id, "target-tip")
        self.assertEqual(
            [call.args[-1] for call in find_branch.call_args_list],
            ["feature/task", "main"],
        )

    def test_create_branch_uses_encoded_api_id_and_ref(self):
        response = {"name": "feature/task"}
        with patch.object(
            tool,
            "api_request",
            return_value=(response, {}),
        ) as api_request:
            result = tool.create_branch(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                MANIFEST_PROJECT,
                "feature/task",
                "target-tip",
            )

        self.assertEqual(result, response)
        api_request.assert_called_once_with(
            "https://gitlab.example",
            "token",
            "PRIVATE-TOKEN",
            "projects/18/repository/branches",
            {"branch": "feature/task", "ref": "target-tip"},
            method="POST",
        )

    def test_delete_branch_encodes_slashes_in_branch_name(self):
        with patch.object(tool, "api_request") as api_request:
            tool.delete_branch(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                MANIFEST_PROJECT,
                "feature/task",
            )

        api_request.assert_called_once_with(
            "https://gitlab.example",
            "token",
            "PRIVATE-TOKEN",
            "projects/18/repository/branches/feature%2Ftask",
            method="DELETE",
        )

    def test_retry_job_uses_gitlab_retry_endpoint(self):
        response = {"id": 20, "status": "pending"}
        with patch.object(
            tool,
            "api_request",
            return_value=(response, {}),
        ) as api_request:
            result = tool.retry_job(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                PROJECT,
                20,
            )

        self.assertEqual(result, response)
        api_request.assert_called_once_with(
            "https://gitlab.example",
            "token",
            "PRIVATE-TOKEN",
            "projects/17/jobs/20/retry",
            method="POST",
        )


class WorkflowTests(unittest.TestCase):
    def _args(self, *, dry_run=False):
        return argparse.Namespace(
            url="https://gitlab.example",
            token_env=None,
            branch="feature/task",
            target_branch="main",
            dry_run=dry_run,
        )

    def _plans(self):
        merge_request = tool.MergeRequest(PROJECT, MERGE_REQUEST, "application!4")
        branch_plan = tool.ManifestBranchPlan(
            MANIFEST_PROJECT,
            {"name": "feature/task"},
            "target-tip",
        )
        job_action = tool.JobAction(PROJECT, "application!4", 71, 20)
        return merge_request, branch_plan, job_action

    def _patch_preflight(self, merge_request, branch_plan, job_action):
        return (
            patch.object(tool, "resolve_token_details", return_value=("token", "PRIVATE-TOKEN")),
            patch.object(
                tool,
                "list_configured_projects",
                return_value=([PROJECT], {"yangtze/zc/zc_d": MANIFEST_PROJECT}, []),
            ),
            patch.object(tool, "discover_merge_requests", return_value=[merge_request]),
            patch.object(tool, "prepare_manifest_branch_plans", return_value=[branch_plan]),
            patch.object(tool, "prepare_job_actions", return_value=[job_action]),
        )

    def test_run_deletes_and_recreates_branches_before_playing_jobs(self):
        merge_request, branch_plan, job_action = self._plans()
        events = []
        preflight = self._patch_preflight(merge_request, branch_plan, job_action)
        with (
            preflight[0],
            preflight[1],
            preflight[2],
            preflight[3],
            preflight[4],
            patch.object(
                tool,
                "delete_branch",
                side_effect=lambda *args: events.append("delete"),
            ),
            patch.object(
                tool,
                "create_branch",
                side_effect=lambda *args: events.append("create"),
            ),
            patch.object(
                tool,
                "play_manual_job",
                side_effect=lambda *args: events.append("play") or {},
            ),
            redirect_stdout(io.StringIO()),
        ):
            result = tool._run(self._args())

        self.assertEqual(result, 0)
        self.assertEqual(events, ["delete", "create", "play"])

    def test_run_retries_successful_job_after_rebuilding_branch(self):
        merge_request, branch_plan, _ = self._plans()
        retry_action = tool.JobAction(
            PROJECT,
            "application!4",
            71,
            20,
            job_name="update_revision: [ZC_D_MANIFEST]",
            operation="retry",
        )
        events = []
        preflight = self._patch_preflight(
            merge_request,
            branch_plan,
            retry_action,
        )
        with (
            preflight[0],
            preflight[1],
            preflight[2],
            preflight[3],
            preflight[4],
            patch.object(
                tool,
                "delete_branch",
                side_effect=lambda *args: events.append("delete"),
            ),
            patch.object(
                tool,
                "create_branch",
                side_effect=lambda *args: events.append("create"),
            ),
            patch.object(
                tool,
                "retry_job",
                side_effect=lambda *args: events.append("retry") or {},
            ),
            patch.object(tool, "play_manual_job") as play_manual_job,
            redirect_stdout(io.StringIO()),
        ):
            result = tool._run(self._args())

        self.assertEqual(result, 0)
        self.assertEqual(events, ["delete", "create", "retry"])
        play_manual_job.assert_not_called()

    def test_dry_run_does_not_mutate_branches_or_play_jobs(self):
        merge_request, branch_plan, job_action = self._plans()
        preflight = self._patch_preflight(merge_request, branch_plan, job_action)
        output = io.StringIO()
        with (
            preflight[0],
            preflight[1],
            preflight[2],
            preflight[3],
            preflight[4],
            patch.object(tool, "delete_branch") as delete_branch,
            patch.object(tool, "create_branch") as create_branch,
            patch.object(tool, "play_manual_job") as play_manual_job,
            redirect_stdout(output),
        ):
            result = tool._run(self._args(dry_run=True))

        self.assertEqual(result, 0)
        delete_branch.assert_not_called()
        create_branch.assert_not_called()
        play_manual_job.assert_not_called()
        self.assertIn("would delete", output.getvalue())
        self.assertIn("would create", output.getvalue())
        self.assertIn("would play 'update_revision'", output.getvalue())

    def test_run_rejects_mixed_targets_before_any_branch_mutation(self):
        first, branch_plan, job_action = self._plans()
        second = tool.MergeRequest(
            PROJECT,
            {**MERGE_REQUEST, "target_branch": "release"},
            "application!5",
        )
        preflight = self._patch_preflight(first, branch_plan, job_action)
        args = self._args()
        args.target_branch = None
        with (
            preflight[0],
            preflight[1],
            patch.object(
                tool,
                "discover_merge_requests",
                return_value=[first, second],
            ),
            patch.object(tool, "prepare_manifest_branch_plans") as prepare_branches,
            patch.object(tool, "delete_branch") as delete_branch,
            redirect_stdout(io.StringIO()),
            self.assertRaisesRegex(RuntimeError, "multiple branches"),
        ):
            tool._run(args)

        prepare_branches.assert_not_called()
        delete_branch.assert_not_called()


if __name__ == "__main__":
    unittest.main()
