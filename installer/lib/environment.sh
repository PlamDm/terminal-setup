# Shared Bash helpers for the user-owned playground layout.
_PD_ENVIRONMENT_DIR="$(CDPATH= cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

pd_quote() {
  printf "'"
  printf '%s' "$1" | sed "s/'/'\\\\''/g"
  printf "'"
}

pd_copy_missing_tree() {
  local pd_source="$1" pd_destination="$2" pd_file pd_relative pd_exclude
  shift 2
  [ -d "$pd_source" ] || return 0
  while IFS= read -r -d '' pd_file; do
    pd_relative="${pd_file#"$pd_source"/}"
    for pd_exclude in "$@"; do
      case "$pd_relative" in
        $pd_exclude|$pd_exclude/*) continue 2 ;;
      esac
    done
    [ ! -e "$pd_destination/$pd_relative" ] && [ ! -L "$pd_destination/$pd_relative" ] || continue
    mkdir -p "$(dirname -- "$pd_destination/$pd_relative")"
    cp "$pd_file" "$pd_destination/$pd_relative"
  done < <(find "$pd_source" -type f -print0)
}

pd_seed_scripts() {
  local pd_repository="${PD_DIR:-$_PD_ENVIRONMENT_DIR/..}"
  pd_copy_missing_tree "$pd_repository/../scripts" "$PD_ROOT/scripts" \
    'vscode/compile_commands' 'vscode/zc_*'
}

pd_seed_templates() {
  local pd_repository="${PD_DIR:-$_PD_ENVIRONMENT_DIR/..}" pd_file
  # The original repository configs remain user-editable template sources.
  for pd_file in wezterm/wezterm.lua yazi/yazi.toml yazi/keymap.toml; do
    if [ ! -e "$PD_ROOT/templates/$pd_file" ] && [ ! -L "$PD_ROOT/templates/$pd_file" ]; then
      mkdir -p "$(dirname -- "$PD_ROOT/templates/$pd_file")"
      case "$pd_file" in
        wezterm/*) cp "$pd_repository/wezterm.lua" "$PD_ROOT/templates/$pd_file" ;;
        *) cp "$pd_repository/$pd_file" "$PD_ROOT/templates/$pd_file" ;;
      esac
    fi
  done
  pd_copy_missing_tree "$pd_repository/templates" "$PD_ROOT/templates"
  pd_copy_missing_tree "$PD_ROOT/templates" "$PD_ROOT/config"
}

# POSIX shells cannot discover the filename of a dot-sourced file. They must
# receive an explicit root; Bash and Zsh always discover it from this file.
pd_emit_shell_root() {
  cat <<'EOF'
_pd_playground_source=
if [ -n "${BASH_VERSION:-}" ]; then
  _pd_playground_source="${BASH_SOURCE[0]}"
elif [ -n "${ZSH_VERSION:-}" ]; then
  eval '_pd_playground_source=${(%):-%x}'
elif [ -n "${PD_PLAYGROUND_ROOT:-}" ]; then
  _pd_playground_source="$PD_PLAYGROUND_ROOT/config/shell/env.sh"
else
  printf '%s\n' 'terminal-setup: set PD_PLAYGROUND_ROOT before sourcing in a POSIX shell, or use Bash/Zsh.' >&2
  return 1
fi
EOF
  printf '_pd_playground_levels=%s\n' "$(pd_quote "$1")"
  cat <<'EOF'
if [ -z "${BASH_VERSION:-}${ZSH_VERSION:-}" ]; then _pd_playground_levels=../..; fi
if ! _pd_playground_root="$(CDPATH= cd -P -- "$(dirname -- "$_pd_playground_source")/$_pd_playground_levels" && pwd)"; then
  printf '%s\n' 'terminal-setup: cannot resolve the folder containing this activation file.' >&2
  unset _pd_playground_source _pd_playground_levels _pd_playground_root
  return 1
fi
if [ ! -d "$_pd_playground_root/bin" ] || [ ! -r "$_pd_playground_root/config/shell/env.sh" ]; then
  printf '%s\n' 'terminal-setup: cannot resolve the folder containing this activation file.' >&2
  unset _pd_playground_source _pd_playground_levels _pd_playground_root
  return 1
fi
export PD_PLAYGROUND_ROOT="$_pd_playground_root"
unset _pd_playground_source _pd_playground_levels _pd_playground_root
EOF
}

pd_emit_relocation() {
  cat <<'EOF'
if [ -f "$PD_PLAYGROUND_ROOT/lib/relocate.sh" ]; then
  BASH_ENV= ENV= /bin/bash --noprofile --norc "$PD_PLAYGROUND_ROOT/lib/relocate.sh" "$PD_PLAYGROUND_ROOT" || return 1
fi
EOF
}

pd_path_depth() {
  local pd_depth="${PD_PLAYGROUND_PATH_DEPTH:-1}"
  case "$pd_depth" in
    *[!0-9]*)
      printf '%s\n' 'terminal-setup: PD_PLAYGROUND_PATH_DEPTH must be a non-negative integer.' >&2
      return 1 ;;
  esac
  printf '%s\n' "$pd_depth"
}

pd_managed_path_entries() {
  local pd_depth pd_base pd_found_paths pd_is_windows=0
  case "${PD_OS:-$(uname -s)}" in
    windows|MSYS*|MINGW*|UCRT*|CYGWIN*) pd_is_windows=1 ;;
  esac
  pd_depth="$(pd_path_depth)" || return 1
  printf '%s\n' "$PD_ROOT/bin"
  if [ -d "$PD_ROOT/scripts" ]; then
    printf '%s\n' "$PD_ROOT/scripts"
  fi
  [ "$pd_depth" != 0 ] || return 0
  for pd_base in "$PD_ROOT/scripts" "$PD_ROOT/bin"; do
    [ -d "$pd_base" ] || continue
    if [ "$pd_is_windows" -eq 1 ] && [ "$pd_base" = "$PD_ROOT/bin" ]; then
      pd_found_paths="$(find "$pd_base" -mindepth 1 -maxdepth "$pd_depth" \
        -path '*/__pycache__' -prune -o \( -name code -o -name vs_code \) -prune -o -type d -print)" || return 1
    else
      pd_found_paths="$(find "$pd_base" -mindepth 1 -maxdepth "$pd_depth" \
        -path '*/__pycache__' -prune -o -type d -print)" || return 1
    fi
    [ -n "$pd_found_paths" ] || continue
    printf '%s\n' "$pd_found_paths" | LC_ALL=C sort
  done
}

pd_emit_shell_paths() {
  cat <<'__PD_SHELL_PATHS__'
_pd_playground_path_depth="${PD_PLAYGROUND_PATH_DEPTH:-1}"
case "$_pd_playground_path_depth" in
  *[!0-9]*)
    printf '%s\n' 'terminal-setup: PD_PLAYGROUND_PATH_DEPTH must be a non-negative integer.' >&2
    return 1 ;;
esac
_pd_playground_paths="$PD_PLAYGROUND_ROOT/bin"
_pd_playground_is_msys=0
case "${MSYSTEM:-}" in
  MSYS*|MINGW*|UCRT*) _pd_playground_is_msys=1 ;;
  *)
    case "$(uname -s)" in MSYS*|MINGW*|CYGWIN*) _pd_playground_is_msys=1 ;; esac ;;
