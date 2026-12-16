#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: pt_reset.sh [--include-ignored | --keep-ignored] [--yes]

Reset tracked changes and remove untracked files from every Git project in the
repo client containing the current directory. Commits and .repo metadata are
preserved.

  --include-ignored  Also remove ignored files, including build output and local config.
  --keep-ignored     Preserve ignored files (the default).
  --yes              Skip confirmation prompts.
  -h, --help         Show this help.

Stale index.lock files are removed only after checking that no Git/repo command
appears to be active. This does not run repo sync.
EOF
}

die() {
  printf 'repo-reset: %s\n' "$*" >&2
  exit 1
}

include_ignored=0
ignored_option=
assume_yes=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --include-ignored)
      [ "$ignored_option" != keep ] || die 'Choose either --include-ignored or --keep-ignored.'
      ignored_option=include
      include_ignored=1
      ;;
    --keep-ignored)
      [ "$ignored_option" != include ] || die 'Choose either --include-ignored or --keep-ignored.'
      ignored_option=keep
      include_ignored=0
      ;;
    --yes)
      assume_yes=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      die "Unknown option: $1"
      ;;
  esac
  shift
done

find_repo_client_root() {
  local directory parent
  directory="$(pwd -P)" || return 1
  while :; do
    if [ -f "$directory/.repo/manifest.xml" ]; then
      printf '%s\n' "$directory"
      return 0
    fi
    [ "$directory" != / ] || break
    parent="$(dirname -- "$directory")"
    [ "$parent" != "$directory" ] || break
    directory="$parent"
  done
  return 1
}

check_active_vcs_processes() {
  local powershell status process_list
  powershell="$(command -v powershell.exe 2>/dev/null || command -v powershell 2>/dev/null || true)"
  if [ -n "$powershell" ]; then
    if "$powershell" -NoLogo -NoProfile -NonInteractive -Command '
      $ErrorActionPreference = "Stop"
      try {
        $active = @(Get-CimInstance -ClassName Win32_Process | Where-Object {
          $_.Name -match "(?i)^git(?:-[^.]+)?\.exe$" -or
          $_.CommandLine -match "(?i)(^|[\s\\/])repo(?:\.py|\.cmd|\.bat)?\s+[A-Za-z0-9_-]+(?=\s|$)"
        })
        if ($active.Count -gt 0) {
          $active | ForEach-Object {
            [Console]::Error.WriteLine(("{0}: {1}" -f $_.ProcessId, $_.CommandLine))
          }
          exit 1
        }
        exit 0
      } catch {
        [Console]::Error.WriteLine($_.Exception.Message)
        exit 2
      }
    '; then
      return 1
    else
      status=$?
      [ "$status" -eq 1 ] && return 0
      return 2
    fi
  fi

  command -v ps >/dev/null 2>&1 || return 2
  command -v awk >/dev/null 2>&1 || return 2
  process_list="$(ps -eo pid=,comm=,args=)" || return 2
  if printf '%s\n' "$process_list" | awk '
    $2 ~ /^git([-.][^[:space:]]*)?$/ ||
    $0 ~ /(^|[[:space:]\/])repo([.]py|[.]cmd|[.]bat)?[[:space:]]+[[:alnum:]_-]+([[:space:]]|$)/ {
      print
      found = 1
    }
    END { exit (found ? 0 : 1) }
  '; then
    return 0
  fi
  return 1
}

ensure_no_active_vcs_processes() {
  local result
  if check_active_vcs_processes; then
    die 'An active Git/repo command was detected. Close it before resetting.'
  else
    result=$?
  fi
  [ "$result" -eq 1 ] || die 'Could not safely check for active Git/repo commands.'
}

confirm() {
  local expected="$1" prompt="$2" answer
  if [ "$assume_yes" -eq 1 ]; then
    return 0
  fi
  [ -t 0 ] || die 'Interactive confirmation is required; pass --yes to run non-interactively.'
  printf '%s' "$prompt"
  IFS= read -r answer || die 'Could not read confirmation.'
  [ "$answer" = "$expected" ] || die 'Cancelled.'
}

