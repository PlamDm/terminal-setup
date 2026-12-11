# Build RustifiedGit with an isolated toolchain and persistent dependency caches.
PD_REPO="${PD_REPO:-https://github.com/PlamDm/RustifiedGit.git}"

pd_native_path() {
  if [ "$PD_OS" = windows ]; then cygpath -m "$1"; else printf '%s\n' "$1"; fi
}

pd_install_rust() {
  if [ "$PD_OS" = windows ]; then
    PD_CARGO="${PD_MSYS2_ROOT%/}/ucrt64/bin/cargo.exe"
    PD_RUSTC="${PD_MSYS2_ROOT%/}/ucrt64/bin/rustc.exe"
    if { [ ! -x "$PD_CARGO" ] || [ ! -x "$PD_RUSTC" ]; } && [ "${PD_OFFLINE:-0}" = 1 ]; then
      die "Offline setup requires Cargo and rustc in the selected MSYS2 runtime."
    fi
  else
    PD_CARGO="$PD_INSTALL/rust/bin/cargo"
    PD_RUSTC="$PD_INSTALL/rust/bin/rustc"
    if [ ! -x "$PD_CARGO" ] || [ ! -x "$PD_RUSTC" ]; then
      [ "${PD_OFFLINE:-0}" != 1 ] ||
        die "Offline setup requires the managed Rust toolchain under $PD_INSTALL."
      log "Installing the Rust toolchain inside playground."
      fetch https://sh.rustup.rs "$PD_TEMP/rustup-init.sh"
      env -u RUSTUP_TOOLCHAIN CARGO_HOME="$PD_INSTALL/rust" RUSTUP_HOME="$PD_INSTALL/rustup" \
        sh "$PD_TEMP/rustup-init.sh" -y --no-modify-path --profile minimal --default-toolchain 1.99.1
    fi
  fi
  [ -x "$PD_CARGO" ] && [ -x "$PD_RUSTC" ] || die "Rust compiler or Cargo is missing from $PD_INSTALL."
}

pd_prepare_rustifiedgit_checkout() {
  local pd_source="$PD_ROOT/src/RustifiedGit" pd_git="${PD_TOOL_BIN:-}/git"
  local pd_prefix pd_origin pd_commit
  if [ "${PD_OFFLINE:-0}" = 1 ] && [ ! -e "$pd_source" ] && [ ! -L "$pd_source" ]; then
    die "Offline RustifiedGit installation requires an existing clone at $pd_source."
  fi
  if [ "$PD_OS" = windows ] || [ ! -x "$pd_git" ]; then pd_git="$(command -v git || true)"; fi
  [ -n "$pd_git" ] && [ -x "$pd_git" ] ||
    die "Git is required to clone and build RustifiedGit but is not available in the selected tool environment."
  [ ! -L "$PD_ROOT/src" ] || die "RustifiedGit source parent is a symlink: $PD_ROOT/src."
  if [ ! -e "$pd_source" ] && [ ! -L "$pd_source" ]; then
    mkdir -p "$PD_ROOT/src"
    log "Cloning RustifiedGit into $pd_source."
    if ! "$pd_git" clone -- "$PD_REPO" "$pd_source"; then
      die "RustifiedGit clone failed. Inspect or remove the incomplete checkout at $pd_source before retrying."
    fi
  fi
  [ -d "$pd_source" ] && [ ! -L "$pd_source" ] ||
    die "RustifiedGit source path exists but is not a regular clone: $pd_source."
  pd_prefix="$("$pd_git" -C "$pd_source" rev-parse --show-prefix 2>/dev/null)" ||
    die "RustifiedGit source path is not a Git checkout: $pd_source."
  [ -z "$pd_prefix" ] ||
    die "RustifiedGit source path contains another repository rather than its own clone: $pd_source."
  pd_origin="$("$pd_git" -C "$pd_source" config --get-all remote.origin.url 2>/dev/null)" ||
    die "RustifiedGit clone has no origin remote: $pd_source."
  [ "$pd_origin" = "$PD_REPO" ] ||
    die "RustifiedGit clone origin does not match $PD_REPO; refusing to alter the existing checkout."
  if [ "${PD_OFFLINE:-0}" = 1 ]; then
    pd_commit="$("$pd_git" -C "$pd_source" rev-parse --verify refs/remotes/origin/main 2>/dev/null)" ||
      die "Offline RustifiedGit installation requires a cached origin/main ref in $pd_source."
    log "Using cached RustifiedGit origin/main $pd_commit; the remote branch cannot be refreshed offline."
  else
    if ! "$pd_git" -C "$pd_source" fetch --depth 1 origin \
        +refs/heads/main:refs/remotes/origin/main; then
      die "Could not update RustifiedGit origin/main in $pd_source."
    fi
    pd_commit="$("$pd_git" -C "$pd_source" rev-parse --verify refs/remotes/origin/main)" ||
      die "RustifiedGit origin/main did not resolve to a commit."
  fi
  PD_RUSTIFIEDGIT_CHECKOUT="$pd_source"
  PD_RUSTIFIEDGIT_GIT="$pd_git"
  PD_RUSTIFIEDGIT_COMMIT="$pd_commit"
}

