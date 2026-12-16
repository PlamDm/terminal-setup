#!/usr/bin/env bash
set -eu

script_dir="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
if [ -z "${REPO_INIT_PYTHON:-}" ] &&
   [ -n "${PYTHONHOME:-}" ] &&
   [ -f "${PYTHONHOME%/}/python.exe" ]; then
  export REPO_INIT_PYTHON="${PYTHONHOME%/}/python.exe"
fi
unset PYTHONHOME PYTHONPATH

if command -v python3 >/dev/null 2>&1; then
  exec python3 "$script_dir/pt_init_common.py" "$@"
fi
if command -v python >/dev/null 2>&1; then
  exec python "$script_dir/pt_init_common.py" "$@"
fi

printf '%s\n' 'repo-init-common: Python 3 was not found on PATH.' >&2
exit 127
