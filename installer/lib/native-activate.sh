#!/usr/bin/env bash
# Managed by terminal-setup native-only activation.

if [ -z "${BASH_VERSION:-}" ]; then
  printf '%s\n' 'terminal-setup: source activate-native.sh from Bash.' >&2
  return 1 2>/dev/null || exit 1
fi
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  printf '%s\n' 'terminal-setup: source this file; do not execute it.' >&2
  exit 1
fi

_pd_native_source="${BASH_SOURCE[0]}"
case "$_pd_native_source" in
  [A-Za-z]:*)
    if ! command -v cygpath >/dev/null 2>&1; then
      printf '%s\n' 'terminal-setup: cygpath is required to resolve the Windows activation path.' >&2
      return 1
    fi
    _pd_native_source="$(cygpath -u "$_pd_native_source")" || return 1 ;;
esac
if ! PD_PLAYGROUND_ROOT="$(CDPATH= cd -P -- "$(dirname -- "$_pd_native_source")" && pwd)"; then
  printf '%s\n' 'terminal-setup: cannot resolve the native tools folder.' >&2
  return 1
fi
export PD_PLAYGROUND_ROOT
unset _pd_native_source

_pd_native_manifest="$PD_PLAYGROUND_ROOT/state/native-commands.tsv"
if [ ! -r "$_pd_native_manifest" ]; then
  printf 'terminal-setup: native command manifest is missing: %s\n' "$_pd_native_manifest" >&2
  unset _pd_native_manifest
  return 1
fi

