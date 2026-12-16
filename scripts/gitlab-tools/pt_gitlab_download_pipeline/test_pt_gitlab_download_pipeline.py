import io
import json
import os
import tempfile
import unittest
import urllib.request
import zipfile
from argparse import Namespace
from pathlib import Path
from unittest.mock import patch

from . import pt_gitlab_download_pipeline as downloader


class SearchTests(unittest.TestCase):
    def test_search_requires_each_term(self):
        self.assertIsNotNone(
            downloader.search_score("build:bazel ZC_D failed", "bazel failed")
        )
        self.assertIsNone(
            downloader.search_score("build:bazel ZC_D failed", "bazel missing")
        )

    def test_search_supports_fuzzy_and_wildcard_matches(self):
        self.assertIsNotNone(downloader.search_score("build pipeline", "bld"))
        self.assertIsNotNone(downloader.search_score("build:bazel", "build:*"))
        self.assertIsNone(downloader.search_score("build:bazel", "build:*test"))

    def test_search_ranks_earlier_word_matches_higher(self):
        first = downloader.search_score("failed pipeline", "fail")
        second = downloader.search_score("a failed pipeline", "fail")
        self.assertGreater(first, second)


class FilteringTests(unittest.TestCase):
    def test_job_filters_combine_stage_and_name(self):
        jobs = [
            {"id": 1, "stage": "build", "name": "build:bazel:app"},
            {"id": 2, "stage": "test", "name": "test:bazel:app"},
            {"id": 3, "stage": "build", "name": "build:compiler:app"},
        ]
        selected = downloader.filter_jobs(
            jobs,
            stages=["BU*"],
            name_patterns=["*BAZEL*"],
        )
        self.assertEqual([job["id"] for job in selected], [1])


class PipelineUrlTests(unittest.TestCase):
    pipeline_url = (
        "https://git.swf.i.mercedes-benz.com/yangtze/zc/zc_f/manifests/"
        "-/pipelines/26957005"
    )

    def test_parse_pipeline_url_resolves_project_and_pipeline(self):
        self.assertEqual(
            downloader.parse_pipeline_url(self.pipeline_url),
            (
                "https://git.swf.i.mercedes-benz.com",
                "ZC_F",
                "manifests",
                26957005,
            ),
        )

    def test_pipeline_url_opens_download_scope_directly(self):
        pipeline = {
            "id": 26957005,
            "status": "success",
            "ref": "main",
            "sha": "abc123",
        }
        job = {"id": 77, "name": "test:smoke", "stage": "test", "status": "success"}
        download_result = {
            "id": "77",
            "name": "test:smoke",
            "errors": [],
            "trace": False,
            "artifacts": False,
        }
        expected_pipeline_url = (
            "https://git.swf.i.mercedes-benz.com/yangtze/zc/zc_f/manifests/"
            "-/pipelines/26957005"
        )

        for url_arguments in (
            [self.pipeline_url],
            ["--url", self.pipeline_url],
        ):
            with self.subTest(url_arguments=url_arguments):
                with tempfile.TemporaryDirectory() as output:
                    with (
                        patch.object(
                            downloader.sys,
                            "argv",
                            [
                                "pt_gitlab_download_pipeline",
                                *url_arguments,
                                "--output",
                                output,
                                "--workers",
                                "1",
                            ],
                        ),
                        patch.object(
                            downloader,
                            "token_details",
                            return_value=("token", "PRIVATE-TOKEN"),
                        ),
                        patch.object(
                            downloader,
                            "api_json",
                            return_value=pipeline,
                        ) as pipeline_request,
                        patch.object(
                            downloader,
                            "get_pages",
                            return_value=[job],
                        ) as jobs_request,
                        patch.object(
                            downloader,
                            "select_job_scope",
                            return_value=[job],
                        ) as scope_picker,
                        patch.object(
                            downloader,
                            "download_job",
                            return_value=download_result,
                        ),
                        patch.object(downloader.sys, "stdin", io.StringIO()),
                    ):
                        self.assertEqual(downloader.main(), 0)

                self.assertEqual(
                    pipeline_request.call_args.args[3],
                    "projects/yangtze%2Fzc%2Fzc_f%2Fmanifests/"
                    "pipelines/26957005",
                )
                self.assertEqual(
                    jobs_request.call_args.args[3],
                    "projects/yangtze%2Fzc%2Fzc_f%2Fmanifests/"
                    "pipelines/26957005/jobs",
                )
                scope_picker.assert_called_once_with([job], expected_pipeline_url)