normalize_git_path() {
  local git_path="$1"
  case "$git_path" in
    [[:alpha:]]:/*)
      command -v cygpath >/dev/null 2>&1 || return 1
      git_path="$(cygpath -u "$git_path")" || return 1
      ;;
  esac
  printf '%s\n' "$git_path"
}

if ! client_root="$(find_repo_client_root)"; then
  die 'Run this from inside a repo client containing .repo/manifest.xml.'
fi

if [ -n "${REPO_LAUNCHER:-}" ]; then
  [ -f "$REPO_LAUNCHER" ] || die "REPO_LAUNCHER is not a file: $REPO_LAUNCHER"
  REPO_CMD=("$REPO_LAUNCHER")
elif repo_path="$(command -v repo 2>/dev/null)"; then
  REPO_CMD=("$repo_path")
elif [ -f "$client_root/.repo/repo/repo" ]; then
  if command -v python3 >/dev/null 2>&1; then
    REPO_CMD=(python3 "$client_root/.repo/repo/repo")
  elif command -v python >/dev/null 2>&1; then
    REPO_CMD=(python "$client_root/.repo/repo/repo")
  else
    die 'The local repo launcher exists, but Python was not found.'
  fi
else
  die 'The repo command was not found on PATH or in .repo/repo.'
fi

ensure_no_active_vcs_processes

if ! project_lock_output="$("${REPO_CMD[@]}" forall --ignore-missing -c git rev-parse --path-format=absolute --git-path index.lock)"; then
  die 'Could not inspect index.lock files in repo projects.'
fi
project_lock_paths=()
while IFS= read -r project_lock; do
  project_lock="${project_lock%$'\r'}"
  [ -n "$project_lock" ] || continue
  project_lock="$(normalize_git_path "$project_lock")" ||
    die "Could not resolve project index.lock path: $project_lock"
  if [ -e "$project_lock" ]; then
    project_lock_paths+=("$project_lock")
  fi
done <<< "$project_lock_output"

metadata_lock_paths=()
for metadata_repo in "$client_root/.repo/manifests" "$client_root/.repo/repo"; do
  [ -d "$metadata_repo" ] || continue
  if metadata_lock="$(git -C "$metadata_repo" rev-parse --path-format=absolute --git-path index.lock 2>/dev/null)"; then
    metadata_lock="$(normalize_git_path "$metadata_lock")" ||
      die "Could not resolve metadata index.lock path: $metadata_repo"
    if [ -e "$metadata_lock" ]; then
      metadata_lock_paths+=("$metadata_lock")
    fi
  fi
done

if [ "${#project_lock_paths[@]}" -gt 0 ] || [ "${#metadata_lock_paths[@]}" -gt 0 ]; then
  if [ "${#project_lock_paths[@]}" -gt 0 ]; then
    printf 'Stale index.lock candidates in repo projects:\n'
    printf '  %s\n' "${project_lock_paths[@]}"
  fi
  if [ "${#metadata_lock_paths[@]}" -gt 0 ]; then
    printf 'Stale index.lock candidates in .repo metadata:\n'
    printf '  %s\n' "${metadata_lock_paths[@]}"
  fi
  ensure_no_active_vcs_processes
  confirm 'REMOVE-STALE-LOCKS' 'Type REMOVE-STALE-LOCKS to delete these lock files and continue: '

  for project_lock in "${project_lock_paths[@]}"; do
    rm -f -- "$project_lock" || die "Could not remove stale lock: $project_lock"
  done
  for metadata_lock in "${metadata_lock_paths[@]}"; do
    rm -f -- "$metadata_lock" || die "Could not remove stale lock: $metadata_lock"
  done
fi

if [ "$include_ignored" -eq 1 ]; then
  clean_flags='-ffdx'
  ignored_description='will be deleted'
else
  clean_flags='-ffd'
  ignored_description='will be preserved (use --include-ignored to delete them)'
fi

printf 'Repo client: %s\n' "$client_root"
printf 'Ignored files %s.\n' "$ignored_description"
printf '\nCurrent repo status:\n'
"${REPO_CMD[@]}" --no-pager status || die 'repo status failed.'

printf '\nUntracked-file cleanup preview:\n'
"${REPO_CMD[@]}" forall --ignore-missing -c git clean --dry-run "$clean_flags" ||
  die 'Could not preview repo cleanup.'

confirm RESET 'Type RESET to discard changes across all Git projects: '
ensure_no_active_vcs_processes

if ! "${REPO_CMD[@]}" forall --ignore-missing -c git reset --hard HEAD; then
  die 'Reset failed; some projects may already have been reset.'
fi
if ! "${REPO_CMD[@]}" forall --ignore-missing -c git clean "$clean_flags"; then
  die 'Cleanup failed; some projects may already have been reset or cleaned.'
fi

printf '\nRepo status after reset:\n'
"${REPO_CMD[@]}" --no-pager status || die 'Reset completed, but repo status failed.'
