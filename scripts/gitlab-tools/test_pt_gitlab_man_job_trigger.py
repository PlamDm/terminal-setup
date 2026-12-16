from __future__ import annotations

import io
import unittest
from contextlib import redirect_stderr, redirect_stdout
from unittest.mock import patch

import pt_gitlab_man_job_trigger as trigger


class MergeRequestDiscoveryTests(unittest.TestCase):
    def test_project_scan_uses_configured_groups_and_named_projects(self):
        def pages(_url, _token, _header, path, params=None):
            if params and params.get("include_subgroups") == "true":
                return [
                    {
                        "id": 17,
                        "name": "application",
                        "path_with_namespace": "yangtze/zc/zc_d/application",
                    },
                    {
                        "id": 18,
                        "name": "manifests",
                        "path_with_namespace": "yangtze/zc/zc_d/manifests",
                    },
                ]
            return [
                {
                    "id": 19,
                    "name": "scripts",
                    "path_with_namespace": "yangtze/zc/scripts",
                },
                {
                    "id": 20,
                    "name": "shared",
                    "path_with_namespace": "yangtze/zc/shared",
                },
                {
                    "id": 21,
                    "name": "unconfigured",
                    "path_with_namespace": "yangtze/zc/unconfigured",
                },
            ]

        with patch.object(trigger, "get_pages", side_effect=pages):
            projects, missing = trigger.list_configured_projects(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
            )

        self.assertEqual(
            {project["id"] for project in projects},
            {17, 19, 20},
        )
        self.assertEqual(missing, [])

    def test_merge_request_search_uses_all_states_and_exact_source_branch(self):
        project = {"id": 17}
        merge_requests = [
            {"iid": 1, "source_branch": "feature/task"},
            {"iid": 2, "source_branch": "feature/task-extra"},
        ]
        with patch.object(
            trigger,
            "get_pages",
            return_value=merge_requests,
        ) as get_pages:
            result = trigger.list_merge_requests(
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
                "state": "all",
                "source_branch": "feature/task",
            },
        )

    def test_discussion_lookup_uses_the_project_merge_request_endpoint(self):
        project = {"id": 17, "path_with_namespace": "group/project"}
        merge_request = {"iid": 4}
        discussions = [{"id": "discussion-1", "notes": []}]
        with patch.object(
            trigger,
            "get_pages",
            return_value=discussions,
        ) as get_pages:
            result = trigger.list_merge_request_discussions(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                project,
                merge_request,
            )

        self.assertEqual(result, discussions)
        get_pages.assert_called_once_with(
            "https://gitlab.example",
            "token",
            "PRIVATE-TOKEN",
            "projects/17/merge_requests/4/discussions",
        )

    def test_unresolved_discussions_are_reported_regardless_of_author(self):
        discussions = [
            {
                "id": "open-thread",
                "notes": [
                    {
                        "system": False,
                        "resolvable": True,
                        "resolved": False,
                        "author": {"username": "another.user"},
                    }
                ],
            },
            {
                "id": "resolved-thread",
                "notes": [
                    {
                        "system": False,
                        "resolvable": True,
                        "resolved": True,
                    }
                ],
            },
            {
                "id": "system-note",
                "notes": [{"system": True}],
            },
        ]

        result = trigger.unresolved_discussion_ids(
            discussions,
            "group/project!4",
        )

        self.assertEqual(result, ["open-thread"])

    def test_invalid_thread_resolution_state_fails_closed(self):
        discussions = [
            {
                "id": "thread",
                "notes": [{"system": False, "resolvable": True}],
            }
        ]

        with self.assertRaisesRegex(RuntimeError, "invalid resolution state"):
            trigger.unresolved_discussion_ids(discussions, "group/project!4")

    def test_latest_pipeline_is_selected_by_creation_time(self):
        pipelines = [
            {"id": 71, "created_at": "2026-10-27T11:30:00Z"},
            {"id": 72, "created_at": "2026-10-27T11:20:00Z"},
        ]

        latest = trigger.latest_pipeline(pipelines, "group/project!4")

        self.assertEqual(latest, pipelines[0])

    def test_latest_pipeline_falls_back_to_highest_id_without_timestamps(self):
        pipelines = [{"id": 71}, {"id": 72}]

        latest = trigger.latest_pipeline(pipelines, "group/project!4")

        self.assertEqual(latest, pipelines[1])

    def test_latest_pipeline_lookup_uses_the_merge_request_endpoint(self):
        project = {"id": 17, "path_with_namespace": "group/project"}
        merge_request = {"iid": 4}
        pipelines = [{"id": 71, "created_at": "2026-10-27T11:30:00Z"}]
        with patch.object(
            trigger,
            "get_pages",
            return_value=pipelines,
        ) as get_pages:
            result = trigger.latest_merge_request_pipeline(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                project,
                merge_request,
            )

        self.assertEqual(result, pipelines[0])
        get_pages.assert_called_once_with(
            "https://gitlab.example",
            "token",
            "PRIVATE-TOKEN",
            "projects/17/merge_requests/4/pipelines",
        )

    def test_pipeline_job_lookup_excludes_retried_jobs(self):
        project = {"id": 17}
        pipeline = {"id": 71}
        with patch.object(trigger, "get_pages", return_value=[]) as get_pages:
            trigger.pipeline_jobs(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                project,
                pipeline,
                "group/project!4",
            )

        get_pages.assert_called_once_with(
            "https://gitlab.example",
            "token",
            "PRIVATE-TOKEN",
            "projects/17/pipelines/71/jobs",
            params={"include_retried": "false"},
        )

    def test_play_manual_job_posts_to_the_job_play_endpoint(self):
        project = {"id": 17}
        response = {"id": 810, "status": "pending"}
        with patch.object(
            trigger,
            "api_request",
            return_value=(response, {}),
        ) as api_request:
            result = trigger.play_manual_job(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                project,
                810,
            )

        self.assertEqual(result, response)
        api_request.assert_called_once_with(
            "https://gitlab.example",
            "token",
            "PRIVATE-TOKEN",
            "projects/17/jobs/810/play",
            method="POST",
        )

    def test_manual_job_selection_ignores_other_jobs_and_statuses(self):
        jobs = [
            {"id": 1, "name": "other_job", "status": "manual"},
            {
                "id": 2,
                "name": trigger.MANUAL_JOB_NAME,
                "status": "success",
            },
            {
                "id": 3,
                "name": trigger.MANUAL_JOB_NAME,
                "status": "manual",
            },
        ]

        job, reason = trigger.select_manual_job(jobs, "group/project!4")

        self.assertEqual(job, jobs[2])
        self.assertIsNone(reason)

    def test_multiple_matching_manual_jobs_are_rejected(self):
        jobs = [
            {"id": 1, "name": trigger.MANUAL_JOB_NAME, "status": "manual"},
            {"id": 2, "name": trigger.MANUAL_JOB_NAME, "status": "manual"},
        ]

        with self.assertRaisesRegex(RuntimeError, "multiple manual jobs"):
            trigger.select_manual_job(jobs, "group/project!4")


