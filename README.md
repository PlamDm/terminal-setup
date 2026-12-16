# terminal-setup

This repository separates installer source from its generated tool bundle:

- `installer/` contains the install scripts, libraries, pinned package locks,
  templates, tests, and full guide.
- `personal-tools/` is created by the installer and ignored by Git. It contains
  installed applications, launchers, configuration, state, caches, and
  activation scripts.

On Windows, the prebuilt Yazi release keeps its cache/state in Windows AppData;
its executable and configuration remain under `personal-tools`.
VS Code is installed under `personal-tools\bin\vs_code` in portable mode, with
settings and extensions there and no VS Code PATH or environment registration.
Use `-Tools vscode` to install only VS Code; this skips MSYS2 and shell setup.

Run the installer from the repository root:

```powershell
.\installer\install.ps1 -Tools bash,tmux,yazi,fzf,copilot
```

```bash
bash ./installer/install.sh --tools bash,tmux,yazi,fzf,copilot
```

For an optional RustifiedGit development checkout and Rust/Cargo environment,
run `.\installer\install.ps1 -RustifiedGitDev` on Windows or
`bash ./installer/install.sh --rustifiedgit-dev` on Unix. The clone is placed
under `personal-tools/src/RustifiedGit`; see the installer guide to activate it.
Windows runtime installs use the pinned RustifiedGit release executable;
`-RustifiedGitDev` still clones upstream `main` for development.

For the normal Windows d_t Bash environment, use
`.\installer\install.ps1 -Profile dt-shell`. It installs the d_t profile's
default CLI tools (`yazi`, `fzf`, `btop`, `rustifiedgit`, and `vscode`) under
`personal-tools`, reuses d_t's MSYS2 without changing its packages, and creates
`personal-tools\activate-dt.sh`. It does not edit d_t's `.bashrc`; source that
file there manually (for example, `. /path/to/terminal-setup/personal-tools/activate-dt.sh`).
Override the tool list with `-Tools` and the d_t root with `-DevToolsRoot`.

With no `-Tools` / `--tools` selection, the installer requests the full
supported set. The default output is `personal-tools/`; see
[the installer guide](installer/README.md) for tool selection, offline
installation, platform support, and relocation.