esac
if [ -d "$PD_PLAYGROUND_ROOT/scripts" ]; then
  _pd_playground_paths="$_pd_playground_paths:$PD_PLAYGROUND_ROOT/scripts"
fi
if [ "$_pd_playground_path_depth" = 1 ] && [ -n "${BASH_VERSION:-}" ]; then
  _pd_playground_saved_lc_all=${LC_ALL-}
  _pd_playground_lc_all_was_set=${LC_ALL+x}
  _pd_playground_saved_dotglob=0
  shopt -q dotglob && _pd_playground_saved_dotglob=1
  LC_ALL=C
  shopt -s dotglob
  for _pd_playground_path_base in "$PD_PLAYGROUND_ROOT/scripts" "$PD_PLAYGROUND_ROOT/bin"; do
    [ -d "$_pd_playground_path_base" ] || continue
    for _pd_playground_path in "$_pd_playground_path_base"/*; do
      [ -d "$_pd_playground_path" ] && [ ! -L "$_pd_playground_path" ] || continue
      [ "${_pd_playground_path##*/}" != '__pycache__' ] || continue
      if [ "$_pd_playground_is_msys" -eq 1 ] &&
        [ "$_pd_playground_path_base" = "$PD_PLAYGROUND_ROOT/bin" ]; then
        case "${_pd_playground_path##*/}" in code|vs_code) continue ;; esac
      fi
      _pd_playground_paths="$_pd_playground_paths:$_pd_playground_path"
    done
  done
  [ "$_pd_playground_saved_dotglob" -eq 1 ] || shopt -u dotglob
  if [ "$_pd_playground_lc_all_was_set" = x ]; then
    LC_ALL="$_pd_playground_saved_lc_all"
  else
    unset LC_ALL
  fi
  unset _pd_playground_saved_lc_all _pd_playground_lc_all_was_set _pd_playground_saved_dotglob
elif [ "$_pd_playground_path_depth" != 0 ]; then
  for _pd_playground_path_base in "$PD_PLAYGROUND_ROOT/scripts" "$PD_PLAYGROUND_ROOT/bin"; do
    [ -d "$_pd_playground_path_base" ] || continue
    if [ "$_pd_playground_is_msys" -eq 1 ] &&
      [ "$_pd_playground_path_base" = "$PD_PLAYGROUND_ROOT/bin" ]; then
      _pd_playground_found_paths="$(find "$_pd_playground_path_base" -mindepth 1 -maxdepth "$_pd_playground_path_depth" \
        -path '*/__pycache__' -prune -o \( -name code -o -name vs_code \) -prune -o -type d -print)" || {
        printf 'terminal-setup: cannot scan managed PATH directories under %s\n' "$_pd_playground_path_base" >&2
        return 1
      }
    else
      _pd_playground_found_paths="$(find "$_pd_playground_path_base" -mindepth 1 -maxdepth "$_pd_playground_path_depth" \
        -path '*/__pycache__' -prune -o -type d -print)" || {
      printf 'terminal-setup: cannot scan managed PATH directories under %s\n' "$_pd_playground_path_base" >&2
      return 1
      }
    fi
    if [ -n "$_pd_playground_found_paths" ]; then
      _pd_playground_found_paths="$(printf '%s\n' "$_pd_playground_found_paths" | LC_ALL=C sort)" || return 1
      while IFS= read -r _pd_playground_path; do
        [ -n "$_pd_playground_path" ] || continue
        _pd_playground_paths="$_pd_playground_paths:$_pd_playground_path"
      done <<__PD_PATH_DIRECTORIES__
$_pd_playground_found_paths
__PD_PATH_DIRECTORIES__
    fi
  done
fi
if [ "$_pd_playground_path_depth" != 0 ] && [ "$_pd_playground_is_msys" -eq 1 ] &&
    [ -n "${PD_GHS_COMPDB_ROOT:-}" ]; then
  _pd_playground_ghs_compdb="$(cygpath -u "$PD_GHS_COMPDB_ROOT")" || {
    printf '%s\n' 'terminal-setup: cannot resolve PD_GHS_COMPDB_ROOT.' >&2
    return 1
  }
  if [ ! -d "$_pd_playground_ghs_compdb" ]; then
    printf 'terminal-setup: PD_GHS_COMPDB_ROOT is not an existing directory: %s\n' \
      "$PD_GHS_COMPDB_ROOT" >&2
    return 1
  fi
  _pd_playground_paths="$_pd_playground_paths:$_pd_playground_ghs_compdb"
fi
unset _pd_playground_path_depth _pd_playground_path_base _pd_playground_found_paths _pd_playground_path \
  _pd_playground_ghs_compdb
__PD_SHELL_PATHS__
}

pd_emit_shell_path_update() {
  printf 'if [ -n "${BASH_VERSION:-}" ]; then\n  _pd_playground_mode=%s\n' "$(pd_quote "$1")"
  cat <<'__PD_BASH_PATH__'
  eval '
  _pd_playground_path=
  IFS=: read -r -a _pd_playground_managed_entries <<< "$_pd_playground_paths"
  IFS=: read -r -a _pd_playground_existing_entries <<< "${PATH:-}"
  if [ "$_pd_playground_mode" = prepend ]; then
    for _pd_playground_entry in "${_pd_playground_managed_entries[@]}"; do
      [ -n "$_pd_playground_entry" ] || continue
      _pd_playground_path="${_pd_playground_path:+$_pd_playground_path:}$_pd_playground_entry"
    done
  fi
  for _pd_playground_entry in "${_pd_playground_existing_entries[@]}"; do
    [ -n "$_pd_playground_entry" ] || continue
    _pd_playground_is_managed=0
    for _pd_playground_managed_entry in "${_pd_playground_managed_entries[@]}"; do
      if [ "$_pd_playground_entry" = "$_pd_playground_managed_entry" ]; then
        _pd_playground_is_managed=1
        break
      fi
    done
    [ "$_pd_playground_is_managed" -eq 0 ] || continue
    _pd_playground_path="${_pd_playground_path:+$_pd_playground_path:}$_pd_playground_entry"
  done
  if [ "$_pd_playground_mode" = append ]; then
    for _pd_playground_entry in "${_pd_playground_managed_entries[@]}"; do
      [ -n "$_pd_playground_entry" ] || continue
      _pd_playground_path="${_pd_playground_path:+$_pd_playground_path:}$_pd_playground_entry"
    done
  fi
  unset _pd_playground_managed_entries _pd_playground_existing_entries _pd_playground_entry \
    _pd_playground_managed_entry _pd_playground_is_managed _pd_playground_mode
  '
else
__PD_BASH_PATH__
  printf '%s\n' "if ! _pd_playground_path=\"\$(printf '%s\\n' \"\$PATH\" | awk -v pd_paths=\"\$_pd_playground_paths\" -v pd_mode=$(pd_quote "$1") '"
  cat <<'__PD_PATH_AWK__'
function pd_add_path(value) {
  pd_output = pd_output (pd_output == "" ? "" : ":") value
}
BEGIN {
  FS = ":"
  pd_count = split(pd_paths, pd_entries, ":")
  for (pd_i = 1; pd_i <= pd_count; pd_i++) pd_managed[pd_entries[pd_i]] = 1
}
{
  pd_output = ""
  if (pd_mode == "prepend") {
    for (pd_i = 1; pd_i <= pd_count; pd_i++) pd_add_path(pd_entries[pd_i])
  }
  for (pd_i = 1; pd_i <= NF; pd_i++) {
    pd_entry = $(pd_i)
    if (pd_entry != "" && !(pd_entry in pd_managed)) pd_add_path(pd_entry)
  }
  if (pd_mode == "append") {
    for (pd_i = 1; pd_i <= pd_count; pd_i++) pd_add_path(pd_entries[pd_i])
  }
  print pd_output
}')"; then
  printf '%s\n' 'terminal-setup: cannot build the managed PATH.' >&2
  return 1
fi
fi
export PATH="$_pd_playground_path"
unset _pd_playground_paths _pd_playground_path _pd_playground_is_msys
__PD_PATH_AWK__
}

