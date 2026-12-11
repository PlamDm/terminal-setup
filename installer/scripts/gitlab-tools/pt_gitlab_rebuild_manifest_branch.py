#!/usr/bin/env python3
from pt_gitlab_rebuild_manifest_branch import (
    DEFAULT_URL,
    GROUP_PATHS,
    MANUAL_JOB_NAME,
    PROJECT_NAMES,
    PROJECT_NAMESPACE_PATH,
    main,
)

__all__ = [
    "DEFAULT_URL",
    "GROUP_PATHS",
    "MANUAL_JOB_NAME",
    "PROJECT_NAMES",
    "PROJECT_NAMESPACE_PATH",
    "main",
]


if __name__ == "__main__":
    raise SystemExit(main())
