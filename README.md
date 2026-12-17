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
.\installer\install.ps1 -Interactive
```

To name the local checkout `personal-tools`:

```powershell
git clone https://github.com/PlamDm/terminal-setup.git personal-tools
```

```bash
bash ./installer/install.sh --tools bash,tmux,yazi,fzf,copilot
```

For an optional RustifiedGit development checkout and Rust/Cargo environment,
run `.\installer\install.ps1 -Interactive -RustifiedGitDev` on Windows or
`bash ./installer/install.sh --rustifiedgit-dev` on Unix. The clone is placed
under `output/src/RustifiedGit`; see the installer guide to activate it.
Windows runtime installs use the pinned RustifiedGit release executable;
`-RustifiedGitDev` still clones upstream `main` for development.

On Windows, the interactive installer is the only supported installation
entry point. Select WezTerm to configure the d_t console launcher; this works
with either private or native-only WezTerm. Setup asks for the separate d_t
root, whose MSYS2 Bash remains required by the d_t console.

The Unix installer continues to support command-line tool selection and
defaults to the full supported set when `--tools` is omitted. The Windows
interactive menu lets you choose tools and whether to install or skip private
MSYS2. The default output is `output/`; see
[the installer guide](installer/README.md) for tool selection, offline
installation, platform support, and relocation.
