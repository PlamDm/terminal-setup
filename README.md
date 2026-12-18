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
MSYS2. The interactive tool menu opens by default and offers a Skip option for
MSYS2-dependent selections.

Run the installer from the repository root:

```powershell
.\installer\install.ps1
```

To name the local checkout `personal-tools`:

```powershell
git clone https://github.com/PlamDm/terminal-setup.git personal-tools
```

```bash
bash ./installer/install.sh
```

For an optional RustifiedGit development checkout and Rust/Cargo environment,
run `.\installer\install.ps1 -RustifiedGitDev` on Windows or
`bash ./installer/install.sh --rustifiedgit-dev` on Unix. The clone is placed
under `output/src/RustifiedGit`; see the installer guide to activate it.
Windows runtime installs use the pinned RustifiedGit release executable;
`-RustifiedGitDev` still clones upstream `main` for development.

The installer opens its interactive menu by default on Windows, Linux and
macOS; no interactive-mode argument is required. Select WezTerm to configure
the d_t console launcher; this works with either private or native-only
WezTerm. Setup asks for the separate d_t root, whose MSYS2 Bash remains
required by the d_t console.

Choose tools in the menu; the installer no longer accepts command-line tool
lists. The Windows menu also lets you choose whether to install or skip private
MSYS2. The default output is `output/`; see
[the installer guide](installer/README.md) for tool selection, offline
installation, platform support, and relocation.
