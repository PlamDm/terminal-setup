# Personal Tools Installer

A folder-owned launcher and verified package installer for **Bash, Git, tmux,
Yazi, fzf, btop, WezTerm, RustifiedGit, Codex, Copilot and VS Code**, plus
**Notepad++ and PowerShell 7 on Windows**. The Windows default favors portable
binaries and skips Yazi's large optional MSYS2 helper packages; WezTerm is
opt-in. VS Code is installed directly under `output\bin\vs_code` in
portable mode; its user data and extensions stay beside it, and it is not
registered on PATH or in environment variables. Its default user extensions
are Task Explorer and clangd. WezTerm includes a private JetBrainsMono Nerd Font.

The default output is **the repository's `output` folder**, beside the
`installer` folder, regardless of the current working directory. Installed
tools, dependencies, managed configuration, package archives and build state
stay beneath that output root, except the prebuilt Windows Yazi release uses
Windows AppData for its cache and state. The default installation does not
register applications, install fonts globally, modify Git configuration, or
change profiles/persistent PATH.

This is a portable installation layout, **not an OS security sandbox**. See the
runtime and platform limitations below before deploying it.

## Install and select tools

Clone the repository and invoke the installer from its `installer` folder.
Generated files go to the sibling `output` folder by default.

```powershell
# Native x64 Windows PowerShell 5.1 or newer:
& C:\path\personal-tools\installer\install.ps1
. "C:\path\personal-tools\output\activate.ps1"
```

```bash
# Linux/macOS:
bash /path/personal-tools/installer/install.sh --tools bash,tmux,yazi,fzf,copilot
source /path/personal-tools/output/activate.sh
```

On Windows, omitting `-Tools` selects Yazi, fzf, RustifiedGit, btop and VS Code;
these are installed from standalone EXE/ZIP packages without private MSYS2.
WezTerm and other supported tools remain available through `-Tools` or
`-Interactive`. VS Code is installed under
`output\bin\vs_code`; launch `Code.exe` directly from that folder. Its
portable `data` directory contains user settings and extensions, with default
extensions `spmeesseman.vscode-taskexplorer` and
`llvm-vs-code-extensions.vscode-clangd`. VS Code is not added to PATH or
environment variables. Native-only selections such as VS Code, fzf, btop,
Yazi, RustifiedGit, WezTerm, Notepad++, PowerShell, Copilot, and Codex skip
private MSYS2. The native-only installer does not install Git; Yazi's Git
features and RustifiedGit use Git already available in the target terminal.
Except for VS Code-only installs, native-only installs create
`output\activate-native.sh`, which you can source from another Bash terminal
to add selected tools to that session without changing persistent PATH or
profiles. This is the default for native-only installs; `-Activate`
explicitly registers their CMD launchers on Windows user PATH:

```bash
. /path/to/personal-tools/output/activate-native.sh
```

Selecting Bash, Git, tmux, optional Yazi helpers, or RustifiedGit development
uses MSYS2. In interactive mode, Skip omits only Bash, Git and tmux; selected
Yazi, RustifiedGit and WezTerm remain installed as native tools.
The Unix installers still select the full supported set when `--tools` is
omitted.
Tool IDs are `bash`, `git`, `tmux`, `yazi`, `fzf`, `btop`, `wezterm`,
`rustifiedgit`, `codex`, `copilot`, `vscode`, and, on Windows, `notepadpp` and
`pwsh`. Selecting Copilot on Windows also selects its private PowerShell 7
dependency. Windows private MSYS2 is provisioned only when Bash, managed Git,
tmux, `-WithYaziHelpers` or `-RustifiedGitDev` is selected. The prebuilt Windows
Yazi and RustifiedGit releases and the WezTerm ZIP do not require it.

Use `-WithYaziHelpers` when you want Yazi's optional MSYS2 preview/search
dependencies. This installs the larger helper closure, but still does not
install the Yazi or RustifiedGit compiler toolchains.