_pd_native_command_path() {
  local _pd_wanted="$1" _pd_name _pd_target
  case "$_pd_wanted" in bash|git|tmux) return 1 ;; esac
  while IFS=$'\t' read -r _pd_name _pd_target; do
    _pd_name="${_pd_name%$'\r'}"
    _pd_target="${_pd_target%$'\r'}"
    [ "$_pd_name" = "$_pd_wanted" ] || continue
    case "$_pd_target" in
      [A-Za-z]:*)
        command -v cygpath >/dev/null 2>&1 || return 1
        cygpath -u "$_pd_target" ;;
      /*) printf '%s\n' "$_pd_target" ;;
      *) printf '%s/%s\n' "$PD_PLAYGROUND_ROOT" "${_pd_target//\\//}" ;;
    esac
    return 0
  done < "$_pd_native_manifest"
  printf 'terminal-setup: native command is not selected: %s\n' "$_pd_wanted" >&2
  return 1
}

_pd_native_prepend_path() {
  case ":${PATH-}:" in
    *":$1:"*) ;;
    *) PATH="$1${PATH:+:$PATH}" ;;
  esac
}

_pd_native_prepend_path "$PD_PLAYGROUND_ROOT/bin"
while IFS=$'\t' read -r _pd_native_name _pd_native_target; do
  _pd_native_name="${_pd_native_name%$'\r'}"
  _pd_native_target="${_pd_native_target%$'\r'}"
  [ -n "$_pd_native_name" ] && [ -n "$_pd_native_target" ] || continue
  case "$_pd_native_name" in bash|git|tmux) continue ;; esac
  case "$_pd_native_target" in
    [A-Za-z]:*)
      command -v cygpath >/dev/null 2>&1 || {
        printf '%s\n' 'terminal-setup: cygpath is required to activate Windows tools.' >&2
        return 1
      }
      _pd_native_path="$(cygpath -u "$_pd_native_target")" || return 1 ;;
    /*) _pd_native_path="$_pd_native_target" ;;
    *) _pd_native_path="$PD_PLAYGROUND_ROOT/${_pd_native_target//\\//}" ;;
  esac
  if [ ! -f "$_pd_native_path" ]; then
    printf 'terminal-setup: selected native executable is missing: %s\n' "$_pd_native_path" >&2
    return 1
  fi
  _pd_native_prepend_path "$(dirname -- "$_pd_native_path")"
done < "$_pd_native_manifest"
_pd_native_layout="$PD_PLAYGROUND_ROOT/state/bin-layout.tsv"
if [ ! -r "$_pd_native_layout" ]; then
  printf 'terminal-setup: native command layout is missing: %s\n' "$_pd_native_layout" >&2
  return 1
fi
while IFS=$'\t' read -r _pd_native_name _pd_native_group; do
  _pd_native_name="${_pd_native_name%$'\r'}"
  _pd_native_group="${_pd_native_group%$'\r'}"
  case "$_pd_native_name" in ''|\#*|bash|git|tmux|code|vs_code) continue ;; esac
  if _pd_native_command_path "$_pd_native_name" >/dev/null 2>&1; then
    _pd_native_prepend_path "$PD_PLAYGROUND_ROOT/bin/$_pd_native_group"
  fi
done < "$_pd_native_layout"
export PATH
unset _pd_native_layout _pd_native_name _pd_native_target _pd_native_path _pd_native_group

_pd_native_windows_root() {
  case "$(uname -s)" in
    MSYS*|MINGW*|CYGWIN*)
      command -v cygpath >/dev/null 2>&1 || {
        printf '%s\n' 'terminal-setup: cygpath is required to configure native Windows tools.' >&2
        return 1
      }
      cygpath -m "$PD_PLAYGROUND_ROOT" ;;
    *) printf '%s\n' "$PD_PLAYGROUND_ROOT" ;;
  esac
}

if _pd_native_command_path yazi >/dev/null 2>&1; then
  yazi() {
    local _pd_native_exe _pd_native_root _pd_cwd_file _pd_status _pd_new_cwd
    _pd_native_exe="$(_pd_native_command_path yazi)" || return 1
    _pd_native_root="$(_pd_native_windows_root)" || return 1
    mkdir -p "$PD_PLAYGROUND_ROOT/tmp" || return 1
    _pd_cwd_file="$(mktemp "$PD_PLAYGROUND_ROOT/tmp/yazi-cwd.XXXXXX")" || return 1
    _pd_status=0
    YAZI_CONFIG_HOME="$_pd_native_root/config/yazi" \
      YAZI_CACHE_HOME="$_pd_native_root/cache/yazi" \
      YAZI_STATE_HOME="$_pd_native_root/state/yazi" \
      XDG_RUNTIME_DIR="$_pd_native_root/tmp" \
      "$_pd_native_exe" "$@" --cwd-file "$_pd_cwd_file" || _pd_status=$?
    if [ -s "$_pd_cwd_file" ]; then
      IFS= read -r _pd_new_cwd < "$_pd_cwd_file" || _pd_new_cwd=
      _pd_new_cwd=${_pd_new_cwd%$'\r'}
      case "$_pd_new_cwd" in
        [A-Za-z]:*)
          _pd_new_cwd="$(cygpath -u "$_pd_new_cwd")" || {
            printf 'terminal-setup: cannot convert Yazi directory: %s\n' "$_pd_new_cwd" >&2
            rm -f -- "$_pd_cwd_file"
            return 1
          } ;;
      esac
      [ -z "$_pd_new_cwd" ] || cd -- "$_pd_new_cwd" || _pd_status=$?
    fi
    rm -f -- "$_pd_cwd_file"
    return "$_pd_status"
  }
fi

if _pd_native_command_path ya >/dev/null 2>&1; then
  ya() {
    local _pd_native_exe _pd_native_root
    _pd_native_exe="$(_pd_native_command_path ya)" || return 1
    _pd_native_root="$(_pd_native_windows_root)" || return 1
    YAZI_CONFIG_HOME="$_pd_native_root/config/yazi" \
      YAZI_CACHE_HOME="$_pd_native_root/cache/yazi" \
      YAZI_STATE_HOME="$_pd_native_root/state/yazi" \
      XDG_RUNTIME_DIR="$_pd_native_root/tmp" \
      "$_pd_native_exe" "$@"
  }
fi

if _pd_native_command_path rustifiedgit >/dev/null 2>&1; then
  rustifiedgit() {
    local _pd_native_exe
    _pd_native_exe="$(_pd_native_command_path rustifiedgit)" || return 1
    "$_pd_native_exe" --use-config-dir "$PD_PLAYGROUND_ROOT/config/rustifiedgit" "$@"
  }
fi

if _pd_native_command_path wezterm >/dev/null 2>&1; then
  wezterm() {
    local _pd_native_exe
    _pd_native_exe="$(_pd_native_command_path wezterm)" || return 1
    PD_NO_PRIVATE_MSYS2=1 "$_pd_native_exe" \
      --config-file "$PD_PLAYGROUND_ROOT/config/wezterm/wezterm-native.lua" "$@"
  }
fi

if { _pd_native_command_path yazi >/dev/null 2>&1 ||
     _pd_native_command_path rustifiedgit >/dev/null 2>&1; } &&
   ! command -v git >/dev/null 2>&1; then
  printf '%s\n' 'terminal-setup: Git is not on this terminal PATH; Yazi Git status and RustifiedGit require external Git.' >&2
fi

unset -f _pd_native_prepend_path