class OutputNamingTests(unittest.TestCase):
    def test_long_tag_folder_name_includes_the_full_tag(self):
        ref = "SW_R20_ZC_D_V10.3.2_" + ("release/" * 20)
        commit = "282139ecce1c552abbfb129d5de25a62e47a53e4"
        folder_name = downloader.ref_folder_name("tag", ref, commit)

        self.assertTrue(folder_name.startswith(f"t-{ref.replace('/', '-')}-"))
        self.assertTrue(folder_name.endswith("-c282139ecce1c"))

    def test_long_branch_folder_name_includes_the_full_branch(self):
        ref = "feature/long_branch_name/fix_pipeline_download"
        folder_name = downloader.ref_folder_name(
            "branch",
            ref,
            "a" * 40,
        )

        self.assertTrue(
            folder_name.startswith(f"b-{ref.replace('/', '-')}-")
        )

    def test_ref_digest_prevents_collisions_after_name_sanitization(self):
        first = downloader.ref_folder_name(
            "branch",
            "release/a",
            "a" * 40,
        )
        second = downloader.ref_folder_name(
            "branch",
            "release-a",
            "a" * 40,
        )

        self.assertNotEqual(first, second)

    def test_commit_only_folder_uses_abbreviated_sha(self):
        self.assertEqual(
            downloader.ref_folder_name(
                "commit",
                None,
                "282139ecce1c552abbfb129d5de25a62e47a53e4",
            ),
            "c-282139ecce1c",
        )