pd_write_environment() {
  local pd_msys2 pd_dt_activation
  pd_path_depth >/dev/null || return 1
  mkdir -p "$PD_ROOT/bin" "$PD_ROOT/scripts" "$PD_ROOT/templates" "$PD_ROOT/config/shell" "$PD_ROOT/config/bash" "$PD_ROOT/config/tmux" \
    "$PD_ROOT/config/rustifiedgit" "$PD_ROOT/config/yazi" "$PD_ROOT/config/btop" \
    "$PD_ROOT/config/fzf" "$PD_ROOT/config/codex" "$PD_ROOT/config/wezterm" \
    "$PD_ROOT/config/path" "$PD_ROOT/state/bash" "$PD_ROOT/config/copilot" \
    "$PD_ROOT/config/vscode" "$PD_ROOT/config/notepad++" \
    "$PD_ROOT/cache/yazi" "$PD_ROOT/cache/copilot" "$PD_ROOT/state/zoxide" \
    "$PD_ROOT/state/tmux" "$PD_ROOT/state/data" "$PD_ROOT/state/home" "$PD_ROOT/state/yazi" "$PD_ROOT/tmp"
  mkdir -p "$PD_ROOT/config/vscode/user-data/User" "$PD_ROOT/config/vscode/extensions" "$PD_ROOT/config/vscode/tmp"
  pd_seed_templates
  pd_seed_scripts
  if [ "${PD_OS:-}" = windows ]; then
    if [ "${PD_PROFILE:-}" != dt-shell ] ||
      [ ! -s "$PD_ROOT/config/path/msys2-root.txt" ]; then
      case "${PD_MSYS2_ROOT%/}" in
        "$PD_ROOT"/*) pd_msys2="${PD_MSYS2_ROOT#"$PD_ROOT"/}" ;;
        *) pd_msys2="$(cygpath -m "$PD_MSYS2_ROOT")" ;;
      esac
      printf '%s\n' "$pd_msys2" > "$PD_ROOT/config/path/msys2-root.txt"
    fi
  fi
  {
    printf '# Managed by terminal-setup; usable by Bash, Zsh and POSIX shells.\n'
    pd_emit_shell_root ../..
    pd_emit_relocation
    pd_emit_shell_paths
    if [ "${PD_OS:-}" = windows ]; then
      cat <<'EOF'
_pd_playground_msys2_file="$PD_PLAYGROUND_ROOT/config/path/msys2-root.txt"
if [ ! -r "$_pd_playground_msys2_file" ]; then
  printf 'terminal-setup: MSYS2 root setting is missing: %s\n' "$_pd_playground_msys2_file" >&2
  return 1
fi
_pd_playground_msys2=
IFS= read -r _pd_playground_msys2 < "$_pd_playground_msys2_file" || [ -n "$_pd_playground_msys2" ] || return 1
case "$_pd_playground_msys2" in
  /*) ;;
  [A-Za-z]:/*|[A-Za-z]:\\*)
    if [ "$_pd_playground_is_msys" -eq 1 ]; then
      _pd_playground_msys2="$(cygpath -u "$_pd_playground_msys2")" || return 1
    fi ;;
  *) _pd_playground_msys2="$PD_PLAYGROUND_ROOT/$_pd_playground_msys2" ;;
esac
export PD_PLAYGROUND_MSYS2_ROOT="$_pd_playground_msys2"
unset _pd_playground_msys2 _pd_playground_msys2_file
EOF
    fi
    pd_emit_shell_path_update prepend
  } > "$PD_ROOT/config/shell/env.sh"
  {
    printf '# Extra tools for an existing Bash/Zsh/POSIX shell; existing commands keep priority.\n'
    pd_emit_shell_root ../..
    pd_emit_relocation
    pd_emit_shell_paths
    pd_emit_shell_path_update append
    cat <<'EOF'
unalias yazi 2>/dev/null || :
unset -f yazi 2>/dev/null || :
yazi() {
  local pd_yazi_cwd_file pd_yazi_native_cwd pd_yazi_status pd_yazi_system pd_yazi_executable
  if [ -z "${PD_PLAYGROUND_ROOT:-}" ]; then
    printf '%s\n' 'terminal-setup: activate the managed tools before using the Yazi shell integration.' >&2
    return 1
  fi
  pd_yazi_cwd_file="$(mktemp "$PD_PLAYGROUND_ROOT/tmp/yazi-cwd.XXXXXX")" || return 1
  pd_yazi_status=0
  pd_yazi_system="$(uname -s)"
  pd_yazi_executable="$PD_PLAYGROUND_ROOT/bin/yazi/yazi"
  if [ -x "$pd_yazi_executable" ]; then
    "$pd_yazi_executable" "$@" --cwd-file "$pd_yazi_cwd_file" || pd_yazi_status=$?
  else
    command yazi "$@" --cwd-file "$pd_yazi_cwd_file" || pd_yazi_status=$?
  fi
  if [ -s "$pd_yazi_cwd_file" ]; then
    IFS= read -r pd_yazi_native_cwd < "$pd_yazi_cwd_file" || :
    pd_yazi_native_cwd=${pd_yazi_native_cwd%$'\r'}
    if [ -n "$pd_yazi_native_cwd" ]; then
      case "$pd_yazi_system" in
        MSYS*|MINGW*)
          pd_yazi_native_cwd="$(cygpath -u "$pd_yazi_native_cwd")" || {
            rm -f -- "$pd_yazi_cwd_file"
            return 1
          } ;;
      esac
    fi
    if [ -n "$pd_yazi_native_cwd" ] && [ -d "$pd_yazi_native_cwd" ]; then
      cd -- "$pd_yazi_native_cwd" || {
        rm -f -- "$pd_yazi_cwd_file"
        return 1
      }
    elif [ -n "$pd_yazi_native_cwd" ]; then
      printf 'terminal-setup: Yazi returned a missing directory: %s\n' "$pd_yazi_native_cwd" >&2
      rm -f -- "$pd_yazi_cwd_file"
      return 1
    fi
  fi
  rm -f -- "$pd_yazi_cwd_file"
  return "$pd_yazi_status"
}
EOF
  } > "$PD_ROOT/config/shell/env-extra.sh"
  {
    printf 'set -gx PD_PLAYGROUND_ROOT (cd (dirname (status filename))/../..; and pwd -P)\n'
    printf 'test -d "$PD_PLAYGROUND_ROOT/bin"; or return 1\n'
    printf 'if test -f "$PD_PLAYGROUND_ROOT/lib/relocate.sh"\n'
    printf '  command env BASH_ENV= ENV= /bin/bash --noprofile --norc "$PD_PLAYGROUND_ROOT/lib/relocate.sh" "$PD_PLAYGROUND_ROOT"; or return 1\n'
    printf 'end\n'
    cat <<'EOF'
begin
  set -l pd_playground_path_depth "$PD_PLAYGROUND_PATH_DEPTH"
  if test -z "$pd_playground_path_depth"
    set pd_playground_path_depth 1
  end
  if not string match -q -r '^[0-9]+$' -- "$pd_playground_path_depth"
    printf '%s\n' 'terminal-setup: PD_PLAYGROUND_PATH_DEPTH must be a non-negative integer.' >&2
    return 1
  end
  set -l pd_playground_paths "$PD_PLAYGROUND_ROOT/bin"
  if test -d "$PD_PLAYGROUND_ROOT/scripts"
    set -a pd_playground_paths "$PD_PLAYGROUND_ROOT/scripts"
  end
  set -l pd_playground_is_msys 0
  set -l pd_playground_system (uname -s)
  if set -q MSYSTEM; and test -n "$MSYSTEM"
    set pd_playground_system "$MSYSTEM"
  end
  if string match -q -r '^(MSYS|MINGW|UCRT|CYGWIN)' -- "$pd_playground_system"
    set pd_playground_is_msys 1
  end
  for pd_playground_base in "$PD_PLAYGROUND_ROOT/scripts" "$PD_PLAYGROUND_ROOT/bin"
    if test -d "$pd_playground_base"
      if test "$pd_playground_is_msys" = 1; and test "$pd_playground_base" = "$PD_PLAYGROUND_ROOT/bin"
        set -l pd_playground_directories (find "$pd_playground_base" -mindepth 1 -maxdepth "$pd_playground_path_depth" -path '*/__pycache__' -prune -o \( -name code -o -name vs_code \) -prune -o -type d -print | sort)
      else
        set -l pd_playground_directories (find "$pd_playground_base" -mindepth 1 -maxdepth "$pd_playground_path_depth" -path '*/__pycache__' -prune -o -type d -print | sort)
      end
      or begin
        printf 'terminal-setup: cannot scan managed PATH directories under %s\n' "$pd_playground_base" >&2
        return 1
      end
      set -a pd_playground_paths $pd_playground_directories
    end
  end
  if test "$pd_playground_is_msys" = 1
    if set -q PD_GHS_COMPDB_ROOT; and test -n "$PD_GHS_COMPDB_ROOT"
      set -l pd_playground_ghs_compdb (cygpath -u "$PD_GHS_COMPDB_ROOT")
      or begin
        printf '%s\n' 'terminal-setup: cannot resolve PD_GHS_COMPDB_ROOT.' >&2
        return 1
      end
      if not test -d "$pd_playground_ghs_compdb"
        printf 'terminal-setup: PD_GHS_COMPDB_ROOT is not an existing directory: %s\n' \
          "$PD_GHS_COMPDB_ROOT" >&2
        return 1
      end
      set -a pd_playground_paths "$pd_playground_ghs_compdb"
    end
  end
  set -e pd_playground_is_msys pd_playground_system
  fish_add_path --move --prepend --path $pd_playground_paths
end
EOF
  } > "$PD_ROOT/config/shell/env.fish"
  sed 's/--prepend/--append/' "$PD_ROOT/config/shell/env.fish" > "$PD_ROOT/config/shell/env-extra.fish"
  cat >> "$PD_ROOT/config/shell/env-extra.fish" <<'EOF'