class TriggerCommandTests(unittest.TestCase):
    def setUp(self):
        self.project = {
            "id": 17,
            "path_with_namespace": "group/project",
        }
        self.merge_request = {
            "iid": 4,
            "source_branch": "feature/task",
        }
        self.pipeline = {
            "id": 71,
            "created_at": "2026-10-27T11:30:00Z",
        }
        self.job = {
            "id": 810,
            "name": trigger.MANUAL_JOB_NAME,
            "status": "manual",
        }
        self.common_patches = (
            patch.object(
                trigger,
                "resolve_token_details",
                return_value=("token", "PRIVATE-TOKEN"),
            ),
            patch.object(
                trigger,
                "list_configured_projects",
                return_value=([self.project], []),
            ),
            patch.object(
                trigger,
                "list_merge_requests",
                return_value=[self.merge_request],
            ),
            patch.object(
                trigger,
                "list_merge_request_discussions",
                return_value=[],
            ),
            patch.object(
                trigger,
                "latest_merge_request_pipeline",
                return_value=self.pipeline,
            ),
            patch.object(
                trigger,
                "pipeline_jobs",
                return_value=[self.job],
            ),
        )

    def test_dry_run_reports_the_job_without_playing_it(self):
        output = io.StringIO()
        with (
            self.common_patches[0],
            self.common_patches[1],
            self.common_patches[2],
            self.common_patches[3],
            self.common_patches[4],
            self.common_patches[5],
            patch.object(trigger, "play_manual_job") as play_manual_job,
            redirect_stdout(output),
        ):
            result = trigger.main(
                ["--source-branch", "feature/task", "--dry-run"]
            )

        self.assertEqual(result, 0)
        self.assertIn(
            "DRY-RUN group/project!4: would play 'manifests_multi_result' "
            "(pipeline 71, job 810)",
            output.getvalue(),
        )
        self.assertIn("would_trigger=1", output.getvalue())
        play_manual_job.assert_not_called()

    def test_normal_run_plays_the_manual_job(self):
        output = io.StringIO()
        with (
            self.common_patches[0],
            self.common_patches[1],
            self.common_patches[2],
            self.common_patches[3],
            self.common_patches[4],
            self.common_patches[5],
            patch.object(
                trigger,
                "play_manual_job",
                return_value={"id": 810, "status": "pending"},
            ) as play_manual_job,
            redirect_stdout(output),
        ):
            result = trigger.main(["--source-branch", "feature/task"])

        self.assertEqual(result, 0)
        play_manual_job.assert_called_once_with(
            trigger.DEFAULT_URL,
            "token",
            "PRIVATE-TOKEN",
            self.project,
            810,
        )
        self.assertIn("TRIGGERED group/project!4", output.getvalue())
        self.assertIn("triggered=1", output.getvalue())

    def test_unresolved_thread_blocks_all_job_triggers(self):
        second_merge_request = {
            "iid": 5,
            "source_branch": "feature/task",
        }
        unresolved_discussion = {
            "id": "open-thread",
            "notes": [
                {
                    "system": False,
                    "resolvable": True,
                    "resolved": False,
                }
            ],
        }
        output = io.StringIO()
        errors = io.StringIO()
        with (
            patch.object(
                trigger,
                "resolve_token_details",
                return_value=("token", "PRIVATE-TOKEN"),
            ),
            patch.object(
                trigger,
                "list_configured_projects",
                return_value=([self.project], []),
            ),
            patch.object(
                trigger,
                "list_merge_requests",
                return_value=[self.merge_request, second_merge_request],
            ),
            patch.object(
                trigger,
                "list_merge_request_discussions",
                side_effect=[[], [unresolved_discussion]],
            ),
            patch.object(
                trigger,
                "latest_merge_request_pipeline",
                return_value=self.pipeline,
            ),
            patch.object(trigger, "pipeline_jobs", return_value=[self.job]),
            patch.object(trigger, "play_manual_job") as play_manual_job,
            redirect_stdout(output),
            redirect_stderr(errors),
        ):
            result = trigger.main(["--source-branch", "feature/task"])

        self.assertEqual(result, 1)
        self.assertIn("BLOCKED group/project!5", output.getvalue())
        self.assertIn("no jobs were triggered", output.getvalue())
        play_manual_job.assert_not_called()

    def test_source_branch_is_required(self):
        errors = io.StringIO()
        with redirect_stderr(errors), self.assertRaises(SystemExit) as error:
            trigger.main([])

        self.assertEqual(error.exception.code, 2)

    def test_whitespace_branch_is_rejected_before_api_calls(self):
        errors = io.StringIO()
        with (
            patch.object(trigger, "_run") as run,
            redirect_stderr(errors),
            self.assertRaises(SystemExit) as error,
        ):
            trigger.main(["--source-branch", " feature/task "])

        self.assertEqual(error.exception.code, 2)
        run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