pd_install_rustifiedgit_dev() {
  local pd_source="$PD_ROOT/src/RustifiedGit"
  if [ "${PD_OFFLINE:-0}" = 1 ] && [ ! -e "$pd_source" ] && [ ! -L "$pd_source" ]; then
    die "Offline RustifiedGit development requires an existing clone at $pd_source."
  fi
  pd_prepare_rustifiedgit_checkout
  pd_source="$PD_RUSTIFIEDGIT_CHECKOUT"
  mkdir -p "$PD_ROOT/cache/cargo" "$PD_ROOT/cache/rustifiedgit-target"
  pd_install_rust
  if [ ! -e "$PD_ROOT/activate-rustifiedgit.sh" ] && [ ! -L "$PD_ROOT/activate-rustifiedgit.sh" ]; then
    cat > "$PD_ROOT/activate-rustifiedgit.sh" <<'EOF'
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  printf '%s\n' 'Source this file to enter the RustifiedGit development environment.' >&2
  exit 1
fi
_pd_rustifiedgit_root="$(CDPATH= cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)" || return 1
export PD_PLAYGROUND_ROOT="$_pd_rustifiedgit_root"
. "$_pd_rustifiedgit_root/config/shell/env.sh" || return 1
export CARGO_HOME="$_pd_rustifiedgit_root/cache/cargo"
export CARGO_TARGET_DIR="$_pd_rustifiedgit_root/cache/rustifiedgit-target"
case "$(uname -s)" in
  MSYS*|MINGW*|CYGWIN*)
    export CARGO_HOME="$(cygpath -m "$CARGO_HOME")"
    export CARGO_TARGET_DIR="$(cygpath -m "$CARGO_TARGET_DIR")"
    export RUSTUP_HOME="$(cygpath -m "$_pd_rustifiedgit_root/install/rustup")"
    export PATH="$PD_PLAYGROUND_MSYS2_ROOT/ucrt64/bin:$PD_PLAYGROUND_MSYS2_ROOT/usr/bin:$PATH" ;;
  *)
    export RUSTUP_HOME="$_pd_rustifiedgit_root/install/rustup"
    export PATH="$_pd_rustifiedgit_root/install/rust/bin:$_pd_rustifiedgit_root/install/conda/bin:$PATH" ;;
esac
cd "$_pd_rustifiedgit_root/src/RustifiedGit" || return 1
unset _pd_rustifiedgit_root
EOF
    chmod 644 "$PD_ROOT/activate-rustifiedgit.sh"
  fi
  if [ "$PD_OS" = windows ] &&
      [ ! -e "$PD_ROOT/activate-rustifiedgit.ps1" ] && [ ! -L "$PD_ROOT/activate-rustifiedgit.ps1" ]; then
    cat > "$PD_ROOT/activate-rustifiedgit.ps1" <<'EOF'
$ErrorActionPreference = 'Stop'
$playgroundRoot = [IO.Path]::GetFullPath($PSScriptRoot)
$sourceRoot = Join-Path $playgroundRoot 'src\RustifiedGit'
if (-not (Test-Path -LiteralPath (Join-Path $sourceRoot '.git'))) {
    throw "RustifiedGit clone is missing under $sourceRoot."
}
$msys2Root = (Get-Content -LiteralPath (Join-Path $playgroundRoot 'config\path\msys2-root.txt') -Raw).Trim()
if (-not [IO.Path]::IsPathRooted($msys2Root)) {
    $msys2Root = Join-Path $playgroundRoot $msys2Root
}
$msys2Root = [IO.Path]::GetFullPath($msys2Root)
$env:PD_PLAYGROUND_ROOT = $playgroundRoot
$managedPaths = @((Join-Path $playgroundRoot 'bin'), (Join-Path $msys2Root 'ucrt64\bin'), (Join-Path $msys2Root 'usr\bin'))
$managedPaths += @($env:Path -split ';' | Where-Object {
    $_ -and $_.TrimEnd('\') -notin @($managedPaths | ForEach-Object { $_.TrimEnd('\') })
})
$env:Path = $managedPaths -join ';'
$env:CARGO_HOME = Join-Path $playgroundRoot 'cache\cargo'
$env:CARGO_TARGET_DIR = Join-Path $playgroundRoot 'cache\rustifiedgit-target'
$env:RUSTUP_HOME = Join-Path $playgroundRoot 'install\rustup'
Set-Location -LiteralPath $sourceRoot
EOF
  fi
  log "RustifiedGit development checkout and managed toolchain are ready."
  if [ "$PD_OS" = windows ]; then
    log "Activate from any directory with: . \"$PD_ROOT/activate-rustifiedgit.sh\" or . \"$PD_ROOT/activate-rustifiedgit.ps1\""
  else
    log "Activate from any directory with: . \"$PD_ROOT/activate-rustifiedgit.sh\""
  fi
}