function yazi
    set -l pd_yazi_cwd_file (mktemp "$PD_PLAYGROUND_ROOT/tmp/yazi-cwd.XXXXXX")
    or return 1
    command yazi $argv --cwd-file "$pd_yazi_cwd_file"
    set -l pd_yazi_status $status
    if test -s "$pd_yazi_cwd_file"
        set -l pd_yazi_selected_cwd (string trim -r -c '\r' < "$pd_yazi_cwd_file")
        if test -n "$pd_yazi_selected_cwd"
            cd -- "$pd_yazi_selected_cwd"
            or begin
                rm -f -- "$pd_yazi_cwd_file"
                return 1
            end
        end
    end
    rm -f -- "$pd_yazi_cwd_file"
    return $pd_yazi_status
end
EOF
  {
    printf '# Extra tools for the current PowerShell session; persistent PATH is untouched.\n& {\n'
    printf '  $env:PD_PLAYGROUND_ROOT = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "../.."))\n'
    printf '  $terminalSetupBin = Join-Path $env:PD_PLAYGROUND_ROOT "bin"\n'
    cat <<'EOF'
  $terminalSetupPathDepthText = if ([string]::IsNullOrWhiteSpace($env:PD_PLAYGROUND_PATH_DEPTH)) { '1' } else { $env:PD_PLAYGROUND_PATH_DEPTH }
  $terminalSetupPathDepth = 0
  if ($terminalSetupPathDepthText -notmatch '^\d+$' -or
      -not [int]::TryParse($terminalSetupPathDepthText, [ref]$terminalSetupPathDepth)) {
    throw 'terminal-setup: PD_PLAYGROUND_PATH_DEPTH must be a non-negative integer.'
  }
  $terminalSetupPaths = [Collections.Generic.List[string]]::new()
  $terminalSetupPaths.Add($terminalSetupBin)
  $terminalSetupSearchRoots = @()
  $terminalSetupScripts = Join-Path $env:PD_PLAYGROUND_ROOT 'scripts'
  if (Test-Path -LiteralPath $terminalSetupScripts -PathType Container) {
    $terminalSetupPaths.Add($terminalSetupScripts)
    $terminalSetupSearchRoots += $terminalSetupScripts
  }
  $terminalSetupSearchRoots += $terminalSetupBin
  foreach ($terminalSetupBase in $terminalSetupSearchRoots) {
    $terminalSetupFrontier = @($terminalSetupBase)
    for ($terminalSetupLevel = 1; $terminalSetupLevel -le $terminalSetupPathDepth; $terminalSetupLevel++) {
      $terminalSetupChildren = @(
        $terminalSetupFrontier |
          ForEach-Object { Get-ChildItem -LiteralPath $_ -Directory -Force } |
          Where-Object {
            $_.Name -ne '__pycache__' -and
                ([IO.Path]::PathSeparator -ne ';' -or $_.Name -notin @('code', 'vs_code')) -and
                -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)
          } |
          Sort-Object -Property FullName
      )
      foreach ($terminalSetupChild in $terminalSetupChildren) {
        $terminalSetupPaths.Add($terminalSetupChild.FullName)
      }
      $terminalSetupFrontier = @($terminalSetupChildren | ForEach-Object { $_.FullName })
    }
  }
  if ([IO.Path]::PathSeparator -eq ';' -and
      -not [string]::IsNullOrWhiteSpace($env:PD_GHS_COMPDB_ROOT)) {
    if (-not [IO.Path]::IsPathRooted($env:PD_GHS_COMPDB_ROOT)) {
      throw 'terminal-setup: PD_GHS_COMPDB_ROOT must be an absolute path.'
    }
    $terminalSetupGhsCompdbRoot = [IO.Path]::GetFullPath($env:PD_GHS_COMPDB_ROOT)
    if (-not (Test-Path -LiteralPath $terminalSetupGhsCompdbRoot -PathType Container)) {
      throw "terminal-setup: PD_GHS_COMPDB_ROOT is not an existing directory: $terminalSetupGhsCompdbRoot"
    }
    $terminalSetupPaths.Add($terminalSetupGhsCompdbRoot)
  }
  $terminalSetupPaths = @($terminalSetupPaths.ToArray())
  $terminalSetupRelocator = Join-Path $env:PD_PLAYGROUND_ROOT "lib/relocate.sh"
  if ([IO.Path]::PathSeparator -eq ':' -and (Test-Path -LiteralPath $terminalSetupRelocator)) {
    & /usr/bin/env BASH_ENV= ENV= /bin/bash --noprofile --norc $terminalSetupRelocator $env:PD_PLAYGROUND_ROOT
    if ($LASTEXITCODE -ne 0) { throw 'terminal-setup: offline package relocation failed.' }
  }
  $terminalSetupSeparator = [IO.Path]::PathSeparator
  $terminalSetupPathComparer = if ($terminalSetupSeparator -eq ';') {
    [StringComparer]::OrdinalIgnoreCase
  } else { [StringComparer]::Ordinal }
  $terminalSetupManagedEntries = [Collections.Generic.HashSet[string]]::new($terminalSetupPathComparer)
  foreach ($terminalSetupPath in $terminalSetupPaths) {
    $terminalSetupEntry = $terminalSetupPath
    if ($terminalSetupSeparator -eq ';') {
      $terminalSetupEntry = $terminalSetupEntry.Replace('/', '\')
    }
    [void]$terminalSetupManagedEntries.Add($terminalSetupEntry.TrimEnd([char[]]'\/'))
  }
  $terminalSetupEntries = @($env:PATH -split [regex]::Escape([string]$terminalSetupSeparator) | Where-Object {
    $terminalSetupEntry = $_
    if ($terminalSetupSeparator -eq ';') {
      $terminalSetupEntry = $terminalSetupEntry.Replace('/', '\')
    }
    $terminalSetupNormalizedEntry = $terminalSetupEntry.TrimEnd([char[]]'\/')
    $_ -and -not $terminalSetupManagedEntries.Contains($terminalSetupNormalizedEntry)
  })
  $env:PATH = (@($terminalSetupEntries) + @($terminalSetupPaths)) -join $terminalSetupSeparator
}
EOF
  cat <<'EOF'
function global:yazi {
    if (-not $env:PD_PLAYGROUND_ROOT) {
        throw 'terminal-setup: activate the managed tools before using the Yazi shell integration.'
    }
    $cwdFile = Join-Path $env:PD_PLAYGROUND_ROOT ('tmp\yazi-cwd-' + [Guid]::NewGuid().ToString('N') + '.txt')
    $previousCwdFile = $env:PD_YAZI_CWD_FILE
    $exitCode = 0
    try {
        $env:PD_YAZI_CWD_FILE = $cwdFile
        & (Join-Path $env:PD_PLAYGROUND_ROOT 'bin\yazi\yazi.cmd') @args
        $exitCode = $LASTEXITCODE
        if (Test-Path -LiteralPath $cwdFile -PathType Leaf) {
            $selectedDirectory = [IO.File]::ReadAllText($cwdFile).Trim()
            if ($selectedDirectory) {
                Set-Location -LiteralPath $selectedDirectory
            }
        }
    } finally {
        if (Test-Path -LiteralPath $cwdFile -PathType Leaf) {
            Remove-Item -LiteralPath $cwdFile -Force
        }
        $env:PD_YAZI_CWD_FILE = $previousCwdFile
    }
    $global:LASTEXITCODE = $exitCode
}
EOF
  } > "$PD_ROOT/config/shell/env-extra.ps1"
  {
    printf '# Source this file to add the tools to an existing shell.\n'
    pd_emit_shell_root .
    printf '. "$PD_PLAYGROUND_ROOT/config/shell/env-extra.sh"\n'
  } > "$PD_ROOT/activate.sh"
  printf '. "$PSScriptRoot/config/shell/env-extra.ps1"\n' > "$PD_ROOT/activate.ps1"
  if [ "${PD_PROFILE:-}" = dt-shell ]; then
    pd_dt_activation="$PD_ROOT/activate-dt.sh"
    if [ -e "$pd_dt_activation" ] || [ -L "$pd_dt_activation" ]; then
      [ -f "$pd_dt_activation" ] && [ ! -L "$pd_dt_activation" ] &&
        grep -Fq '# Managed by terminal-setup.' "$pd_dt_activation" ||
        die "Refusing to overwrite an unmanaged d_t activation script: $pd_dt_activation."
    else
      cat > "$pd_dt_activation" <<'EOF'