Use `-PlaygroundRoot D:\my-tools` / `--root "$HOME/my-tools"` to choose another
output root. `-DryRun` / `--dry-run` previews without creating the root.
`-OnlyCodex` / `--only-codex` selects only Codex.
Run `.\installer\install.ps1 -Help` for the Windows option summary (`-?` shows
PowerShell's parameter syntax).

For the normal Windows d_t Bash environment, use the `dt-shell` profile:

```powershell
.\installer\install.ps1 -Profile dt-shell
```

```bash
bash installer/install.sh --profile dt-shell
```

The profile defaults to `yazi,fzf,btop,rustifiedgit,vscode` (override with
`-Tools` / `--tools`), reuses the configured d_t MSYS2 read-only, and installs
the selected executables under `output` without installing packages
into d_t. VS Code is at `output\bin\vs_code\Code.exe`; its portable
settings/extensions are inside `bin\vs_code\data`, and it is not added to PATH
or environment variables. It uses the previously configured d_t root or
`C:\MTC\d_t`; override it with `-DevToolsRoot` / `--devtools-root`. It creates
`output\activate-dt.sh` but does **not** edit d_t's `.bashrc`; source
the generated script manually or add a line like this to d_t's `.bashrc`:

```bash
. /path/to/personal-tools/output/activate-dt.sh
```

The activation script appends selected personal-tools launchers, preserving
commands already provided by d_t. Optional Yazi helpers are reused from d_t
when available and skipped when missing. Existing unselected tools are left in
place. `-WithYaziHelpers` cannot be used with this profile because d_t MSYS2 is
read-only.

### RustifiedGit release and development checkout

On Windows, selecting RustifiedGit installs the pinned v0.1.3 release
executable and does not compile the application. On Unix, selecting it clones
the upstream repository into
`output\src\RustifiedGit` (or the chosen playground root), fetches
`origin/main`, and builds that commit from a clean source snapshot. It refreshes
the branch on each online install, but leaves the local checkout, including
tracked edits and untracked files, untouched. The installed binary is cached by
commit and rebuilt when `main` advances. Git is selected as a dependency for
source builds; Windows runtime installs use the release binary.

To also prepare activation scripts and a managed Rust/Cargo development
environment, run:

```powershell
.\installer\install.ps1 -RustifiedGitDev
```

```bash
bash installer/install.sh --rustifiedgit-dev
```

The development option uses the same checkout, selects Git, and creates a
managed activation environment. Cargo downloads and build output stay under
`cache/`. Activate from any working directory to enter the checkout:

```powershell
. C:\path\personal-tools\output\activate-rustifiedgit.ps1
```

```bash
source /path/personal-tools/output/activate-rustifiedgit.sh
```

Both activation scripts resolve paths relative to their own location, so the
playground can be moved after installation. Online Unix reruns refresh
`origin/main` without switching the local checkout or changing local edits.
Offline Unix runtime builds require an existing clone with cached `origin/main`,
the toolchain, and required Cargo dependencies. The dev-only setup requires
the clone, cached ref, and toolchain; Windows runtime installation remains
prebuilt even when the development checkout is selected. Development mode
cannot be combined with
`-DownloadOnly` / `--download-only` or `-OnlyCodex` / `--only-codex`.

For the directory browser and tool menu:

```powershell
.\installer\install.ps1 -Interactive
```

```bash
bash installer/install.sh --interactive
```

Use arrows and Enter to choose a folder, then Space to toggle tools and Enter
to continue. Skip is the first MSYS2 choice and can also be selected with `S`.
It omits only Bash, Git and tmux while installing selected native Yazi,
RustifiedGit and WezTerm. Status distinguishes managed tools from commands
available elsewhere. Selecting a tool installs its managed copy; an unrelated
command on PATH is not a clean-bootstrap dependency.
Bash is optional in the tool menu; leave it unchecked when you do not need an
MSYS2 Bash shell.

On Windows, an MSYS2-backed WezTerm selection also offers a final setup step
for a separate d_t console launcher. It prompts for the d_t root and creates
`output\bin\wezterm\wezterm-dt.cmd` and a current-user Start Menu shortcut
named `WezTerm d_t`, using the managed WezTerm icon. The launcher opens d_t's
MSYS2 Bash environment in WezTerm, loads d_t's Bash startup files, then
activates this playground's tools. Native-only WezTerm installs do not create
that Bash launcher and use the native WezTerm config. The existing
`output\bin\wezterm\wezterm.cmd` remains the self-contained playground
console. To configure or regenerate the d_t launcher independently, run
`.\installer\configure-devtools-console.ps1`; pass `-DevToolsRoot` to skip the
folder picker. The d_t installation and its credentials remain external and
are not copied into the playground.

On Windows, Yazi uses the configuration seeded under the installation's
`output\config\yazi` directory. To opt into another existing
configuration, run
`.\output\configure-paths.ps1 -YaziConfigFile C:\path\to\config\yazi.toml`;
that override is recorded in
`output\config\path\yazi-config-home.txt`. Missing or stale overrides
fall back to the installation's config. Bash and PowerShell shell integrations
restore the calling directory to Yazi's last location when Yazi exits.

## Platform support and prerequisites

| Platform | Supported baseline |
| --- | --- |
| Windows | x64 Windows 10/11, 64-bit Windows PowerShell 5.1+, OS `tar.exe`; writable NTFS-style filesystem supporting hard links |
| Linux x64 | glibc 2.28+ for core packages/Copilot; 2.29+ for WezTerm; compatible desktop host libraries for GUI applications |
| Linux arm64 | supported binary packages/AI CLIs; RustifiedGit builds from source; WezTerm has no locked artifact, so requesting it or the full set fails preflight |
| macOS x64 | macOS 13+ |
| macOS arm64 | macOS 14.5+; required by the current locked Ghostscript dependency |

Use an OS release still supported by your organization. A minimum compatible
version is not a recommendation to run an unmaintained OS.

Normal Unix bootstrap uses system Bash, curl, tar, SHA-256 utilities and the
platform's ordinary archive/file utilities. Binary-package selections do not
require existing Homebrew, Node.js, Xcode or another compiler. Selecting
RustifiedGit on Unix, or requesting `-RustifiedGitDev`, additionally requires
Git and Rust/Cargo. Windows runtime installs use the prebuilt release. Missing
OS prerequisites fail explicitly; the installer does not install them globally.

Windows paths must contain only letters, digits, dot, underscore, hyphen and
path separators, with no spaces. Unix paths may contain spaces.
Linux GUI tools still require host desktop libraries, display services and
appropriate Electron sandbox permissions. The installer does not change
system packages, kernel settings or sandbox permissions.

## Locked packages and corporate HTTPS

Except for Unix RustifiedGit source builds, normal installation does not
resolve `latest`, refresh a rolling package repository, or run an upstream
delegated installer. Locked inputs are recorded with exact URLs, versions and
SHA-256:

| Lock | Contents |
| --- | --- |
| `packages/artifacts.tsv` | Standalone applications and base runtimes, including prebuilt Windows Yazi/fzf/RustifiedGit |
| `packages/msys2.windows-x64.tsv` | Frozen Windows package/dependency closure from signed MSYS2 metadata |
| `packages/unix-*.tsv` | Per-platform binary package/dependency closures |

Representative pins include PowerShell **7.6.10**, Copilot **1.0.109**, Codex
**0.167.1**, VS Code **1.146.0**, Yazi **26.9.1**, fzf **0.75.0**,
RustifiedGit **0.1.3**, and WezTerm's upstream stable
**20240203-110809-5046fc22** release. The locks, not this overview, are
authoritative; package versions can differ by platform. The default VS Code
extensions are pinned VSIX archives in `packages/artifacts.tsv`.

Windows downloads use native PowerShell/.NET HTTPS with **existing Windows
system trust**. The launcher does not import/export corporate or public
certificates, replace certificate chains, disable verification, or relax
revocation policy. There is no universal certificate that can authenticate
every public site or intercepting proxy. If system policy blocks a download,
installation fails with the URL; use an independently verified offline bundle
or ask your administrator to provide approved access.

MSYS2 receives local verified archives rather than HTTPS requests through its
separate OpenSSL trust store. A fresh private signing keyring is initialized
locally and populated from the bundled MSYS2 keys; package signature policy
remains enabled. No `pacman -Syu` is performed.

Exact pins give reproducible inputs, **not blanket enterprise/security approval**.
WezTerm's old stable release, applications' licenses, platform support and AI
network access still require organizational review. Default VS Code application
and extension automatic updates and Copilot automatic updates are disabled;
existing customized settings are preserved.

## Offline bundles

Prepare the selected platform's archives on an approved connected machine:

```powershell
& C:\path\personal-tools\installer\install.ps1 -PlaygroundRoot D:\bundle -Tools bash,tmux,fzf -DownloadOnly
```

```bash
bash /path/personal-tools/installer/install.sh --root "$HOME/bundle" --tools bash,tmux,fzf --download-only
```

Transfer the bundle's `cache` directory and the matching installer/locks. From
the desired destination, install without network access:

```powershell
& C:\path\personal-tools\installer\install.ps1 -PlaygroundRoot D:\target -Tools bash,tmux,fzf -PackageDirectory D:\bundle\cache -Offline
```

```bash
bash /path/personal-tools/installer/install.sh --root /path/target --tools bash,tmux,fzf --package-dir /path/bundle/cache --offline
```

Archive names are `SHA256-URL_basename`. Every reused or imported archive is
verified. A missing or corrupt archive fails, rather than falling back to the
network in offline mode. Include all dependencies for the selected tools.
Windows Yazi, fzf, RustifiedGit, VS Code, and its default extensions use pinned
release packages and can be included in a verified offline bundle. Unix
RustifiedGit source builds still
cannot be captured in a locked download-only bundle because `main` moves. An
offline Unix RustifiedGit installation requires an existing local clone with
cached `origin/main` and Cargo dependencies; it never fetches or updates the
branch while offline.

## Templates, activation and moving the folder

```text
personal-tools/
  scripts/                       personal scripts and command tools
  installer/                     installer, libraries, locks, templates, tests and guide
  output/                         generated output; ignored by Git
    configure-paths.ps1          Windows Yazi runtime helper
    set-yazi-config-home.cmd     Windows Yazi launcher helper
    activate.sh / activate.ps1   session-only activation
    activate-native.sh           native tools for an external Bash terminal
    bin/                         managed/external tool launchers
      wezterm/                   WezTerm and d_t launchers
    scripts/                     personal scripts (pt_ command prefix)
      pt                          interactive script dispatcher
      pt.commands.tsv             dispatcher and VS Code task catalog
      compdb/                     GHS-to-clangd compile database helpers
      vscode/                     VS Code workspace generator
      gitlab-tools/               GitLab CLI scripts
      init/                       repo manifest initializers
      reset/                      repo-client cleanup helper (pt_reset.sh)
    install/                     portable applications and private runtimes
      msys2/                     Windows runtime and selected libraries
      conda/                     Unix binary environments and dependencies
    templates/                   editable copies of default configuration
    config/                      editable managed configuration
    state/                       history, private sockets and application state
    cache/                       verified packages, previews and build artifacts
    tmp/                         installer/application temporary files
    lib/ / packages/             Unix offline-relocation support, when applicable
```

The installer copies templates into `output\templates` and then into
`config` **only when a destination is missing**. Reruns preserve edits in both
locations. To change an existing configuration, edit it or explicitly merge a
newer template.

`scripts` is copied into `output/scripts` without overwriting existing files.
Script commands use the `pt_` prefix (the dispatcher is `pt`);
test modules keep the `test_pt_` naming convention. After activation, run `pt`
to choose a script interactively, `pt --list` to see the available commands, or
`pt pt_init_common` to use the shared ZC manifest remote. The generated ZC VS
Code workspaces expose the same dispatcher as a `pt` task running in d_t Bash.
The `compdb` helpers include `pt_ghs_compdb.py`, so GHS compile database
conversion no longer depends on a separate parser checkout.
To remove stale Git index locks below a directory, preview with
`.\scripts\pt_remove-git-index-locks.ps1 -Path C:\work -WhatIf`, then rerun
without `-WhatIf`. Run it only when no Git operation is active.

`pt_init` preserves its configured per-variant manifest selection.
`pt_init_common` uses
`https://git.swf.i.mercedes-benz.com/yangtze/zc/manifests` for variants P, R,
F, and D while keeping the same interactive variant, branch, tag, commit, and
manifest-validation flow. The initializer discovers the repo-tool launcher
from a nearby initialized workspace or `PATH`, and uses the intended workspace
as its current directory. `pt_init` discovers the manifest remote from a nearby
initialized `zc_<variant>` workspace for variants other than D; variant D uses
`https://git.swf.i.mercedes-benz.com/yangtze/zc/zc_d/manifests.git`. Both
initializers list remote branches and tags with one `git ls-remote`, and fetch
only the latest 50 commits with blob filtering when supported by the server.
Before initialization, it verifies that the selected revision contains the
variant manifest and offers recovery options if it does not.
For a fresh client, it seeds `.repo/repo` locally from the nearby configured
repo-tool checkout when available. The final initialization uses a shallow
manifest checkout and does not run `repo sync`. Set `ZC_WORKSPACE_BASE` if the
variant workspaces are outside the current directory's ancestor tree. For
variants without a configured remote, `pt_init` prompts for a URL when no local
manifest remote is found. If no launcher is nearby, set `REPO_LAUNCHER` or add
`repo` to `PATH`.

Run `bash "$PD_PLAYGROUND_ROOT/scripts/reset/pt_reset.sh"` from inside a repo
client to discard tracked changes and remove untracked files across all managed
Git projects. Projects without checked-out worktrees are skipped. Ignored files
are preserved by default; pass `--include-ignored` to remove them as well. The
command displays `repo status` and a cleanup preview before asking for
confirmation. It removes stale `index.lock` files only when no active Git/repo
command is detected, and leaves repo metadata and local manifests intact. Pass
`--yes` to skip prompts.

`activate.sh` and `config/shell/env-extra.sh` append
managed `bin` and `scripts` directories without displacing existing commands;
repeated sourcing does not duplicate PATH entries. Fish uses
`config/shell/env-extra.fish`; PowerShell uses `activate.ps1`. Set
`PD_PLAYGROUND_PATH_DEPTH` to control how many nested directories under `bin`
and `scripts` are included (default `1`; `0` includes only the roots). In plain
POSIX shells, provide `PD_PLAYGROUND_ROOT` explicitly before sourcing
activation. Windows activation also adds
an optional external `ghs-compdb` directory to the session PATH when
`PD_GHS_COMPDB_ROOT` is set to an existing absolute path. The installer does
not download or copy that external tool.
To prioritize managed commands, source `config/shell/env.sh` instead, or call
`bin/yazi/yazi` / `bin\yazi\yazi.cmd` directly. Managed launchers are grouped
by tool one level below `bin`; the default PATH depth of `1` includes them.

The generated command tree is kept to two levels beneath `bin` (tool then
launcher):

```text
output\bin\
  7z\             7z, 7zz
  bash\           bash, bash.cmd
  btop\           btop, btop.cmd
  vs_code\        Code.exe and portable data; not on PATH
  codex\          codex, codex.cmd
  copilot\        copilot, Copilot-Yazi helpers
  fd\             fd, fd.cmd
  ffmpeg\         ffmpeg, ffprobe
  file\           file, file.cmd
  fzf\            fzf, fzf-yazi
  gio\            gio, gio.cmd
  git\            git, git.cmd
  jq\             jq, jq.cmd
  magick\         magick, magick.cmd
  notepad++\      notepad++, notepad++.cmd
  pdfinfo\        pdfinfo, pdfinfo.cmd
  pdftoppm\       pdftoppm, pdftoppm.cmd
  pdftotext\      pdftotext, pdftotext.cmd
  pwsh\           pwsh, pwsh.cmd
  resvg\          resvg, resvg.cmd
  rg\             rg, rg.cmd
  rustifiedgit\   RustifiedGit and history helpers
  tmux\           tmux, tmux.cmd
  wezterm\        wezterm, wezterm.cmd, wezterm-dt.cmd
  wl-copy\        wl-copy
  wl-paste\       wl-paste
  xclip\          xclip
  yazi\           yazi, ya, yazi.cmd, ya.cmd
  zoxide\         zoxide, zoxide.cmd
```

Close managed applications and tmux servers before copying or moving the root.
Move the **whole folder**, then source activation from its new location. Native
launchers discover their root at runtime. Unix activation re-links recorded
binary prefixes using the already-verified local archives, offline. Keep those
archives. To add tools later, keep the `installer` folder and rerun its entry
point with `-PlaygroundRoot` / `--root` pointing to the output folder.
Do not combine folders for different OS/architecture targets.

btop4win requires a co-located configuration hard link. After a copy, rerun the
installer to restore linkage; if the two configurations diverged, reconcile
them explicitly rather than overwriting either customization.

`--activate` / `-Activate` explicitly opts into persistent shell/user PATH
registration and is outside the default folder-only contract.
`--no-activate` / `-NoActivate` does not remove earlier opt-in registration.

## Existing installations and limitations

Windows installs use private MSYS2 only when Bash, Git, tmux, optional Yazi
helpers or RustifiedGit development are selected. Native Yazi, RustifiedGit
runtime and WezTerm packages can be installed and sourced into an external
Bash terminal without private MSYS2. The `dt-shell` profile instead reuses d_t
MSYS2 in read-only mode. Reuse is **not** a self-contained transferable bundle.
Keep the destination outside the reused MSYS2 folder.

Existing Windows application versions are preserved, not silently upgraded.
Only missing MSYS2 packages are installed. A pre-transaction guard rejects
upgrades, downgrades, reinstalls or removals of installed packages; incompatible
dependencies require a fresh root. `-Msys2ReadOnly` does not query or modify its
package database; selected unavailable commands fail explicitly.
Unix binary prefixes retain exact lock identities and validate executables;
changed locks require an explicit migration, not a background update.
Unreviewed source-ref overrides are rejected.

Windows' default Yazi install omits `file`, FFmpeg, 7-Zip, jq, Poppler, fd,
ripgrep, zoxide, resvg and ImageMagick; use `-WithYaziHelpers` for those
optional previews/search integrations. Core Yazi remains usable without them.
Unix installs retain their platform-specific helper dependencies. **This bundle
does not provide full Wayland clipboard parity**.
Enter opens an action chooser for the OS default app, RustifiedGit, VS Code
and, on Windows, Notepad++. Right/`l` retains directory navigation.

No Git identity/global configuration is generated. Direct shell Git preserves
the caller's configuration environment. RustifiedGit uses the configured d_t
home's `.gitconfig` for Git commands. Other managed child terminals or
applications can discover different global configuration because of inherited
HOME/XDG paths; native Windows launchers other than direct Git scope HOME
beneath the root. Direct Git does not receive a managed HOME/config override.

Programs retain your user permissions. Browser/credential/desktop services,
host libraries and upstream **Windows WezTerm logs/font caches** can use OS
storage outside the root. These cannot be promised folder-contained by this
launcher. Do not distribute `config`, `state` or caches containing credentials,
session history or private project data without reviewing/removing that data.
Codex and Copilot have independent sign-ins and require appropriate account
access; installing them grants no subscription or organization approval.

## Development checks and lock maintenance

`python3 tests/check.py` and `bash tests/check-unix.sh` run offline fixtures.
Windows checks are the `tests/check-*.ps1` scripts. Development tests may use
Python/Git Bash; neither is a native clean-bootstrap dependency.
CI covers offline fixtures and selected real clean bootstraps on supported
hosts; Linux/macOS binaries cannot be runtime-validated on a Windows host.

Maintainer scripts under `tools` regenerate frozen locks. Review version
support, licenses, signed metadata, checksums and dependency changes before
publishing new locks. Installers do not invoke lock generators.
