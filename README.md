# Personal Tools

This repository separates installer source from its generated tool bundle:

- `installer/` contains the install scripts, libraries, pinned package locks,
  templates, tests, and full guide.
- `output/` is created by the installer and ignored by Git. It contains
  installed applications, launchers, configuration, state, caches, and
  activation scripts.

On Windows, the prebuilt Yazi release keeps its cache/state in Windows AppData;
its executable and configuration remain under `output`.
VS Code is installed under `output\bin\vs_code` in portable mode, with
settings and extensions there and no VS Code PATH or environment registration.
Native-only selections (for example, VS Code, fzf, btop, or Notepad++) skip
MSYS2. Interactive mode offers a Skip option for MSYS2-dependent selections.

Run the installer from the repository root:

```powershell
.\installer\install.ps1 -Tools bash,tmux,yazi,fzf,copilot
```

To name the local checkout `personal-tools`:

```powershell
git clone https://github.com/PlamDm/terminal-setup.git personal-tools
```

```bash
bash ./installer/install.sh --tools bash,tmux,yazi,fzf,copilot
```

For an optional RustifiedGit development checkout and Rust/Cargo environment,
run `.\installer\install.ps1 -RustifiedGitDev` on Windows or
`bash ./installer/install.sh --rustifiedgit-dev` on Unix. The clone is placed
under `output/src/RustifiedGit`; see the installer guide to activate it.
Windows runtime installs use the pinned RustifiedGit release executable;
`-RustifiedGitDev` still clones upstream `main` for development.

For the normal Windows d_t Bash environment, use
`.\installer\install.ps1 -Profile dt-shell`. It installs the d_t profile's
default CLI tools (`yazi`, `fzf`, `btop`, `rustifiedgit`, and `vscode`) under
`output`, reuses d_t's MSYS2 without changing its packages, and creates
`output\activate-dt.sh`. It does not edit d_t's `.bashrc`; source that
file there manually (for example, `. /path/to/personal-tools/output/activate-dt.sh`).
Override the tool list with `-Tools` and the d_t root with `-DevToolsRoot`.
With `-Interactive`, tool selection comes before the MSYS2 choice; a
VS Code-only selection skips MSYS2 automatically.

With no `-Tools` / `--tools` selection, the installer requests the full
supported set. The default output is `output/`; see
[the installer guide](installer/README.md) for tool selection, offline
installation, platform support, and relocation.
