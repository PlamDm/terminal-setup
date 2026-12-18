#!/usr/bin/env bash
# User-owned terminal tools for macOS, Linux and native Windows.
set -euo pipefail
PD_DIR="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PD_INSTALLER_PARENT="$(CDPATH= cd -- "$PD_DIR/.." && pwd -P)"
PD_ROOT="$PD_INSTALLER_PARENT/output"
unset PD_INSTALLER_PARENT
PD_ROOT_EXPLICIT=0
PD_USER_HOME="${PD_USER_HOME:-$HOME}"
PD_REPO="https://github.com/PlamDm/RustifiedGit.git"
PD_DRY_RUN=0
PD_ONLY_CODEX=0
PD_ACTIVATE=0
PD_INTERACTIVE=0
PD_USE_EXISTING_MSYS2=0
PD_MSYS2_READ_ONLY=0
PD_MSYS2_ROOT_ARG=""
PD_MSYS2_SEARCH_PATH_ARG=""
PD_DEVTOOLS_ROOT_ARG=""
PD_PREVIEW_OS=""
PD_TEMP=""
PD_PACKAGE_DIR=""
PD_OFFLINE=0
PD_DOWNLOAD_ONLY=0
PD_RUSTIFIEDGIT_DEV=0
PD_PROFILE="${PD_PROFILE:-}"
PD_SELECTION_MODE="${PD_SELECTION_MODE:-all}"
PD_SELECTED_TOOLS="${PD_SELECTED_TOOLS:-}"

log() { printf '[playground] %s\n' "$*"; }
die() { printf '[playground] ERROR: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
fetch() { curl --fail --location --show-error --retry 3 --connect-timeout 20 "$1" --output "$2"; }
pd_selected() {
  local pd_id="$1"
  if [ "$PD_ONLY_CODEX" -eq 1 ]; then
    [ "$pd_id" = codex ]
    return
  fi
  if [ "$PD_RUSTIFIEDGIT_DEV" -eq 1 ] && [ "$pd_id" = git ]; then return 0; fi
  if [ "$PD_SELECTION_MODE" = explicit ] && [ "$pd_id" = git ] &&
      [ "$PD_PROFILE" != dt-shell ]; then
    case ",$PD_SELECTED_TOOLS," in *,"rustifiedgit",*) return 0 ;; esac
  fi
  [ "$PD_SELECTION_MODE" = explicit ] || return 0
  case ",$PD_SELECTED_TOOLS," in *,"$pd_id",*) return 0 ;; esac
  return 1
}
usage() {
  cat <<'EOF'
Usage: bash install.sh [options]

Install terminal tools, Yazi helpers, Copilot CLI, VS Code and portable editors.
Default output: the repository's output/ folder beside this installer.
By default, leaves profiles and persistent PATH unchanged. Source env-extra.sh.

  --interactive         Explicitly request the interactive menu (default for installs).
  --package-dir DIR    Read verified archives from a local offline bundle.
  --offline            Never download; missing or corrupted packages fail explicitly.
  --download-only      Prepare a verified archive bundle without installing tools.
  --rustifiedgit-dev   Clone RustifiedGit and prepare its managed Rust/Git development tools.
  --profile NAME       Select a preset install profile (Windows: dt-shell).
  --devtools-root DIR  Select the d_t root for --profile dt-shell.
  --dry-run            Preview without downloads or filesystem changes.
  --only-codex         Open the interactive menu limited to the managed Codex CLI.
  --no-activate        Install without changing profiles or persistent PATH.
  --activate           Opt in to shell hooks and desktop user PATH registration.
  --root DIR           Choose another absolute playground directory.
  --use-existing-msys2 Reuse MSYS2; install missing packages without changing installed packages.
  --msys2-read-only    Reuse installed MSYS2 packages only; fail for unavailable selections.
  --msys2-root DIR     Select an existing MSYS2 root on Windows.
  --msys2-search-path DIR  Search this folder and its subfolders for MSYS2.
  --platform OS        Preview macos, linux or windows; requires --dry-run.
  -h, --help           Show help.

Windows: use install.ps1, or run this from an existing MSYS2/Git Bash.
macOS/Linux: verified binary packages and their dependencies stay under install/conda.
EOF
}
while [ "$#" -gt 0 ]; do
  case "$1" in
    --interactive) PD_INTERACTIVE=1; shift ;;
    --offline) PD_OFFLINE=1; shift ;;
    --download-only) PD_DOWNLOAD_ONLY=1; shift ;;
    --rustifiedgit-dev) PD_RUSTIFIEDGIT_DEV=1; shift ;;
    --dry-run) PD_DRY_RUN=1; shift ;;
    --only-codex) PD_ONLY_CODEX=1; shift ;;
    --no-activate) PD_ACTIVATE=0; shift ;;
    --activate) PD_ACTIVATE=1; shift ;;
    --use-existing-msys2) PD_USE_EXISTING_MSYS2=1; shift ;;
    --msys2-read-only) PD_MSYS2_READ_ONLY=1; shift ;;
    --root|--package-dir|--msys2-root|--msys2-search-path|--platform|--profile|--devtools-root)
      [ "$#" -ge 2 ] && [ -n "$2" ] || die "Missing value for $1."
      case "$1" in
        --root) PD_ROOT="$2"; PD_ROOT_EXPLICIT=1 ;;
        --package-dir) PD_PACKAGE_DIR="$2" ;;
        --msys2-root) PD_MSYS2_ROOT_ARG="$2" ;;
        --msys2-search-path) PD_MSYS2_SEARCH_PATH_ARG="$2" ;;
        --platform) PD_PREVIEW_OS="$2" ;;
        --profile) PD_PROFILE="$2" ;;
        --devtools-root) PD_DEVTOOLS_ROOT_ARG="$2" ;;
      esac
      shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown option: $1. Use --help." ;;
  esac
done
if [ "$PD_INTERACTIVE" -ne 1 ] && [ "$PD_SELECTION_MODE" != explicit ] &&
    [ "$PD_DOWNLOAD_ONLY" -ne 1 ]; then
  PD_INTERACTIVE=1
fi
[ "$PD_DOWNLOAD_ONLY" -ne 1 ] || [ "$PD_INTERACTIVE" -ne 1 ] ||
  die "--download-only cannot be combined with --interactive."