# Managed by terminal-setup.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  printf '%s\n' 'Source this file from d_t Bash to activate the selected personal-tools.' >&2
  exit 1
fi
_pd_dt_root="$(CDPATH= cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)" || return 1
if [ ! -r "$_pd_dt_root/config/path/devtools-root.txt" ] ||
  [ ! -r "$_pd_dt_root/config/path/devtools-home.txt" ]; then
  printf '%s\n' 'terminal-setup: d_t paths are missing; rerun the dt-shell profile.' >&2
  unset _pd_dt_root
  return 1
fi
IFS= read -r PD_DEVTOOLS_ROOT < "$_pd_dt_root/config/path/devtools-root.txt" ||
  [ -n "${PD_DEVTOOLS_ROOT:-}" ] || return 1
IFS= read -r PD_DEVTOOLS_HOME < "$_pd_dt_root/config/path/devtools-home.txt" ||
  [ -n "${PD_DEVTOOLS_HOME:-}" ] || return 1
if [ -z "${PD_DEVTOOLS_ROOT:-}" ] || [ -z "${PD_DEVTOOLS_HOME:-}" ]; then
  printf '%s\n' 'terminal-setup: d_t root or home is empty.' >&2
  unset _pd_dt_root
  return 1
fi
export PD_DEVTOOLS_ROOT PD_DEVTOOLS_HOME
export PD_PLAYGROUND_ROOT="$_pd_dt_root"
. "$_pd_dt_root/activate.sh" || return 1
unset _pd_dt_root
EOF
      chmod 644 "$pd_dt_activation"
    fi
  fi
}

pd_codex_packages() {
  local pd_link="$PD_ROOT/config/codex/packages" pd_payload="$PD_ROOT/install/codex/packages"
  mkdir -p "$PD_ROOT/install/codex" "$PD_ROOT/config/codex"
  if [ -L "$pd_link" ]; then
    [ -d "$pd_payload" ] && \
      [ "$(CDPATH= cd -P -- "$pd_link" && pwd)" = "$(CDPATH= cd -P -- "$pd_payload" && pwd)" ] || \
      die "Codex package link points outside its playground installation."
    return
  fi
  if [ -e "$pd_link" ]; then
    [ ! -e "$pd_payload" ] || die "Two Codex package directories exist; refusing to merge them."
    mv "$pd_link" "$pd_payload"
  else
    mkdir -p "$pd_payload"
  fi
  ln -s '../../install/codex/packages' "$pd_link"
}