class ApiTests(unittest.TestCase):
    def test_get_pages_stops_at_requested_limit(self):
        pages = [
            (json.dumps([{"id": 1}, {"id": 2}]).encode(), {"x-next-page": "2"}),
            (json.dumps([{"id": 3}, {"id": 4}]).encode(), {"x-next-page": ""}),
        ]
        with patch.object(downloader, "api_request", side_effect=pages) as request:
            result = downloader.get_pages(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                "projects/1/pipelines",
                limit=3,
            )

        self.assertEqual([item["id"] for item in result], [1, 2, 3])
        self.assertEqual(request.call_count, 2)
        self.assertEqual(request.call_args_list[1].args[4]["per_page"], 1)

    def test_api_download_streams_to_an_atomic_destination(self):
        class MemoryResponse(io.BytesIO):
            headers = {}

        with tempfile.TemporaryDirectory() as temporary_directory:
            destination = Path(temporary_directory) / "trace.log"
            with patch.object(
                downloader,
                "_open_response",
                return_value=MemoryResponse(b"trace contents"),
            ):
                size = downloader.api_download(
                    "https://gitlab.example",
                    "token",
                    "PRIVATE-TOKEN",
                    "projects/1/jobs/2/trace",
                    destination,
                    accept="text/plain",
                )

            self.assertEqual(size, len(b"trace contents"))
            self.assertEqual(destination.read_bytes(), b"trace contents")
            self.assertFalse(destination.with_name("trace.log.part").exists())

    def test_api_download_rejects_incomplete_content_length(self):
        class ShortResponse(io.BytesIO):
            headers = {"Content-Length": "20"}

        with tempfile.TemporaryDirectory() as temporary_directory:
            destination = Path(temporary_directory) / "artifact.zip"
            with patch.object(
                downloader,
                "_open_response",
                return_value=ShortResponse(b"short"),
            ):
                with self.assertRaisesRegex(RuntimeError, "Incomplete GitLab download"):
                    downloader.api_download(
                        "https://gitlab.example",
                        "token",
                        "PRIVATE-TOKEN",
                        "projects/1/jobs/2/artifacts",
                        destination,
                    )

            self.assertFalse(destination.exists())
            self.assertFalse(destination.with_name("artifact.zip.part").exists())

    def test_api_download_removes_partial_file_on_interruption(self):
        class InterruptedResponse(io.BytesIO):
            def read(self, size=-1):
                raise OSError("connection reset")

        with tempfile.TemporaryDirectory() as temporary_directory:
            destination = Path(temporary_directory) / "trace.log"
            with patch.object(
                downloader,
                "_open_response",
                return_value=InterruptedResponse(),
            ):
                with self.assertRaisesRegex(RuntimeError, "response was interrupted"):
                    downloader.api_download(
                        "https://gitlab.example",
                        "token",
                        "PRIVATE-TOKEN",
                        "projects/1/jobs/2/trace",
                        destination,
                    )

            self.assertFalse(destination.exists())
            self.assertFalse(destination.with_name("trace.log.part").exists())

    def test_downloaded_artifact_is_extracted_and_archive_removed(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            output = Path(temporary_directory)
            job = {
                "id": 15,
                "name": "build",
                "status": "success",
                "artifacts_file": {"filename": "artifacts.zip"},
            }

            def download_archive(*args, **kwargs):
                with zipfile.ZipFile(args[4], "w") as archive:
                    archive.writestr("build/output.txt", "build output")

            with patch.object(
                downloader,
                "api_download",
                side_effect=download_archive,
            ) as api_download:
                result = downloader.download_job(
                    "https://gitlab.example",
                    "token",
                    "PRIVATE-TOKEN",
                    "group/project",
                    job,
                    output,
                    download_traces=False,
                    force=False,
                    project_url="https://gitlab.example/group/project",
                )

            job_directory = output / "j15"
            api_download.assert_called_once()
            self.assertTrue(result["artifacts"])
            self.assertEqual(result["artifacts_status"], "downloaded")
            self.assertEqual(
                (job_directory / "build" / "output.txt").read_text(encoding="utf-8"),
                "build output",
            )
            self.assertFalse((job_directory / "artifacts.zip").exists())
            self.assertTrue(
                (job_directory / downloader.ARTIFACT_EXTRACTION_MARKER).is_file()
            )

    def test_existing_archive_is_extracted_once_without_opening_nested_archives(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            output = Path(temporary_directory)
            job_directory = output / "j16"
            job_directory.mkdir()
            archive_path = job_directory / "artifacts.zip"
            nested_bytes = io.BytesIO()
            with zipfile.ZipFile(nested_bytes, "w") as nested_archive:
                nested_archive.writestr("inside.txt", "nested")
            with zipfile.ZipFile(archive_path, "w") as archive:
                archive.writestr("logs/build.txt", "top level")
                archive.writestr("nested.zip", nested_bytes.getvalue())
            job = {
                "id": 16,
                "name": "build",
                "status": "success",
                "artifacts_file": {"filename": "artifacts.zip"},
            }
            arguments = (
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                "group/project",
                job,
                output,
            )

            with patch.object(downloader, "api_download") as api_download:
                result = downloader.download_job(
                    *arguments,
                    download_traces=False,
                    force=False,
                    project_url="https://gitlab.example/group/project",
                )

            api_download.assert_not_called()
            self.assertEqual(result["artifacts_status"], "extracted")
            self.assertEqual(
                (job_directory / "logs" / "build.txt").read_text(encoding="utf-8"),
                "top level",
            )
            self.assertEqual(
                (job_directory / "nested.zip").read_bytes(),
                nested_bytes.getvalue(),
            )
            self.assertFalse((job_directory / "inside.txt").exists())
            self.assertFalse(archive_path.exists())

            with patch.object(downloader, "api_download") as api_download:
                rerun = downloader.download_job(
                    *arguments,
                    download_traces=False,
                    force=False,
                    project_url="https://gitlab.example/group/project",
                )

            api_download.assert_not_called()
            self.assertTrue(rerun["artifacts"])
            self.assertEqual(rerun["artifacts_status"], "skipped")

    def test_unsafe_archive_paths_are_rejected_and_zip_is_kept(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            output = Path(temporary_directory)
            job_directory = output / "j17"
            job_directory.mkdir()
            archive_path = job_directory / "artifacts.zip"
            with zipfile.ZipFile(archive_path, "w") as archive:
                archive.writestr("../escaped.txt", "unsafe")
            job = {
                "id": 17,
                "name": "build",
                "status": "success",
                "artifacts_file": {"filename": "artifacts.zip"},
            }
            with patch.object(downloader, "api_download") as api_download:
                result = downloader.download_job(
                    "https://gitlab.example",
                    "token",
                    "PRIVATE-TOKEN",
                    "group/project",
                    job,
                    output,
                    download_traces=False,
                    force=False,
                    project_url="https://gitlab.example/group/project",
                )

            api_download.assert_not_called()
            self.assertFalse(result["artifacts"])
            self.assertEqual(result["artifacts_status"], "failed")
            self.assertTrue(archive_path.is_file())
            self.assertFalse((output / "escaped.txt").exists())
            self.assertFalse(
                (job_directory / downloader.ARTIFACT_EXTRACTION_MARKER).exists()
            )

    def test_cross_host_redirect_does_not_forward_gitlab_credentials(self):
        request = urllib.request.Request(
            "https://gitlab.example/api/v4/jobs/1/artifacts",
            headers={"PRIVATE-TOKEN": "secret", "Accept": "application/zip"},
        )
        redirected = downloader.GitLabRedirectHandler().redirect_request(
            request,
            None,
            302,
            "Found",
            {},
            "https://storage.example/artifacts.zip",
        )

        self.assertIsNotNone(redirected)
        self.assertFalse(
            any(
                key.casefold() == "private-token"
                for key in redirected.headers
            )
        )
        self.assertEqual(redirected.get_header("Accept"), "application/zip")

    def test_existing_job_files_are_reported_as_skipped(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            output = Path(temporary_directory)
            job = {
                "id": 8,
                "name": "build",
                "status": "success",
                "artifacts_file": {"filename": "artifacts.zip"},
            }
            job_directory = output / "j8"
            job_directory.mkdir()
            (job_directory / "trace.log").write_text("trace", encoding="utf-8")
            downloader.write_json(
                job_directory / downloader.ARTIFACT_EXTRACTION_MARKER,
                {"job_id": "8", "artifact_name": "artifacts.zip"},
            )
            with patch.object(downloader, "api_download") as api_download:
                result = downloader.download_job(
                    "https://gitlab.example",
                    "token",
                    "PRIVATE-TOKEN",
                    "group/project",
                    job,
                    output,
                    download_traces=True,
                    force=False,
                    project_url="https://gitlab.example/group/project",
                )

        api_download.assert_not_called()
        self.assertTrue(result["trace"])
        self.assertTrue(result["artifacts"])
        self.assertEqual(result["trace_status"], "skipped")
        self.assertEqual(result["artifacts_status"], "skipped")

    def test_pipeline_search_uses_server_side_filters(self):
        pipeline = {"id": 12, "status": "failed"}
        with patch.object(downloader, "get_pages", return_value=[pipeline]) as request:
            selected = downloader.choose_pipeline(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                "group/project",
                "branch",
                "main",
                None,
                status="failed",
                updated_after="2026-09-01T00:00:00Z",
                updated_before="2026-09-30T00:00:00Z",
                max_results=25,
            )

        self.assertEqual(selected, pipeline)
        params = request.call_args.args[4]
        self.assertEqual(params["ref"], "main")
        self.assertEqual(params["status"], "failed")
        self.assertEqual(params["updated_after"], "2026-09-01T00:00:00Z")
        self.assertEqual(params["updated_before"], "2026-09-30T00:00:00Z")
        self.assertEqual(request.call_args.kwargs["limit"], 25)

    def test_commit_picker_applies_pipeline_filters(self):
        pipelines = [{"sha": "abc123", "status": "failed"}]
        with (
            patch.object(downloader, "get_pages", return_value=pipelines) as request,
            patch.object(downloader, "picker", side_effect=[[2], [0]]),
        ):
            selected = downloader.choose_ref(
                "https://gitlab.example",
                "token",
                "PRIVATE-TOKEN",
                "group/project",
                max_results=30,
                status="failed",
                updated_after="2026-09-01T00:00:00Z",
            )

        self.assertEqual(selected, (None, None, "abc123"))
        params = request.call_args.args[4]
        self.assertEqual(params["status"], "failed")
        self.assertEqual(params["updated_after"], "2026-09-01T00:00:00Z")
        self.assertEqual(request.call_args.kwargs["limit"], 30)


class TokenTests(unittest.TestCase):
    def test_gitlab_token_environment_variable_is_supported(self):
        with patch.dict(os.environ, {"GITLAB_TOKEN": "secret"}, clear=True):
            token, header = downloader.token_details(Namespace(token_env=None))
        self.assertEqual(token, "secret")
        self.assertEqual(header, "PRIVATE-TOKEN")


if __name__ == "__main__":
    unittest.main()