if [ "$PD_RUSTIFIEDGIT_DEV" -eq 1 ]; then
  [ "$PD_ONLY_CODEX" -ne 1 ] || die "--rustifiedgit-dev cannot be combined with --only-codex."
  [ "$PD_DOWNLOAD_ONLY" -ne 1 ] || die "--rustifiedgit-dev cannot be combined with --download-only."
  if [ "$PD_SELECTION_MODE" != explicit ] && [ "$PD_INTERACTIVE" -ne 1 ]; then
    PD_SELECTION_MODE=explicit
    PD_SELECTED_TOOLS=git
  elif [ "$PD_SELECTION_MODE" = explicit ]; then
    case ",$PD_SELECTED_TOOLS," in *,git,*) ;; *)
      if [ -n "$PD_SELECTED_TOOLS" ]; then PD_SELECTED_TOOLS="$PD_SELECTED_TOOLS,git"
      else PD_SELECTED_TOOLS=git; fi ;;
    esac
  fi
fi
[ "$PD_DRY_RUN" -eq 1 ] || [ -z "$PD_PREVIEW_OS" ] || die "--platform requires --dry-run."
case "$PD_ROOT" in /*) ;; *) die "--root must be an absolute path." ;; esac
detect_os() {
  case "$(uname -s)" in
    Darwin) printf 'macos\n' ;;
    Linux) printf 'linux\n' ;;
    MSYS*|MINGW*|CYGWIN*) printf 'windows\n' ;;
    *) die "Unsupported operating system: $(uname -s)." ;;
  esac
}
PD_OS="${PD_PREVIEW_OS:-$(detect_os)}"
case "$PD_OS" in macos|linux|windows) ;; *) die "Unknown platform: $PD_OS." ;; esac
case "$PD_PROFILE" in
  '') ;;
  dt-shell)
    [ "$PD_OS" = windows ] || die "--profile dt-shell is only available on Windows."
    [ "$PD_ONLY_CODEX" -ne 1 ] || die "Choose --profile dt-shell or --only-codex, not both."
    [ "$PD_RUSTIFIEDGIT_DEV" -ne 1 ] || die "--profile dt-shell cannot be combined with --rustifiedgit-dev."
    [ "$PD_ACTIVATE" -ne 1 ] || die "--profile dt-shell uses its sourceable activation script instead of persistent PATH changes."
    if [ "$PD_SELECTION_MODE" != explicit ] &&
        { [ "$PD_DRY_RUN" -eq 1 ] || [ "$PD_DOWNLOAD_ONLY" -eq 1 ]; }; then
      PD_SELECTION_MODE=explicit
      PD_SELECTED_TOOLS='yazi,fzf,btop,rustifiedgit,vscode'
    fi
    PD_MSYS2_READ_ONLY=1 ;;
  *) die "Unknown profile: $PD_PROFILE. Supported profiles: dt-shell." ;;
esac
[ -z "$PD_DEVTOOLS_ROOT_ARG" ] || [ "$PD_PROFILE" = dt-shell ] ||
  die "--devtools-root requires --profile dt-shell."
case "$PD_ROOT" in
  /|*:*|*$'\n'*|*$'\r'*) die "Choose a dedicated playground directory." ;;
  "$HOME") [ "$PD_OS" = windows ] || die "Choose a dedicated playground directory." ;;
esac
if [ "$PD_SELECTION_MODE" = explicit ]; then
  [ -n "$PD_SELECTED_TOOLS" ] || die "The explicit tool selection is empty."
  pd_selection="$PD_SELECTED_TOOLS"
  while [ -n "$pd_selection" ]; do
    pd_id="${pd_selection%%,*}"
    [ -n "$pd_id" ] || die "Empty tool ID in the explicit selection."
    awk -F '\t' -v id="$pd_id" -v os="$PD_OS" '$1 == id && index("," $3 ",", "," os ",") { found = 1 } END { exit !found }' \
      "$PD_DIR/lib/interactive-tools.tsv" || die "Unsupported tool selection: $pd_id on $PD_OS."
    case "$pd_selection" in *,*) pd_selection="${pd_selection#*,}"; [ -n "$pd_selection" ] || die "Empty tool ID in the explicit selection." ;; *) break ;; esac
  done
  if [ "$PD_OS" = windows ] && pd_selected copilot && ! pd_selected pwsh; then PD_SELECTED_TOOLS="$PD_SELECTED_TOOLS,pwsh"; fi
fi
if [ "$PD_MSYS2_READ_ONLY" -eq 1 ] && [ "$PD_OS" != windows ]; then
  die "--msys2-read-only is only available on Windows."
fi
if [ "$PD_DOWNLOAD_ONLY" -eq 1 ] && [ "$PD_OS" != windows ] && pd_selected rustifiedgit; then
  die "RustifiedGit tracks moving origin/main and cannot be captured in a locked download-only bundle; select other tools or install it online."
fi

if [ "$PD_DRY_RUN" -eq 1 ]; then
  log "Preview only; no downloads or changes."
  log "Root: $PD_ROOT"
  log "Installations: $PD_ROOT/install; commands: $PD_ROOT/bin; configuration: $PD_ROOT/config."
  if [ "$PD_SELECTION_MODE" = explicit ]; then log "Selected tools: $PD_SELECTED_TOOLS"
  elif [ "$PD_ONLY_CODEX" -eq 1 ]; then log "Selected tools: codex"
  elif [ "$PD_INTERACTIVE" -eq 1 ]; then
    log "Interactive selection is required; no tools have been selected yet."
  else
    pd_catalog_tools="$(awk -F '\t' -v os="$PD_OS" '$1 !~ /^#/ && index("," $3 ",", "," os ",") { printf "%s%s", separator, $1; separator = "," }' \
      "$PD_DIR/lib/interactive-tools.tsv")"
    log "Selected tools: $pd_catalog_tools"
  fi
  if [ "$PD_OS" = windows ]; then
    log "Windows downloads use native HTTPS trust and pinned package hashes."
    if [ "$PD_PROFILE" = dt-shell ]; then
      log 'The d_t profile reuses its existing MSYS2 read-only; no d_t startup files are modified.'
      log "Source $PD_ROOT/activate-dt.sh from d_t Bash after installation."
    else
      log "The default MSYS2 runtime and all managed configuration stay under the root."
    fi
    if [ "$PD_MSYS2_READ_ONLY" -eq 1 ]; then
      log "Read-only reuse fails explicitly for selected tools missing from the existing MSYS2 runtime."
    fi
  else
    log "Unix packages and dependencies use pinned hashes under $PD_ROOT/install/conda."
  fi
  if pd_selected rustifiedgit; then
    if [ "$PD_OS" = windows ]; then log 'RustifiedGit uses the pinned prebuilt Windows release.'
    else log "RustifiedGit is cloned under $PD_ROOT/src/RustifiedGit and built from the latest origin/main commit."; fi
  fi
  if [ "$PD_ONLY_CODEX" -eq 1 ] || pd_selected codex; then
    log "Codex configuration and state stay under $PD_ROOT/config/codex."
  fi
  if [ "$PD_RUSTIFIEDGIT_DEV" -eq 1 ]; then
    log "RustifiedGit development checkout: $PD_ROOT/src/RustifiedGit; managed Rust/Cargo environment."
  fi
  if [ "$PD_ACTIVATE" -eq 1 ]; then
    log "Opt in to registering managed directories under $PD_ROOT/bin and $PD_ROOT/scripts (depth ${PD_PLAYGROUND_PATH_DEPTH:-1}) in supported PATH settings."
    if [ "$PD_OS" = windows ]; then log "Also update the persistent Windows user PATH for PowerShell/CMD/apps."; fi
  else
    log "Leave profiles and persistent PATH unchanged."
  fi
  if [ "$PD_PROFILE" = dt-shell ]; then
    log "Reuse d_t MSYS2 read-only; source $PD_ROOT/activate-dt.sh from d_t Bash after installation."
  fi
  exit 0
fi

if [ "$PD_OS" = windows ] && { [ "${PD_MSYS2_READY:-}" != 1 ] || [ "$PD_INTERACTIVE" -eq 1 ]; }; then
  have powershell.exe && have cygpath || die "Run install.ps1 from Windows PowerShell."
  pd_windows_args=()
  if [ "$PD_ONLY_CODEX" -eq 1 ]; then pd_windows_args+=(-OnlyCodex); fi
  if [ "$PD_INTERACTIVE" -eq 1 ]; then pd_windows_args+=(-Interactive); fi
  if [ "$PD_PROFILE" = dt-shell ]; then pd_windows_args+=(-Profile dt-shell); fi
  if [ -n "$PD_DEVTOOLS_ROOT_ARG" ]; then pd_windows_args+=(-DevToolsRoot "$(cygpath -w "$PD_DEVTOOLS_ROOT_ARG")"); fi
  if [ "$PD_ACTIVATE" -eq 1 ]; then pd_windows_args+=(-Activate); else pd_windows_args+=(-NoActivate); fi
  if [ "$PD_USE_EXISTING_MSYS2" -eq 1 ]; then pd_windows_args+=(-UseExistingMsys2); fi
  if [ "$PD_MSYS2_READ_ONLY" -eq 1 ]; then pd_windows_args+=(-Msys2ReadOnly); fi
  if [ "$PD_RUSTIFIEDGIT_DEV" -eq 1 ]; then pd_windows_args+=(-RustifiedGitDev); fi
  if [ "$PD_OFFLINE" -eq 1 ]; then pd_windows_args+=(-Offline); fi
  if [ "$PD_DOWNLOAD_ONLY" -eq 1 ]; then pd_windows_args+=(-DownloadOnly); fi
  if [ -n "$PD_PACKAGE_DIR" ]; then pd_windows_args+=(-PackageDirectory "$(cygpath -w "$PD_PACKAGE_DIR")"); fi
  if [ -n "$PD_MSYS2_ROOT_ARG" ]; then
    pd_windows_args+=(-Msys2Root "$(cygpath -w "$PD_MSYS2_ROOT_ARG")")
  fi
  if [ -n "$PD_MSYS2_SEARCH_PATH_ARG" ]; then
    pd_windows_args+=(-Msys2SearchPath "$(cygpath -w "$PD_MSYS2_SEARCH_PATH_ARG")")
  fi
  exec powershell.exe -NoProfile -NonInteractive -File \
    "$(cygpath -w "$PD_DIR/install.ps1")" -PlaygroundRoot "$(cygpath -w "$PD_ROOT")" \
    "${pd_windows_args[@]}"
fi

if [ "$PD_INTERACTIVE" -eq 1 ]; then
  . "$PD_DIR/lib/interactive.sh"
  trap 'pd_tui_restore 2>/dev/null || true' EXIT
  trap 'pd_tui_restore 2>/dev/null || true; exit 130' INT
  trap 'pd_tui_restore 2>/dev/null || true; exit 143' TERM
  PD_INSTALL="$PD_ROOT/install"
  PD_BIN="$PD_ROOT/bin"
  if [ "$PD_SELECTION_MODE" != explicit ]; then
    pd_choose_install_directory "$PD_ROOT" || exit 0
    case "$PD_ROOT" in /*) ;; *) die "The selected install folder must be an absolute path." ;; esac
    case "$PD_ROOT" in /|"$HOME"|*:*|*$'\n'*|*$'\r'*) die "Choose a dedicated playground directory." ;; esac
    PD_INSTALL="$PD_ROOT/install"
    PD_BIN="$PD_ROOT/bin"
    pd_show_tool_menu || exit 0
    if [ "$PD_RUSTIFIEDGIT_DEV" -eq 1 ]; then
      case ",$PD_SELECTED_TOOLS," in *,git,*) ;; *)
        if [ -n "$PD_SELECTED_TOOLS" ]; then PD_SELECTED_TOOLS="$PD_SELECTED_TOOLS,git"
        else PD_SELECTED_TOOLS=git; fi ;;
      esac
    fi
  fi
  if [ -z "$PD_SELECTED_TOOLS" ] && [ "$PD_SELECTION_MODE" = explicit ]; then
    log "No tools selected; nothing was installed."
    exit 0
  fi
fi

PD_INSTALL="$PD_ROOT/install"
PD_BIN="$PD_ROOT/bin"
. "$PD_DIR/lib/environment.sh"
. "$PD_DIR/lib/rustifiedgit.sh"
. "$PD_DIR/lib/portable.sh"
. "$PD_DIR/lib/yazi.sh"
. "$PD_DIR/lib/msys2.sh"
if [ "$PD_OS" != windows ]; then
  . "$PD_DIR/lib/unix.sh"
  pd_unix_preflight
fi
[ "${EUID:-$(id -u)}" -ne 0 ] || die "Run from your normal user account."
if [ "$PD_ONLY_CODEX" -ne 1 ]; then
  if [ "$PD_OS" = windows ]; then
    case "$PD_ROOT" in *[[:space:]]*) die "MSYS2 requires an install path without whitespace." ;; esac
  fi
fi
umask 077
mkdir -p "$PD_ROOT"
PD_ROOT="$(CDPATH= cd -- "$PD_ROOT" && pwd)"
PD_INSTALL="$PD_ROOT/install"
PD_BIN="$PD_ROOT/bin"
if [ "$PD_OS" = windows ]; then
  PD_MSYS2_ROOT="$PD_MSYS2_ROOT_ARG"
  [ -n "$PD_MSYS2_ROOT" ] || PD_MSYS2_ROOT="$PD_INSTALL/msys2"
  case "$PD_MSYS2_ROOT" in *[[:space:]]*) die "MSYS2 requires a path without whitespace." ;; esac
  [ -x "${PD_MSYS2_ROOT%/}/usr/bin/bash.exe" ] || die "MSYS2 was not found at $PD_MSYS2_ROOT."
fi
mkdir -p "$PD_INSTALL" "$PD_BIN" "$PD_ROOT/config" "$PD_ROOT/state" "$PD_ROOT/cache" "$PD_ROOT/tmp"
export TMPDIR="$PD_ROOT/tmp"
PD_TEMP="$(mktemp -d "$PD_ROOT/tmp/install.XXXXXX")"
cleanup() {
  if type pd_tui_restore >/dev/null 2>&1; then pd_tui_restore 2>/dev/null || true; fi
  if [ -n "$PD_TEMP" ] && [ -d "$PD_TEMP" ]; then rm -rf -- "$PD_TEMP"; fi
}
trap cleanup EXIT
trap 'pd_tui_restore 2>/dev/null || true; exit 130' INT
trap 'pd_tui_restore 2>/dev/null || true; exit 143' TERM
trap 'printf "[playground] Failed at line %s. Fix the reported error and rerun.\n" "$LINENO" >&2' ERR
if [ "$PD_DOWNLOAD_ONLY" -ne 1 ]; then pd_write_environment; fi
pd_wants_unix_tools() {
  local pd_id
  for pd_id in bash git yazi btop fzf; do
    pd_selected "$pd_id" && return 0
  done
  return 1
}
install_windows_tools() {
  [ -x /usr/bin/pacman.exe ] || die "Use install.ps1 to initialize MSYS2."
  [ "$(uname -m)" = x86_64 ] || die "The MSYS2 package set requires x64."
  if [ "$PD_MSYS2_READ_ONLY" -eq 1 ]; then
    log "Using installed MSYS2 packages as-is; selected unavailable tools will fail."
  else
    [ "${PD_MSYS2_PACKAGES_READY:-0}" = 1 ] || die "Use install.ps1 to prepare hash-locked MSYS2 dependencies."
  fi
  if [ -d "${PD_MSYS2_ROOT%/}/ucrt64/bin" ]; then
    PD_TOOL_BIN="${PD_MSYS2_ROOT%/}/ucrt64/bin"
  elif [ -d "${PD_MSYS2_ROOT%/}/mingw64/bin" ]; then
    PD_TOOL_BIN="${PD_MSYS2_ROOT%/}/mingw64/bin"
  else
    PD_TOOL_BIN="${PD_MSYS2_ROOT%/}/usr/bin"
  fi
  export PATH="$PD_TOOL_BIN:/usr/bin:$PATH"
  PD_WEZTERM=""; PD_BTOP=""; PD_FZF=""; PD_YAZI=""; PD_YA=""; PD_RUSTIFIEDGIT=""; PD_GIT=""
  PD_COPILOT=""; PD_NOTEPAD=""; PD_PWSH=""
  if pd_selected git; then
    if [ -x "${PD_MSYS2_ROOT%/}/usr/bin/git.exe" ]; then
      PD_GIT="${PD_MSYS2_ROOT%/}/usr/bin/git.exe"
    elif [ -n "${PD_DEVTOOLS_ROOT:-}" ]; then
      pd_git_candidate="$(cygpath -u -U "$PD_DEVTOOLS_ROOT/bin/PortableGit/cmd/git.exe")"
      if [ -x "$pd_git_candidate" ]; then PD_GIT="$pd_git_candidate"; fi
      unset pd_git_candidate
    fi
  fi
  if pd_selected fzf && [ -n "${PD_FZF_EXE:-}" ]; then PD_FZF="$(cygpath -u -U "$PD_FZF_EXE")"; fi
  if pd_selected yazi; then
    [ -n "${PD_YAZI_EXE:-}" ] && [ -n "${PD_YA_EXE:-}" ] ||
      die "Yazi was selected but its locked executables were not provided."
    PD_YAZI="$(cygpath -u -U "$PD_YAZI_EXE")"
    PD_YA="$(cygpath -u -U "$PD_YA_EXE")"
  fi
  if pd_selected rustifiedgit && [ -n "${PD_RUSTIFIEDGIT_EXE:-}" ]; then
    PD_RUSTIFIEDGIT="$(cygpath -u -U "$PD_RUSTIFIEDGIT_EXE")"
  fi
  if pd_selected wezterm; then
    [ -n "${PD_WEZTERM_EXE:-}" ] || die "WezTerm was selected but its executable path was not provided."
    PD_WEZTERM="$(cygpath -u -U "$PD_WEZTERM_EXE")"
  fi
  if pd_selected btop; then
    [ -n "${PD_BTOP_EXE:-}" ] || die "btop was selected but its executable path was not provided."
    PD_BTOP="$(cygpath -u -U "$PD_BTOP_EXE")"
  fi
  if pd_selected copilot; then
    [ -n "${PD_COPILOT_EXE:-}" ] || die "Copilot CLI was selected but its executable path was not provided."
    PD_COPILOT="$(cygpath -u -U "$PD_COPILOT_EXE")"
  fi
  if pd_selected notepadpp; then
    [ -n "${PD_NOTEPAD_EXE:-}" ] || die "Notepad++ was selected but its executable path was not provided."
    PD_NOTEPAD="$(cygpath -u -U "$PD_NOTEPAD_EXE")"
  fi
  if pd_selected pwsh; then
    [ -n "${PD_PWSH_EXE:-}" ] || die "PowerShell 7 was selected but its executable path was not provided."
    PD_PWSH="$(cygpath -u -U "$PD_PWSH_EXE")"
  fi
}
install_codex() {
  if [ "$PD_OS" = windows ]; then
    [ -x "$PD_INSTALL/codex/bin/codex.exe" ] || die "Run install.ps1 to install native Codex."
  else
    install_portable_codex_unix
  fi
}
register_command() {
  local pd_name="$1" pd_target="$2"
  [ -x "$pd_target" ] || die "Installed executable not found: $pd_target."
  pd_write_launcher "$pd_name" "$pd_target"
  if [ "$PD_OS" = windows ]; then
    case "$pd_target" in
      "$PD_ROOT"/*) pd_manifest_target="${pd_target#"$PD_ROOT"/}" ;;
      *) pd_manifest_target="$(cygpath -w "$pd_target")" ;;
    esac
    printf '%s\t%s\n' "$pd_name" "$pd_manifest_target" >> "$PD_TEMP/windows-commands.tsv"
  fi
}
unregister_command() {
  local pd_name="$1" pd_launcher pd_legacy_launcher pd_candidate
  pd_launcher="$(pd_launcher_path "$pd_name")"
  pd_legacy_launcher="$PD_BIN/$pd_name"
  for pd_candidate in "$pd_launcher" "$pd_legacy_launcher"; do
    if [ -f "$pd_candidate" ] && grep -Fq '# Managed playground launcher.' "$pd_candidate"; then
      rm -f -- "$pd_candidate"
    fi
  done
  if [ "$PD_OS" = windows ] && [ -f "$PD_TEMP/windows-commands.previous.tsv" ] &&
      awk -F '\t' -v name="$pd_name" '$1 == name { found = 1 } END { exit !found }' \
        "$PD_TEMP/windows-commands.previous.tsv"; then
    for pd_candidate in "$pd_launcher.cmd" "$PD_BIN/$pd_name.cmd"; do
      if [ -f "$pd_candidate" ] &&
         { grep -Fq 'rem Managed by terminal-setup.' "$pd_candidate" ||
           { grep -Fq 'for %%I in ("%~dp0..") do set "PD_ROOT=%%~fI"' "$pd_candidate" &&
             grep -Fq 'set "PD_PLAYGROUND_ROOT=%PD_ROOT%"' "$pd_candidate"; }; }; then
        rm -f -- "$pd_candidate"
      fi
    done
  fi
}
register_available_command() {
  local pd_name="$1" pd_target="$2"
  if [ -x "$pd_target" ]; then
    register_command "$pd_name" "$pd_target"
  elif [ "$PD_MSYS2_READ_ONLY" -eq 1 ]; then
    die "Selected command '$pd_name' is unavailable in read-only MSYS2."
  else
    register_command "$pd_name" "$pd_target"
  fi
}

register_optional_command() {
  local pd_name="$1" pd_target="$2"
  if [ -x "$pd_target" ]; then
    register_command "$pd_name" "$pd_target"
  else
    log "Skipping optional Yazi helper '$pd_name'; it is unavailable in this MSYS2 runtime."
  fi
}

pd_windows_command_selected() {
  case "$1" in
    bash|git|fzf|yazi|rustifiedgit|wezterm|btop|codex|copilot)
      pd_selected "$1" ;;
    ya|file|ffmpeg|ffprobe|7z|7zz|jq|pdftoppm|pdftotext|pdfinfo|fd|rg|zoxide|resvg|magick|xclip|wl-copy|wl-paste|gio)
      pd_selected yazi ;;
    code) return 1 ;;
    'notepad++') pd_selected notepadpp ;;
    pwsh) pd_selected pwsh ;;
    *) return 1 ;;
  esac
}

if [ "$PD_OS" = windows ]; then
  if [ "$PD_ONLY_CODEX" -ne 1 ]; then install_windows_tools; fi
elif pd_wants_unix_tools; then
  install_unix_tools
else
  PD_TOOL_BIN="$PD_INSTALL/conda/bin"
fi
if [ "$PD_OS" != windows ] &&
    { pd_selected copilot || pd_selected vscode || pd_selected wezterm; }; then
  install_portable_unix_tools
fi
if pd_selected rustifiedgit; then
  install_rustifiedgit
fi
if [ "$PD_RUSTIFIEDGIT_DEV" -eq 1 ]; then pd_install_rustifiedgit_dev; fi
if [ "$PD_OS" = windows ] && pd_selected yazi; then install_portable_yazi_windows; fi
if pd_selected codex; then install_codex; fi
if [ "$PD_DOWNLOAD_ONLY" -eq 1 ]; then
  log "Verified offline bundle is ready in $PD_ROOT/cache; no selected tools or profiles were installed."
  exit 0
fi

if [ "$PD_OS" = windows ]; then
  if [ -f "$PD_ROOT/state/windows-commands.tsv" ]; then
    cp "$PD_ROOT/state/windows-commands.tsv" "$PD_TEMP/windows-commands.previous.tsv"
  fi
  if [ -f "$PD_TEMP/windows-commands.previous.tsv" ] &&
      awk -F '\t' '$1 == "code" { found = 1 } END { exit !found }' "$PD_TEMP/windows-commands.previous.tsv"; then
    unregister_command code
  fi
  if [ "$PD_SELECTION_MODE" = explicit ] || [ "$PD_ONLY_CODEX" -eq 1 ]; then
    : > "$PD_TEMP/windows-commands.tsv"
    if [ -f "$PD_TEMP/windows-commands.previous.tsv" ]; then
      while IFS=$'\t' read -r pd_name pd_target; do
        [ -n "$pd_name" ] || continue
        if [ "$pd_name" != code ] && ! pd_windows_command_selected "$pd_name"; then
          printf '%s\t%s\n' "$pd_name" "$pd_target" >> "$PD_TEMP/windows-commands.tsv"
        fi
      done < "$PD_TEMP/windows-commands.previous.tsv"
    fi
  else
    : > "$PD_TEMP/windows-commands.tsv"
  fi
fi
if pd_selected codex; then
  if [ "$PD_OS" = windows ]; then
    register_command codex "$PD_INSTALL/codex/bin/codex.exe"
  else
    register_command codex "$PD_INSTALL/codex/bin/codex"
  fi
fi
if [ "$PD_OS" = windows ]; then
  if pd_selected bash; then register_command bash "${PD_MSYS2_ROOT%/}/usr/bin/bash.exe"; fi
  if pd_selected git; then
    if [ -n "$PD_GIT" ]; then register_command git "$PD_GIT"
    else register_available_command git "${PD_MSYS2_ROOT%/}/usr/bin/git.exe"; fi
  fi
  if pd_selected yazi; then
    if [ -n "$PD_YAZI" ] && [ -n "$PD_YA" ]; then
      register_command yazi "$PD_YAZI"
      register_command ya "$PD_YA"
    else
      for pd_cmd in yazi ya; do register_available_command "$pd_cmd" "$PD_INSTALL/yazi/bin/$pd_cmd.exe"; done
    fi
  fi
  if pd_selected fzf; then
    if [ -n "$PD_FZF" ]; then register_command fzf "$PD_FZF"
    else register_available_command fzf "${PD_MSYS2_ROOT%/}/ucrt64/bin/fzf.exe"; fi
  fi
  if pd_selected btop; then register_command btop "$PD_BTOP"; fi
  if pd_selected rustifiedgit; then
    if [ -n "$PD_RUSTIFIEDGIT" ]; then register_command rustifiedgit "$PD_RUSTIFIEDGIT"
    else register_available_command rustifiedgit "$PD_INSTALL/rustifiedgit/bin/rustifiedgit.exe"; fi
  fi
  if pd_selected copilot; then register_command copilot "$PD_COPILOT"; fi
  if pd_selected notepadpp; then register_command 'notepad++' "$PD_NOTEPAD"; fi
  if pd_selected pwsh; then register_command pwsh "$PD_PWSH"; fi
else
  for pd_cmd in bash yazi ya git btop fzf; do
    pd_id="$pd_cmd"
    [ "$pd_cmd" != ya ] || pd_id=yazi
    if pd_selected "$pd_id"; then register_command "$pd_cmd" "$PD_TOOL_BIN/$pd_cmd"; fi
  done
  if pd_selected rustifiedgit; then register_command rustifiedgit "$PD_INSTALL/rustifiedgit/bin/rustifiedgit"; fi
  if pd_selected wezterm; then register_command wezterm "$PD_WEZTERM"; fi
  if pd_selected copilot; then register_command copilot "$PD_COPILOT"; fi
  if pd_selected vscode; then register_command code "$PD_CODE"; fi
fi
if pd_selected wezterm && [ "$PD_OS" = windows ]; then
  register_command wezterm "$PD_WEZTERM"
fi
if pd_selected yazi; then
  pd_install_yazi_git_plugin() {
    local pd_plugin_directory="$PD_ROOT/config/yazi/plugins/git.yazi"
    local pd_plugin_main="$pd_plugin_directory/main.lua"
    [ -f "$pd_plugin_main" ] && return 0
    [ ! -e "$pd_plugin_directory" ] && [ ! -L "$pd_plugin_directory" ] ||
      die "The Yazi Git plugin directory exists but is incomplete; refusing to overwrite it: $pd_plugin_directory."
    [ "$PD_OFFLINE" -ne 1 ] ||
      die "The Yazi Git plugin is missing and cannot be installed in offline mode: $pd_plugin_main."
    local pd_ya="$PD_TOOL_BIN/ya"
    local pd_yazi_config_home="$PD_ROOT/config/yazi"
    local pd_yazi_cache_home="$PD_ROOT/cache/yazi"
    local pd_yazi_state_home="$PD_ROOT/state/yazi"
    if [ "$PD_OS" = windows ]; then
      pd_ya="$PD_YA"
      pd_yazi_config_home="$(cygpath -m "$pd_yazi_config_home")" ||
        die 'Could not resolve the Yazi configuration path.'
      pd_yazi_cache_home="$(cygpath -m "$pd_yazi_cache_home")" ||
        die 'Could not resolve the Yazi cache path.'
      pd_yazi_state_home="$(cygpath -m "$pd_yazi_state_home")" ||
        die 'Could not resolve the Yazi state path.'
    fi
    [ -x "$pd_ya" ] || die "The Yazi package manager is missing: $pd_ya."
    mkdir -p "$PD_ROOT/config/yazi" "$PD_ROOT/cache/yazi" "$PD_ROOT/state/yazi" ||
      die 'Could not create the Yazi configuration, cache and state directories.'
    (
      cd "$PD_ROOT/config/yazi"
      YAZI_CONFIG_HOME="$pd_yazi_config_home" \
        YAZI_CACHE_HOME="$pd_yazi_cache_home" \
        YAZI_STATE_HOME="$pd_yazi_state_home" \
        "$pd_ya" pkg add yazi-rs/plugins:git
    ) || die 'The Yazi Git plugin could not be installed.'
    [ -f "$pd_plugin_main" ] ||
      die "The Yazi Git plugin package did not provide its entry point: $pd_plugin_main."
  }
  pd_patch_yazi_git_plugin() {
    local pd_plugin_main="$PD_ROOT/config/yazi/plugins/git.yazi/main.lua"
    local pd_patch_file="$PD_DIR/templates/yazi/patches/git-symlink-status.patch"
    local pd_patch_directory pd_was_readonly=0
    [ -f "$pd_plugin_main" ] ||
      die "The Yazi Git plugin entry point was not found: $pd_plugin_main."
    grep -Fq -- '-- BEGIN terminal-setup symlink-aware Git status' "$pd_plugin_main" && return 0
    if [ "$PD_OS" = windows ]; then return 0; fi
    command -v git >/dev/null 2>&1 ||
      { log 'Skipping the Yazi symlink-status patch because Git is not available during installation.'; return 0; }
    [ -f "$pd_patch_file" ] ||
      die "The Yazi symlink-status patch is missing: $pd_patch_file."
    pd_patch_directory="$(mktemp -d "$PD_ROOT/tmp/yazi-git-patch.XXXXXX")" ||
      die 'Could not create a temporary directory for patching the Yazi Git plugin.'
    cp -- "$pd_plugin_main" "$pd_patch_directory/main.lua" ||
      { rm -rf -- "$pd_patch_directory"; die 'Could not copy the Yazi Git plugin for patching.'; }
    if ! git -C "$pd_patch_directory" init --quiet ||
      ! git -C "$pd_patch_directory" config core.autocrlf false ||
      ! git -C "$pd_patch_directory" add -- main.lua; then
      rm -rf -- "$pd_patch_directory"
      die 'Could not prepare the Yazi Git plugin for patching.'
    fi
    if ! git -C "$pd_patch_directory" apply --check "$pd_patch_file"; then
      rm -rf -- "$pd_patch_directory"
      die "The Yazi symlink-status patch does not match the installed plugin: $pd_plugin_main."
    fi
    if ! git -C "$pd_patch_directory" apply "$pd_patch_file"; then
      rm -rf -- "$pd_patch_directory"
      die 'Could not apply the Yazi symlink-status patch.'
    fi
    grep -Fq -- '-- BEGIN terminal-setup symlink-aware Git status' "$pd_patch_directory/main.lua" || {
      rm -rf -- "$pd_patch_directory"
      die 'The Yazi symlink-status patch did not add its marker.'
    }
    if [ ! -w "$pd_plugin_main" ]; then
      pd_was_readonly=1
      chmod u+w "$pd_plugin_main" || {
        rm -rf -- "$pd_patch_directory"
        die 'Could not temporarily make the Yazi Git plugin writable.'
      }
    fi
    cp -- "$pd_patch_directory/main.lua" "$pd_plugin_main" || {
      [ "$pd_was_readonly" -eq 0 ] || chmod u-w "$pd_plugin_main"
      rm -rf -- "$pd_patch_directory"
      die 'Could not install the patched Yazi Git plugin.'
    }
    if [ "$pd_was_readonly" -eq 1 ]; then
      chmod u-w "$pd_plugin_main" || {
        rm -rf -- "$pd_patch_directory"
        die 'Could not restore the Yazi Git plugin read-only permissions.'
      }
    fi
    rm -rf -- "$pd_patch_directory"
  }
  pd_install_yazi_git_plugin
  pd_patch_yazi_git_plugin
  if [ "$PD_OS" = windows ] && [ ! -x "$PD_TOOL_BIN/7z.exe" ] && [ ! -x "$PD_TOOL_BIN/7zz.exe" ]; then
    log "Skipping optional Yazi archive preview; 7-Zip is unavailable in this MSYS2 runtime."
  fi
  for pd_cmd in file ffmpeg ffprobe 7z 7zz jq pdftoppm pdftotext pdfinfo fd rg zoxide resvg magick xclip wl-copy wl-paste gio; do
    pd_suffix=""; if [ "$PD_OS" = windows ]; then pd_suffix=.exe; fi
    if [ -x "$PD_TOOL_BIN/$pd_cmd$pd_suffix" ]; then register_command "$pd_cmd" "$PD_TOOL_BIN/$pd_cmd$pd_suffix";
    elif [ "$PD_OS" = windows ] && [ "$pd_cmd" = file ] && [ -x "${PD_MSYS2_ROOT%/}/usr/bin/file.exe" ]; then
      register_command file "${PD_MSYS2_ROOT%/}/usr/bin/file.exe"
    elif [ "$PD_OS" = windows ]; then
      case "$pd_cmd" in
        ffmpeg|ffprobe|jq|pdftoppm|pdftotext|pdfinfo|fd|rg|zoxide|resvg|magick)
          register_optional_command "$pd_cmd" "$PD_TOOL_BIN/$pd_cmd.exe" ;;
      esac
    fi
  done
  for pd_config in init.lua keymap.toml theme.toml yazi.toml; do
    if [ ! -e "$PD_ROOT/config/yazi/$pd_config" ]; then cp "$PD_DIR/yazi/$pd_config" "$PD_ROOT/config/yazi/$pd_config"; fi
  done
  pd_yazi_history_script="$PD_ROOT/config/yazi/scripts/open-rsgit-file-history.ps1"
  if [ ! -e "$pd_yazi_history_script" ] && [ ! -L "$pd_yazi_history_script" ]; then
    mkdir -p "$(dirname "$pd_yazi_history_script")"
    cp "$PD_DIR/templates/yazi/scripts/open-rsgit-file-history.ps1" "$pd_yazi_history_script"
  fi
  pd_yazi_notepadpp_script="$PD_ROOT/config/yazi/scripts/open-notepadpp.ps1"
  if [ ! -e "$pd_yazi_notepadpp_script" ] && [ ! -L "$pd_yazi_notepadpp_script" ]; then
    mkdir -p "$(dirname "$pd_yazi_notepadpp_script")"
    cp "$PD_DIR/templates/yazi/scripts/open-notepadpp.ps1" "$pd_yazi_notepadpp_script"
  fi
  for pd_yazi_script in open-copilot-tab.ps1 open-psexe-tab.ps1 run-psexe.ps1 run-copilot.ps1 open-vscode.ps1; do
    pd_yazi_script_destination="$PD_ROOT/config/yazi/scripts/$pd_yazi_script"
    if [ ! -e "$pd_yazi_script_destination" ] && [ ! -L "$pd_yazi_script_destination" ]; then
      mkdir -p "$(dirname "$pd_yazi_script_destination")"
      cp "$PD_DIR/templates/yazi/scripts/$pd_yazi_script" "$pd_yazi_script_destination"
    fi
  done
  for pd_yazi_plugin in compare-menu.yazi copy-bash-path.yazi fzf.yazi whatchanged.yazi; do
    pd_yazi_plugin_source="$PD_DIR/templates/yazi/plugins/$pd_yazi_plugin"
    pd_yazi_plugin_destination="$PD_ROOT/config/yazi/plugins/$pd_yazi_plugin"
    if [ ! -e "$pd_yazi_plugin_destination" ] && [ ! -L "$pd_yazi_plugin_destination" ]; then
      mkdir -p "$(dirname "$pd_yazi_plugin_destination")"
      cp -R "$pd_yazi_plugin_source" "$pd_yazi_plugin_destination"
    fi
  done
  pd_yazi_fzf_plugin_destination="$PD_ROOT/config/yazi/plugins/fzf.yazi"
  pd_yazi_fzf_plugin_main="$pd_yazi_fzf_plugin_destination/main.lua"
  if [ -d "$pd_yazi_fzf_plugin_destination" ] && [ ! -L "$pd_yazi_fzf_plugin_destination" ] &&
    [ ! -e "$pd_yazi_fzf_plugin_main" ] && [ ! -L "$pd_yazi_fzf_plugin_main" ]; then
    cp "$PD_DIR/templates/yazi/plugins/fzf.yazi/main.lua" "$pd_yazi_fzf_plugin_main"
  fi
  pd_yazi_whatchanged_plugin_destination="$PD_ROOT/config/yazi/plugins/whatchanged.yazi"
  pd_yazi_whatchanged_plugin_main="$pd_yazi_whatchanged_plugin_destination/main.lua"
  pd_yazi_whatchanged_plugin_license="$pd_yazi_whatchanged_plugin_destination/LICENSE"
  if [ -d "$pd_yazi_whatchanged_plugin_destination" ] && [ ! -L "$pd_yazi_whatchanged_plugin_destination" ]; then
    if [ ! -e "$pd_yazi_whatchanged_plugin_main" ] && [ ! -L "$pd_yazi_whatchanged_plugin_main" ]; then
      cp "$PD_DIR/templates/yazi/plugins/whatchanged.yazi/main.lua" "$pd_yazi_whatchanged_plugin_main"
    fi
    if [ ! -e "$pd_yazi_whatchanged_plugin_license" ] && [ ! -L "$pd_yazi_whatchanged_plugin_license" ]; then
      cp "$PD_DIR/templates/yazi/plugins/whatchanged.yazi/LICENSE" "$pd_yazi_whatchanged_plugin_license"
    fi
  fi
  [ -f "$pd_yazi_whatchanged_plugin_main" ] ||
    die "The Yazi whatchanged plugin is missing: $pd_yazi_whatchanged_plugin_main."
  pd_yazi_keymap="$PD_ROOT/config/yazi/keymap.toml"
  if ! grep -Fq 'run = "plugin copy-bash-path"' "$pd_yazi_keymap"; then
    if grep -Eq '^[[:space:]]*on[[:space:]]*=[[:space:]]*\[[[:space:]]*"c"[[:space:]]*,[[:space:]]*"b"[[:space:]]*\][[:space:]]*$' "$pd_yazi_keymap"; then
      log "The Yazi c-b key is already assigned; the Bash-path copy binding was not added."
    else
      printf '\n[[mgr.prepend_keymap]]\non = ["c", "b"]\nrun = "plugin copy-bash-path"\ndesc = "Copy Bash path"\n' >> "$pd_yazi_keymap"
    fi
  fi
  if ! grep -Fq '# BEGIN terminal-setup managed whatchanged keymaps' "$pd_yazi_keymap" &&
    ! grep -Fq 'run = "plugin whatchanged' "$pd_yazi_keymap"; then
    if grep -Fq '"<A-g>"' "$pd_yazi_keymap"; then
      log "The Yazi Alt+g key is already assigned; whatchanged bindings were not added."
    else
      cat >> "$pd_yazi_keymap" <<'PD_YAZI_WHATCHANGED_KEYMAPS'

# BEGIN terminal-setup managed whatchanged keymaps
[[mgr.prepend_keymap]]
on = [ "<A-g>", "a" ]
run = "plugin whatchanged"
desc = "Toggle git changes"

[[mgr.prepend_keymap]]
on = [ "<A-g>", "r" ]
run = "plugin whatchanged refresh"
desc = "Refresh git changes"

[[mgr.prepend_keymap]]
on = [ "<A-g>", "v" ]
run = "plugin whatchanged preview"
desc = "Toggle diff / file content"

[[mgr.prepend_keymap]]
on = [ "<A-g>", "s" ]
run = "plugin whatchanged staged"
desc = "Show staged changes"

[[mgr.prepend_keymap]]
on = [ "<A-g>", "w" ]
run = "plugin whatchanged unstaged"
desc = "Show unstaged changes"
# END terminal-setup managed whatchanged keymaps
PD_YAZI_WHATCHANGED_KEYMAPS
    fi
  fi
  pd_yazi_config="$PD_ROOT/config/yazi/yazi.toml"
  if ! grep -Fq 'run = "git"' "$pd_yazi_config"; then
    cat >> "$pd_yazi_config" <<'PD_YAZI_GIT_FETCHERS'

# BEGIN terminal-setup managed git fetchers
[[plugin.prepend_fetchers]]
url = "*"
run = "git"
group = "git"

[[plugin.prepend_fetchers]]
url = "*/"
run = "git"
group = "git"
# END terminal-setup managed git fetchers
PD_YAZI_GIT_FETCHERS
  fi
  if ! grep -Fq '# BEGIN terminal-setup managed whatchanged previewers' "$pd_yazi_config" &&
    ! grep -Fq 'run = "whatchanged"' "$pd_yazi_config"; then
    pd_yazi_previewers_tmp="$(mktemp "${TMPDIR:-/tmp}/terminal-setup-yazi-previewers.XXXXXX")" ||
      die 'Could not create a temporary Yazi previewer config.'
    {
      cat <<'PD_YAZI_WHATCHANGED_PREVIEWERS'
# BEGIN terminal-setup managed whatchanged previewers
[[plugin.prepend_previewers]]
url = "search://*"
run = "whatchanged"

[[plugin.prepend_previewers]]
url = "search://*/"
run = "whatchanged"
# END terminal-setup managed whatchanged previewers
PD_YAZI_WHATCHANGED_PREVIEWERS
      printf '\n'
      cat "$pd_yazi_config"
    } > "$pd_yazi_previewers_tmp" || {
      rm -f -- "$pd_yazi_previewers_tmp"
      die 'Could not prepare the Yazi whatchanged previewers.'
    }
    cat "$pd_yazi_previewers_tmp" > "$pd_yazi_config" || {
      rm -f -- "$pd_yazi_previewers_tmp"
      die 'Could not update the Yazi whatchanged previewers.'
    }
    rm -f -- "$pd_yazi_previewers_tmp"
  fi
  pd_yazi_init="$PD_ROOT/config/yazi/init.lua"
  if ! grep -Fq 'require("git")' "$pd_yazi_init"; then
    cat >> "$pd_yazi_init" <<'PD_YAZI_GIT_INIT'