pd_profile_hook() {
  local pd_file="$1" pd_staging
  mkdir -p "$(dirname "$pd_file")"
  pd_staging="$PD_ROOT/tmp/profile.$$.$RANDOM"
  (umask 077; set -C; : > "$pd_staging") || die "Cannot stage profile hook."
  if [ -f "$pd_file" ]; then
    if grep -Fq '# >>> pd-playground PATH >>>' "$pd_file" && \
       ! grep -Fq '# <<< pd-playground PATH <<<' "$pd_file"; then
      rm -f "$pd_staging"
      die "Incomplete playground hook in $pd_file; repair its end marker."
    fi
    awk '
      $0 == "# >>> pd-playground PATH >>>" { skip = 1; next }
      $0 == "# <<< pd-playground PATH <<<" { skip = 0; next }
      !skip { print }
    ' "$pd_file" > "$pd_staging"
  fi
  {
    printf '# >>> pd-playground PATH >>>\n'
    printf '[ ! -r %s ] || { export PD_PLAYGROUND_ROOT=%s; . %s; }\n' \
      "$(pd_quote "$PD_ROOT/config/shell/env.sh")" \
      "$(pd_quote "$PD_ROOT")" \
      "$(pd_quote "$PD_ROOT/config/shell/env.sh")"
    printf '# <<< pd-playground PATH <<<\n'
  } >> "$pd_staging"
  cat "$pd_staging" > "$pd_file"
  rm -f "$pd_staging"
}

pd_register_path() {
  local pd_file pd_login="$PD_USER_HOME/.bash_profile" pd_fish_dir
  for pd_file in "$PD_USER_HOME/.bash_profile" "$PD_USER_HOME/.bash_login" "$PD_USER_HOME/.profile"; do
    if [ -f "$pd_file" ]; then pd_login="$pd_file"; break; fi
  done
  for pd_file in "$PD_USER_HOME/.bashrc" "$pd_login" "$PD_USER_HOME/.profile" \
      "$PD_USER_HOME/.zshrc" "$PD_USER_HOME/.zprofile"; do
    pd_profile_hook "$pd_file"
  done
  pd_fish_dir="${XDG_CONFIG_HOME:-$PD_USER_HOME/.config}/fish/conf.d"
  mkdir -p "$pd_fish_dir"
  printf 'source "%s"\n' "$PD_ROOT/config/shell/env.fish" \
    > "$pd_fish_dir/pd-playground.fish"
  . "$PD_ROOT/config/shell/env.sh"
  [ "${PD_SKIP_DESKTOP_PATH:-0}" != 1 ] || return 0
  case "$PD_OS" in
    macos) pd_register_macos_gui ;;
    linux) pd_register_linux_gui ;;
    windows) : ;; # The PowerShell bootstrap writes the Windows user PATH.
  esac
}

pd_register_macos_gui() {
  local pd_agent="$PD_USER_HOME/Library/LaunchAgents/local.pd.playground.path.plist"
  local pd_script="$PD_ROOT/config/path/set-gui-path.sh" pd_xml_path pd_uid
  mkdir -p "$(dirname "$pd_agent")"
  {
    printf '#!/bin/sh\n'
    printf 'export PD_PLAYGROUND_ROOT="$(CDPATH= cd -P -- "$(dirname -- "$0")/../.." && pwd)" || exit 1\n'
    printf '. "$PD_PLAYGROUND_ROOT/config/shell/env.sh" || exit 1\n'
    printf '/bin/launchctl setenv PATH "$PATH"\n'
  } > "$pd_script"
  pd_xml_path="$(printf '%s' "$pd_script" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g')"
  cat > "$PD_ROOT/config/path/launch-agent.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>local.pd.playground.path</string>
<key>ProgramArguments</key><array><string>/bin/sh</string><string>$pd_xml_path</string></array>
<key>RunAtLoad</key><true/>
</dict></plist>
EOF
  if [ -e "$pd_agent" ] && [ ! -L "$pd_agent" ]; then
    die "A non-managed LaunchAgent already exists at $pd_agent."
  fi
  ln -sfn "$PD_ROOT/config/path/launch-agent.plist" "$pd_agent"
  pd_uid="$(id -u)"
  if /bin/launchctl print "gui/$pd_uid" >/dev/null 2>&1; then
    /bin/launchctl bootout "gui/$pd_uid/local.pd.playground.path" >/dev/null 2>&1 || true
    /bin/launchctl bootstrap "gui/$pd_uid" "$pd_agent"
    /bin/sh "$pd_script"
  fi
}