pd_require_readonly_msys2_build_tools() {
  local pd_feature="$1" pd_missing=()
  [ -x "${PD_MSYS2_ROOT%/}/ucrt64/bin/cargo.exe" ] || pd_missing+=(cargo)
  [ -x "${PD_MSYS2_ROOT%/}/ucrt64/bin/rustc.exe" ] || pd_missing+=(rustc)
  command -v git >/dev/null 2>&1 || pd_missing+=(git)
  if [ "${#pd_missing[@]}" -ne 0 ]; then
    log "Skipping $pd_feature; read-only MSYS2 lacks build prerequisites: ${pd_missing[*]}."
    return 1
  fi
}

pd_rustifiedgit_cached() {
  [ -x "$PD_INSTALL/rustifiedgit/bin/rustifiedgit$pd_suffix" ] && \
    [ -f "$PD_ROOT/state/rustifiedgit.commit" ] && \
    [ "$(cat "$PD_ROOT/state/rustifiedgit.commit")" = "$1" ]
}

install_rustifiedgit() {
  local pd_source pd_git pd_commit pd_suffix="" pd_target pd_staged pd_build_source
  local -a pd_cargo_command
  [ "$PD_OS" != windows ] || pd_suffix=".exe"
  if [ "$PD_OS" = windows ] && [ -n "${PD_RUSTIFIEDGIT:-}" ]; then
    [ -x "$PD_RUSTIFIEDGIT" ] || die "The pinned RustifiedGit executable is missing: $PD_RUSTIFIEDGIT."
    log "Using pinned RustifiedGit release."
    "$PD_RUSTIFIEDGIT" --version || die "The pinned RustifiedGit executable failed its version check."
    return 0
  fi
  mkdir -p "$PD_INSTALL/rustifiedgit/bin" "$PD_ROOT/cache/cargo" "$PD_ROOT/cache/rustifiedgit-target"
  if [ "${PD_OS:-}" = windows ] && [ "${PD_MSYS2_READ_ONLY:-0}" = 1 ] &&
      ! pd_require_readonly_msys2_build_tools RustifiedGit; then
    return 0
  fi
  pd_prepare_rustifiedgit_checkout
  pd_source="$PD_RUSTIFIEDGIT_CHECKOUT"
  pd_git="$PD_RUSTIFIEDGIT_GIT"
  pd_commit="$PD_RUSTIFIEDGIT_COMMIT"
  if pd_rustifiedgit_cached "$pd_commit"; then
    log "Latest RustifiedGit main is already installed ($pd_commit)."
    return
  fi
  pd_install_rust
  pd_build_source="$PD_TEMP/rustifiedgit-$pd_commit-$$"
  [ ! -e "$pd_build_source" ] && [ ! -L "$pd_build_source" ] ||
    die "RustifiedGit build staging path already exists: $pd_build_source."
  mkdir -p "$pd_build_source"
  if ! "$pd_git" -C "$pd_source" archive --format=tar "$pd_commit" |
      tar -xf - -C "$pd_build_source"; then
    rm -rf -- "$pd_build_source"
    die "Could not prepare RustifiedGit main $pd_commit for a clean build."
  fi
  log "Building RustifiedGit at $pd_commit."
  pd_target="$PD_ROOT/cache/rustifiedgit-target"
  pd_cargo_command=("$PD_CARGO" build --release --locked --target-dir "$pd_target")
  if [ "${PD_OFFLINE:-0}" = 1 ]; then pd_cargo_command+=(--offline); fi
  if ! (
    cd "$pd_build_source"
    env -u RUSTUP_TOOLCHAIN -u RUSTC_WRAPPER -u RUSTC_WORKSPACE_WRAPPER \
      CARGO_HOME="$(pd_native_path "$PD_ROOT/cache/cargo")" \
      RUSTUP_HOME="$(pd_native_path "$PD_INSTALL/rustup")" \
      RUSTC="$(pd_native_path "$PD_RUSTC")" \
      "${pd_cargo_command[@]}"
  ); then
    rm -rf -- "$pd_build_source"
    die "RustifiedGit build failed at $pd_commit; the existing installation was kept."
  fi
  rm -rf -- "$pd_build_source"
  pd_staged="$PD_INSTALL/rustifiedgit/bin/.rustifiedgit-install-$$$pd_suffix"
  cp "$pd_target/release/rustifiedgit$pd_suffix" "$pd_staged"
  chmod 755 "$pd_staged"
  if ! "$pd_staged" --version; then
    rm -f "$pd_staged"
    die "The built RustifiedGit executable could not run. Existing installation was kept."
  fi
  mv -f "$pd_staged" "$PD_INSTALL/rustifiedgit/bin/rustifiedgit$pd_suffix"
  printf '%s\n' "$pd_commit" > "$PD_ROOT/state/rustifiedgit.commit.tmp"
  mv -f "$PD_ROOT/state/rustifiedgit.commit.tmp" "$PD_ROOT/state/rustifiedgit.commit"
}