-- BEGIN terminal-setup managed git plugin
require("git"):setup {
  order = 1500,
}
-- END terminal-setup managed git plugin
PD_YAZI_GIT_INIT
  fi
  if ! grep -Fq 'require("whatchanged")' "$pd_yazi_init" &&
    ! grep -Fq "require('whatchanged')" "$pd_yazi_init"; then
    cat >> "$pd_yazi_init" <<'PD_YAZI_WHATCHANGED_INIT'

-- BEGIN terminal-setup managed whatchanged plugin
require("whatchanged"):setup()
-- END terminal-setup managed whatchanged plugin
PD_YAZI_WHATCHANGED_INIT
  fi
  pd_yazi_graph_worker="$PD_ROOT/bin/rustifiedgit/rsgit-warm-commit-graph.ps1"
  pd_yazi_graph_legacy="$PD_ROOT/bin/rsgit-warm-commit-graph.ps1"
  if [ -e "$pd_yazi_graph_legacy" ] || [ -L "$pd_yazi_graph_legacy" ]; then
    [ ! -L "$pd_yazi_graph_legacy" ] && [ -f "$pd_yazi_graph_legacy" ] ||
      die "Refusing to migrate an unsupported Yazi helper: $pd_yazi_graph_legacy."
    if [ -e "$pd_yazi_graph_worker" ] || [ -L "$pd_yazi_graph_worker" ]; then
      cmp -s "$pd_yazi_graph_legacy" "$pd_yazi_graph_worker" ||
        die "Both legacy and grouped Yazi helpers exist with different contents."
      rm -f -- "$pd_yazi_graph_legacy"
    else
      mkdir -p "$(dirname "$pd_yazi_graph_worker")"
      mv "$pd_yazi_graph_legacy" "$pd_yazi_graph_worker"
    fi
  fi
  if [ ! -e "$pd_yazi_graph_worker" ] && [ ! -L "$pd_yazi_graph_worker" ]; then
    mkdir -p "$(dirname "$pd_yazi_graph_worker")"
    cp "$PD_DIR/templates/yazi/scripts/rsgit-warm-commit-graph.ps1" "$pd_yazi_graph_worker"
  fi