pd_register_linux_gui() {
  local pd_environment="${XDG_CONFIG_HOME:-$PD_USER_HOME/.config}/environment.d"
  local pd_path_entries
  mkdir -p "$pd_environment"
  pd_path_entries="$(pd_managed_path_entries)" || die "Cannot compute managed PATH directories."
  pd_path_entries="${pd_path_entries//$'\n'/:}"
  pd_path_entries="${pd_path_entries%:}"
  printf 'PATH=%s:${PATH}\n' "$pd_path_entries" > "$PD_ROOT/config/path/environment.conf"
  if [ -e "$pd_environment/90-pd-playground.conf" ] && \
     [ ! -L "$pd_environment/90-pd-playground.conf" ]; then
    die "A non-managed environment file exists at $pd_environment/90-pd-playground.conf."
  fi
  ln -sfn "$PD_ROOT/config/path/environment.conf" "$pd_environment/90-pd-playground.conf"
  if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
    systemctl --user import-environment PATH
  fi
  if command -v dbus-update-activation-environment >/dev/null 2>&1 && \
     [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
    dbus-update-activation-environment PATH
  fi
}

pd_command_group() {
  local pd_name="$1" pd_layout_name pd_group pd_layout_file="${BASH_SOURCE[0]%/*}/bin-layout.tsv"
  [ -r "$pd_layout_file" ] || die "Command layout is missing: $pd_layout_file."
  while IFS=$'\t' read -r pd_layout_name pd_group; do
    case "$pd_layout_name" in ''|\#*) continue ;; esac
    if [ "$pd_layout_name" = "$pd_name" ]; then
      printf '%s\n' "$pd_group"
      return 0
    fi
  done < "$pd_layout_file"
  die "No tool directory is defined for command '$pd_name'."
}

pd_launcher_path() {
  printf '%s/%s/%s\n' "$PD_ROOT/bin" "$(pd_command_group "$1")" "$1"
}

pd_write_launcher() {
  local pd_name="$1" pd_target="$2" pd_target_base pd_target_relative pd_launcher_relative pd_launcher_root \
    pd_migration_temp pd_group pd_legacy_launcher pd_target_launcher
  pd_group="$(pd_command_group "$pd_name")"
  pd_launcher_relative="$pd_group/$pd_name"
  pd_launcher_root=../..
  case "$pd_target" in
    "$PD_ROOT/install/"*)
      pd_target_base=PD_PLAYGROUND_ROOT
      pd_target_relative="${pd_target#"$PD_ROOT"/}" ;;
    *)
      if [ "${PD_OS:-}" != windows ] || [[ "$pd_target" != "${PD_MSYS2_ROOT%/}/"* ]]; then
        die "Tool outside playground and selected MSYS2: $pd_target."
      fi
      pd_target_base=PD_PLAYGROUND_MSYS2_ROOT
      pd_target_relative="${pd_target#"${PD_MSYS2_ROOT%/}"/}" ;;
  esac
  case "/$pd_target_relative/" in
    */../*) die "Launcher target contains a parent traversal: $pd_target." ;;
  esac
  pd_legacy_launcher="$PD_ROOT/bin/$pd_name"
  pd_target_launcher="$PD_ROOT/bin/$pd_launcher_relative"
  if [ -L "$pd_legacy_launcher" ] ||
     { [ -e "$pd_legacy_launcher" ] && [ ! -f "$pd_legacy_launcher" ] && [ ! -d "$pd_legacy_launcher" ]; }; then
    die "Refusing to migrate an unsupported launcher path: $pd_legacy_launcher."
  fi
  if [ -f "$pd_legacy_launcher" ]; then
    if ! grep -Fq '# Managed playground launcher.' "$pd_legacy_launcher"; then
      die "Refusing to migrate an unmanaged launcher at $pd_legacy_launcher."
    fi
    if [ "$pd_group" = "$pd_name" ]; then
      pd_migration_temp="$PD_ROOT/bin/.launcher-migration-$pd_name-$$"
      [ ! -e "$pd_migration_temp" ] || die "Launcher migration already exists at $pd_migration_temp."
      mv "$pd_legacy_launcher" "$pd_migration_temp" ||
        die "Cannot preserve the existing launcher during migration: $pd_legacy_launcher."
      if ! mkdir -p "$(dirname -- "$pd_target_launcher")"; then
        mv "$pd_migration_temp" "$pd_legacy_launcher" ||
          die "Launcher migration failed; the original is preserved at $pd_migration_temp."
        die "Cannot create the grouped launcher directory for $pd_name."
      fi
      if [ -e "$pd_target_launcher" ] || [ -L "$pd_target_launcher" ]; then
        mv "$pd_migration_temp" "$pd_legacy_launcher" ||
          die "Launcher migration failed; the original is preserved at $pd_migration_temp."
        die "Both flat and grouped launchers exist for $pd_name."
      fi
      mv "$pd_migration_temp" "$pd_target_launcher" ||
        die "Launcher migration failed; the original is preserved at $pd_migration_temp."
    fi
  fi
  if [ -L "$pd_target_launcher" ] ||
     { [ -e "$pd_target_launcher" ] &&
       { [ ! -f "$pd_target_launcher" ] ||
         ! grep -Fq '# Managed playground launcher.' "$pd_target_launcher"; }; }; then
    die "Refusing to overwrite an unmanaged launcher at $pd_target_launcher."
  fi
  mkdir -p "$(dirname -- "$pd_target_launcher")"
  {
    printf '#!/bin/sh\n# Managed playground launcher.\n'
    if [ "${PD_OS:-}" = windows ]; then
      cat <<EOF
case "\${MSYSTEM:-}" in
  MSYS*|MINGW*)
    if [ -n "\${PD_PLAYGROUND_ROOT:-}" ] &&
       [ "\$0" -ef "\$PD_PLAYGROUND_ROOT/bin/$pd_launcher_relative" ]; then
      _pd_environment_ready=1
    fi ;;
esac
EOF
    fi
    printf 'if [ -z "${_pd_environment_ready:-}" ]; then\n'
    printf '  export PD_PLAYGROUND_ROOT="$(CDPATH= cd -P -- "$(dirname -- "$0")/%s" && pwd)" || exit 1\n' \
      "$pd_launcher_root"
    printf '  . "$PD_PLAYGROUND_ROOT/config/shell/env.sh" || exit 1\n'
    printf 'fi\nunset _pd_environment_ready\n'
    printf '_pd_target="${%s%%/}/"%s\n' "$pd_target_base" "$(pd_quote "$pd_target_relative")"
    if [ "$pd_name" != git ]; then
      printf 'export XDG_CONFIG_HOME="$PD_PLAYGROUND_ROOT/config"\n'
      cat <<'EOF'
export XDG_CACHE_HOME="$PD_PLAYGROUND_ROOT/cache"
export XDG_DATA_HOME="$PD_PLAYGROUND_ROOT/state/data"
export XDG_STATE_HOME="$PD_PLAYGROUND_ROOT/state"
export TMPDIR="$PD_PLAYGROUND_ROOT/tmp"
export _ZO_DATA_DIR="$PD_PLAYGROUND_ROOT/state/zoxide"
EOF
    fi
    if [ "${PD_OS:-}" = windows ]; then
      cat <<'EOF'
_pd_msys_system="${MSYSTEM:-}"
if [ -z "$_pd_msys_system" ]; then _pd_msys_system="$(uname -s)"; fi
case "$_pd_msys_system" in
  MSYS*|MINGW*)
    if [ -n "${PD_TERMINAL_SETUP_ROOT:-}" ] &&
       [ "$PD_TERMINAL_SETUP_ROOT" -ef "$PD_PLAYGROUND_ROOT" ]; then
      _pd_playground_root_windows="$PD_TERMINAL_SETUP_ROOT"
    else
      _pd_playground_root_windows="$(cygpath -m "$PD_PLAYGROUND_ROOT")" || exit 1
    fi
    export TEMP="$_pd_playground_root_windows/tmp"
    export TMP="$TEMP"
    export PD_PLAYGROUND_MSYS2_ROOT
    export PATH="$PD_PLAYGROUND_ROOT/bin:${PD_PLAYGROUND_MSYS2_ROOT%/}/ucrt64/bin:${PD_PLAYGROUND_MSYS2_ROOT%/}/usr/bin:$PATH" ;;
  *) export PATH="$PD_PLAYGROUND_ROOT/bin:$PD_PLAYGROUND_ROOT/install/conda/bin:$PATH" ;;
esac
unset _pd_msys_system
EOF
    else
      cat <<'EOF'
case "$(uname -s)" in
  MSYS*|MINGW*)
    export TEMP="$(cygpath -m "$PD_PLAYGROUND_ROOT/tmp")"
    export TMP="$TEMP"
    export PD_PLAYGROUND_MSYS2_ROOT
    export PATH="$PD_PLAYGROUND_ROOT/bin:${PD_PLAYGROUND_MSYS2_ROOT%/}/ucrt64/bin:${PD_PLAYGROUND_MSYS2_ROOT%/}/usr/bin:$PATH" ;;
  *) export PATH="$PD_PLAYGROUND_ROOT/bin:$PD_PLAYGROUND_ROOT/install/conda/bin:$PATH" ;;
esac
EOF
    fi
    case "$pd_name" in
      codex)
        cat <<'EOF'
_pd_codex_home="$PD_PLAYGROUND_ROOT/config/codex"
case "$(uname -s)" in MSYS*|MINGW*) _pd_codex_home="$(cygpath -m "$_pd_codex_home")" ;; esac
EOF
        printf 'exec env CODEX_HOME="$_pd_codex_home" "$_pd_target" "$@"\n' ;;
      rustifiedgit)
        cat <<'EOF'
case "$(uname -s)" in
  MSYS*|MINGW*)
    _pd_devtools_root="${PD_DEVTOOLS_ROOT:-}"
    if [ -z "$_pd_devtools_root" ] && [ -r "$PD_PLAYGROUND_ROOT/config/path/devtools-root.txt" ]; then
      IFS= read -r _pd_devtools_root < "$PD_PLAYGROUND_ROOT/config/path/devtools-root.txt"
    fi
    if [ -n "$_pd_devtools_root" ]; then
      if ! _pd_devtools_root="$(cygpath -u "$_pd_devtools_root")"; then
        printf '%s\n' 'terminal-setup: cannot resolve the configured d_t root for RustifiedGit.' >&2
        exit 1
      fi
      _pd_native_git_bin="$_pd_devtools_root/bin/PortableGit/cmd"
      if [ -x "$_pd_native_git_bin/git.exe" ]; then
        PATH="$_pd_native_git_bin:$PATH"
        export PATH
      fi
    fi
    _pd_devtools_home="${PD_DEVTOOLS_HOME:-}"
    if [ -z "$_pd_devtools_home" ] && [ -r "$PD_PLAYGROUND_ROOT/config/path/devtools-home.txt" ]; then
      IFS= read -r _pd_devtools_home < "$PD_PLAYGROUND_ROOT/config/path/devtools-home.txt"
    fi
    if [ -z "$_pd_devtools_home" ]; then
      printf '%s\n' 'terminal-setup: configured d_t home is unavailable for RustifiedGit.' >&2
      exit 1
    fi
    if ! _pd_devtools_home="$(cygpath -u "$_pd_devtools_home")"; then
      printf '%s\n' 'terminal-setup: cannot resolve the configured d_t home for RustifiedGit.' >&2
      exit 1
    fi
    if [ ! -r "$_pd_devtools_home/.gitconfig" ]; then
      printf 'terminal-setup: Git config is missing from the configured d_t home: %s\n' \
        "$_pd_devtools_home/.gitconfig" >&2
      exit 1
    fi
    if ! _pd_home_native="$(cygpath -m "$_pd_devtools_home")"; then
      printf '%s\n' 'terminal-setup: cannot resolve the configured d_t home for RustifiedGit.' >&2
      exit 1
    fi
    if ! _pd_git_config_global="$(cygpath -m "$_pd_devtools_home/.gitconfig")"; then
      printf '%s\n' 'terminal-setup: cannot resolve the d_t Git config for RustifiedGit.' >&2
      exit 1
    fi
    export HOME="$_pd_home_native"
    export GIT_CONFIG_GLOBAL="$_pd_git_config_global"
    unset _pd_devtools_root _pd_native_git_bin _pd_devtools_home _pd_home_native _pd_git_config_global
    ;;
esac
EOF
        printf 'exec "$_pd_target" --use-config-dir "$PD_PLAYGROUND_ROOT/config/rustifiedgit" "$@"\n' ;;
      tmux) printf 'exec "$_pd_target" -S "$PD_PLAYGROUND_ROOT/state/tmux/socket" -f "$PD_PLAYGROUND_ROOT/config/tmux/tmux.conf" "$@"\n' ;;
      copilot)
        if [ "${PD_OS:-}" = windows ] && [ -n "${PD_PWSH:-}" ]; then
          case "$PD_PWSH" in
            "$PD_ROOT/install/"*)
              printf 'export PATH="$PD_PLAYGROUND_ROOT/"%s:"$PATH"\n' \
                "$(pd_quote "$(dirname -- "${PD_PWSH#"$PD_ROOT"/}")")" ;;
            *) die "PowerShell dependency outside playground: $PD_PWSH." ;;
          esac
        fi
        cat <<'EOF'
export COPILOT_HOME="$PD_PLAYGROUND_ROOT/config/copilot"
export COPILOT_CACHE_HOME="$PD_PLAYGROUND_ROOT/cache/copilot"
export COPILOT_AUTO_UPDATE=false
if [ -n "${_pd_playground_root_windows:-}" ]; then
  export COPILOT_HOME="$_pd_playground_root_windows/config/copilot"
  export COPILOT_CACHE_HOME="$_pd_playground_root_windows/cache/copilot"
else
  case "$(uname -s)" in MSYS*|MINGW*)
    COPILOT_HOME="$(cygpath -m "$COPILOT_HOME")"
    COPILOT_CACHE_HOME="$(cygpath -m "$COPILOT_CACHE_HOME")"
    export COPILOT_HOME COPILOT_CACHE_HOME ;;
  esac
fi
EOF
        printf 'exec "$_pd_target" "$@"\n' ;;
      code)
        if [ "${PD_OS:-}" = windows ]; then
          printf 'exec "$_pd_target" "$@"\n'
        else
          printf 'export VSCODE_PORTABLE="$PD_PLAYGROUND_ROOT/config/vscode"\n'
          printf 'exec "$_pd_target" --user-data-dir "$PD_PLAYGROUND_ROOT/config/vscode/user-data" --extensions-dir "$PD_PLAYGROUND_ROOT/config/vscode/extensions" "$@"\n'
        fi ;;
      notepad++) printf 'exec "$_pd_target" -multiInst -settingsDir="$(cygpath -m "$PD_PLAYGROUND_ROOT/config/notepad++")" "$@"\n' ;;
      wezterm)
        printf 'export HOME="$PD_PLAYGROUND_ROOT/state/home"\n'
        printf 'export XDG_RUNTIME_DIR="$PD_PLAYGROUND_ROOT/tmp"\n'
        printf 'exec "$_pd_target" --config-file "$PD_PLAYGROUND_ROOT/config/wezterm/wezterm.lua" "$@"\n' ;;
      bash)
        printf 'export BASH_ENV="$PD_PLAYGROUND_ROOT/config/bash/bashrc"\n'
        printf 'exec "$_pd_target" --rcfile "$PD_PLAYGROUND_ROOT/config/bash/bashrc" "$@"\n' ;;
      yazi|ya)
        cat <<'EOF'
_pd_yazi_config_home="$PD_PLAYGROUND_ROOT/config/yazi"
_pd_yazi_config_home_file="$PD_PLAYGROUND_ROOT/config/path/yazi-config-home.txt"
if [ -r "$_pd_yazi_config_home_file" ]; then
  IFS= read -r _pd_yazi_config_home < "$_pd_yazi_config_home_file" || exit 1
  case "$_pd_yazi_config_home" in
    [A-Za-z]:\\*|[A-Za-z]:/*)
      case "$(uname -s)" in
        MSYS*|MINGW*) _pd_yazi_config_home="$(cygpath -u "$_pd_yazi_config_home")" || exit 1 ;;
      esac ;;
  esac
fi
if [ ! -f "$_pd_yazi_config_home/yazi.toml" ]; then
  _pd_yazi_config_home="$PD_PLAYGROUND_ROOT/config/yazi"
fi
export YAZI_CONFIG_HOME="$_pd_yazi_config_home"
export YAZI_CACHE_HOME="$PD_PLAYGROUND_ROOT/cache/yazi"
export YAZI_STATE_HOME="$PD_PLAYGROUND_ROOT/state/yazi"
export XDG_RUNTIME_DIR="$PD_PLAYGROUND_ROOT/tmp"
case "$(uname -s)" in
  MSYS*|MINGW*)
    YAZI_CONFIG_HOME="$(cygpath -m "$YAZI_CONFIG_HOME")"
    YAZI_CACHE_HOME="$(cygpath -m "$YAZI_CACHE_HOME")"
    YAZI_STATE_HOME="$(cygpath -m "$YAZI_STATE_HOME")"
    XDG_RUNTIME_DIR="$(cygpath -m "$XDG_RUNTIME_DIR")"
    export YAZI_CONFIG_HOME
    unset YAZI_FILE_ONE
    if [ -x "${PD_PLAYGROUND_MSYS2_ROOT%/}/usr/bin/file.exe" ]; then
      export YAZI_FILE_ONE="$(cygpath -m "${PD_PLAYGROUND_MSYS2_ROOT%/}/usr/bin/file.exe")"
    fi ;;
esac
unset _pd_yazi_config_home _pd_yazi_config_home_file
EOF
        printf 'exec "$_pd_target" "$@"\n' ;;
      *) printf 'exec "$_pd_target" "$@"\n' ;;
    esac
  } > "$pd_target_launcher"
  chmod 755 "$pd_target_launcher"
  if [ "$pd_group" != "$pd_name" ] && [ -f "$pd_legacy_launcher" ]; then
    rm -f -- "$pd_legacy_launcher"
  fi
}
