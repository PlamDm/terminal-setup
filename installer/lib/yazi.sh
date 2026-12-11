# Windows uses the pinned upstream binary. It stores cache/state in AppData;
# configuration and the executable remain under the selected playground root.
install_portable_yazi_windows() {
  [ -x "${PD_YAZI:-}" ] || die "The pinned Yazi executable was not prepared by install.ps1."
  [ -x "${PD_YA:-}" ] || die "The pinned Yazi companion executable was not prepared by install.ps1."
  "$PD_YAZI" --version || die "The prebuilt Yazi executable failed its version check."
  "$PD_YA" --version || die "The prebuilt Yazi companion executable failed its version check."
  log "Using the pinned prebuilt Yazi release."
}