fi
if pd_selected wezterm && [ ! -e "$PD_ROOT/config/wezterm/wezterm.lua" ]; then
  cp "$PD_DIR/wezterm.lua" "$PD_ROOT/config/wezterm/wezterm.lua"
fi
if [ "$PD_OS" = windows ]; then mv "$PD_TEMP/windows-commands.tsv" "$PD_ROOT/state/windows-commands.tsv"; fi
if [ "$PD_ACTIVATE" -eq 1 ]; then pd_register_path; fi
if pd_selected codex; then "$(pd_launcher_path codex)" --version; fi
if [ "$PD_ACTIVATE" -eq 1 ]; then
  log "Ready. Restart existing terminals/apps to inherit $PD_BIN."
else
  log "Ready. Load extra tools in Bash/Zsh with: . \"$PD_ROOT/config/shell/env-extra.sh\""
fi
if [ "$PD_PROFILE" = dt-shell ]; then
  log "Add this to d_t .bashrc when ready: . \"$PD_ROOT/activate-dt.sh\""
fi
if [ "$PD_ONLY_CODEX" -ne 1 ]; then
  for pd_cmd in bash yazi rustifiedgit fzf btop wezterm copilot code; do
    if [ -x "$PD_BIN/$pd_cmd" ]; then log "$pd_cmd -> $PD_BIN/$pd_cmd"; fi
  done
fi
