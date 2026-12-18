#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$installer = [IO.File]::ReadAllText((Join-Path $repository 'install.ps1'))
$base = Join-Path $env:TEMP ('devtools-console-' + [Guid]::NewGuid().ToString('N'))
$PlaygroundRoot = Join-Path $base 'output'
$DevToolsRoot = Join-Path $base 'd_t'
$StartMenuDirectory = Join-Path $base 'start-menu'
$userHome = Join-Path $DevToolsRoot $env:USERNAME
$wezterm = Join-Path $PlaygroundRoot 'install\wezterm\test\wezterm.exe'
$weztermGui = Join-Path $PlaygroundRoot 'install\wezterm\test\wezterm-gui.exe'
$fzf = Join-Path $PlaygroundRoot 'install\fzf\v0.75.0\fzf.exe'
$launcher = Join-Path $PlaygroundRoot 'bin\wezterm\wezterm-dt.cmd'
$legacyLauncher = Join-Path $PlaygroundRoot 'bin\wezterm-dt.cmd'
function Assert([bool] $Condition, [string] $Message) {
    if (-not $Condition) { throw $Message }
}
try {
    if ($PlaygroundRoot -match '\s' -or $DevToolsRoot -match '\s') {
        throw 'The test temporary path must not contain spaces.'
    }
    & powershell.exe -NoProfile -NonInteractive -File (Join-Path $repository 'configure-devtools-console.ps1') `
        -PlaygroundRoot $PlaygroundRoot
    if ($LASTEXITCODE) { throw 'Noninteractive setup did not skip the d_t folder picker.' }
    Assert (-not (Test-Path -LiteralPath $launcher)) 'Noninteractive setup created a launcher without a selected d_t root.'
    foreach ($directory in @(
        (Split-Path -Parent $wezterm),
        (Split-Path -Parent $fzf),
        (Join-Path $PlaygroundRoot 'state'),
        (Join-Path $PlaygroundRoot 'config\path'),
        (Join-Path $PlaygroundRoot 'config\bash'),
        (Join-Path $PlaygroundRoot 'config\wezterm'),
        (Join-Path $PlaygroundRoot 'bin'),
        (Join-Path $DevToolsRoot 'bin\MSYS2Portable\App\msys64\usr\bin'),
        (Join-Path $DevToolsRoot 'bin\PortableGit\cmd'),
        (Join-Path $userHome '.cmn')
    )) {
        [IO.Directory]::CreateDirectory($directory) | Out-Null
    }
    [IO.File]::WriteAllText($wezterm, '')
    [IO.File]::WriteAllText($weztermGui, '')
    [IO.File]::WriteAllText($fzf, '')
    [IO.File]::WriteAllText((Join-Path $PlaygroundRoot 'config\wezterm\wezterm.lua'), 'return {}')
    [IO.File]::WriteAllText((Join-Path $PlaygroundRoot 'state\windows-commands.tsv'),
        "wezterm`tinstall\wezterm\test\wezterm.exe`nfzf`tinstall\fzf\v0.75.0\fzf.exe`n")
    [IO.File]::WriteAllText(
        (Join-Path $DevToolsRoot 'bin\MSYS2Portable\App\msys64\usr\bin\bash.exe'), ''
    )
    [IO.File]::WriteAllText((Join-Path $DevToolsRoot 'bin\PortableGit\cmd\git.exe'), '')
    [IO.File]::WriteAllText((Join-Path $userHome '.bashrc'), '# d_t bashrc')
    [IO.File]::WriteAllText((Join-Path $userHome '.bash_profile'), 'test -f ~/.bashrc && . ~/.bashrc')
    [IO.File]::WriteAllText((Join-Path $userHome 'console.bat'), '@echo off')
    [IO.File]::WriteAllText((Join-Path $userHome '.cmn\cmn.bat'), '@echo off')
    [IO.File]::WriteAllText((Join-Path $PlaygroundRoot 'activate.sh'), '. "$PD_PLAYGROUND_ROOT/config/shell/env-extra.sh"')
    [IO.File]::WriteAllText($legacyLauncher, "@echo off`nrem Managed by terminal-setup.`n")
    [IO.Directory]::CreateDirectory($StartMenuDirectory) | Out-Null
    $legacyShortcut = (New-Object -ComObject WScript.Shell).CreateShortcut(
        (Join-Path $StartMenuDirectory 'WezTerm d_t.lnk')
    )
    $legacyShortcut.TargetPath = $legacyLauncher
    $legacyShortcut.WorkingDirectory = $userHome
    $legacyShortcut.Save()

    & (Join-Path $repository 'configure-devtools-console.ps1') `
        -PlaygroundRoot $PlaygroundRoot -DevToolsRoot $DevToolsRoot `
        -StartMenuDirectory $StartMenuDirectory
    $testInstaller = Join-Path $base 'installer'
    $testLibrary = Join-Path $testInstaller 'lib'
    [IO.Directory]::CreateDirectory($testLibrary) | Out-Null
    Copy-Item -LiteralPath (Join-Path $repository 'configure-devtools-console.ps1') `
        -Destination (Join-Path $testInstaller 'configure-devtools-console.ps1')
    Copy-Item -LiteralPath (Join-Path $repository 'lib\interactive.ps1') `
        -Destination (Join-Path $testLibrary 'interactive.ps1')
    Copy-Item -LiteralPath (Join-Path $repository 'lib\interactive-tools.tsv') `
        -Destination (Join-Path $testLibrary 'interactive-tools.tsv')
    Copy-Item -LiteralPath (Join-Path $repository 'lib\bin-layout.tsv') `
        -Destination (Join-Path $testLibrary 'bin-layout.tsv')
    & (Join-Path $testInstaller 'configure-devtools-console.ps1') -DevToolsRoot $DevToolsRoot `
        -StartMenuDirectory $StartMenuDirectory
    if ($LASTEXITCODE) { throw 'The console setup did not default to its sibling output folder.' }

    $bashConfig = Join-Path $PlaygroundRoot 'config\bash\devtools-console.bashrc'
    $weztermConfig = Join-Path $PlaygroundRoot 'config\wezterm\devtools-console.lua'
    Assert (-not $installer.Contains("if ((Test-PDSelected 'wezterm') -and -not `$noMsys2Install)") -and
        $installer.Contains('& $consoleSetup -PlaygroundRoot $PlaygroundRoot -NoPrivateMsys2:$noMsys2Install')) `
        'The installer does not configure the d_t launcher for both private and native WezTerm.'
    Assert (Test-Path -LiteralPath $launcher -PathType Leaf) 'The d_t WezTerm launcher was not created.'
    Assert (-not (Test-Path -LiteralPath $legacyLauncher)) 'The legacy d_t launcher was not moved into the WezTerm folder.'
    Assert (([IO.File]::ReadAllText((Join-Path $PlaygroundRoot 'config\path\devtools-root.txt')).Trim()) -ceq $DevToolsRoot) `
        'The selected d_t root was not stored.'
    Assert (([IO.File]::ReadAllText((Join-Path $PlaygroundRoot 'config\path\devtools-home.txt')).Trim()) -ceq $userHome) `
        'The d_t home was not derived from the Windows username.'
    $bashContent = [IO.File]::ReadAllText($bashConfig)
    Assert ($bashContent.Contains('. /etc/profile')) 'The WezTerm shell did not load the MSYS2 system profile.'
    Assert ($bashContent.Contains('. "$_pd_login_profile"')) 'The WezTerm shell did not load d_t login startup.'
    $loginProfileIndex = $bashContent.IndexOf('. "$_pd_login_profile"')
    $activateIndex = $bashContent.IndexOf('. "$_pd_playground_root/activate.sh"')
    Assert ($activateIndex -gt $loginProfileIndex) 'Personal tools are activated before d_t startup.'
    Assert (-not $bashContent.Contains('yazi() {')) 'The d_t startup overrides the shared Yazi shell integration.'
    $environmentContent = [IO.File]::ReadAllText((Join-Path $repository 'lib\environment.sh'))
    Assert ($environmentContent.Contains('command yazi "$@" --cwd-file "$pd_yazi_cwd_file"')) `
        'The shared Yazi integration does not use the shell-safe Yazi launcher.'
    Assert ($environmentContent.Contains('--cwd-file')) 'The shared Yazi integration does not restore the terminal directory.'
    $weztermContent = [IO.File]::ReadAllText($weztermConfig)
    Assert ($weztermContent.Contains("read_path('config/path/devtools-root.txt')")) 'The WezTerm profile does not read the selected d_t root.'
    Assert ($weztermContent.Contains("MSYSTEM = 'MSYS2'")) 'The WezTerm profile does not select the d_t MSYS2 environment.'
    Assert ($weztermContent.Contains('PD_TERMINAL_SETUP_ROOT = root')) 'The WezTerm profile does not preserve the playground root for activation.'
    Assert ($weztermContent.Contains("os.getenv('DEVTOOLS_BASH_EXE')")) 'The WezTerm profile does not use the configured Bash executable.'
    Assert ($weztermContent.Contains("local config_name = os.getenv('PD_NO_PRIVATE_MSYS2') == '1'") -and
        $weztermContent.Contains("dofile(root .. '/config/wezterm/' .. config_name)")) `
        'The d_t profile does not select the matching private or native WezTerm config.'
    Assert ($weztermContent.Contains('devtools-console.bashrc')) 'The WezTerm profile does not use the generated startup file.'
    Assert ($weztermContent.Contains("root .. '/bin/' .. group") -and
        $weztermContent.Contains("table.concat(managed_bin_paths, ';')") -and
        $weztermContent.Contains("'fzf'") -and $weztermContent.Contains("'rustifiedgit'")) `
        'The d_t WezTerm profile does not add the managed fzf and RustifiedGit command directories to PATH.'
    Assert ($weztermContent.Contains("io.open(root .. '/state/windows-commands.tsv', 'r')") -and
        $weztermContent.Contains("read_managed_executable_directory('fzf')") -and
        $weztermContent.Contains("local fzf_executable_path = fzf_directory and (fzf_directory .. ';') or ''") -and
        $weztermContent.Contains('  fzf_executable_path ..')) `
        'The d_t WezTerm profile does not add the native fzf executable directory to PATH.'
    Assert ($weztermContent.Contains("local devtools_git_directory = devtools_root .. '/bin/PortableGit/cmd'") -and
        $weztermContent.Contains("io.open(devtools_git_directory .. '/git.exe', 'rb')") -and
        $weztermContent.Contains('local devtools_git_path =') -and
        $weztermContent.Contains('  devtools_git_path ..')) `
        'The d_t WezTerm profile does not add its native Git executable directory to PATH.'
    $defaultWeztermConfig = [IO.File]::ReadAllText((Join-Path $repository 'wezterm.lua'))
    $templateWeztermConfig = [IO.File]::ReadAllText((Join-Path $repository 'templates\wezterm\wezterm.lua'))
    Assert ($defaultWeztermConfig.Contains('config.enable_kitty_graphics = false')) 'The installer default does not disable Kitty graphics.'
    Assert ($defaultWeztermConfig.Contains("config.font = wezterm.font('Lucida Console')")) 'The installer default does not use the requested font.'
    Assert ($defaultWeztermConfig.Contains('config.font_size = 10.0')) 'The installer default does not use the requested font size.'
    Assert ($defaultWeztermConfig.Contains("os.getenv('PD_NO_PRIVATE_MSYS2') == '1'") -and
        $templateWeztermConfig.Contains("os.getenv('PD_NO_PRIVATE_MSYS2') == '1'")) `
        'The WezTerm defaults do not support native-only launches.'
    $nativeWeztermConfig = [IO.File]::ReadAllText((Join-Path $repository 'templates\wezterm\wezterm-native.lua'))
    Assert ($nativeWeztermConfig.Contains('environment.MSYSTEM = nil') -and
        $nativeWeztermConfig.Contains('environment.PD_MSYS2_READY = nil') -and
        $nativeWeztermConfig.Contains('environment.PD_PLAYGROUND_MSYS2_ROOT = nil') -and
        $nativeWeztermConfig.Contains("os.getenv('COMSPEC') or 'cmd.exe'") -and
        $nativeWeztermConfig.Contains("dofile(root .. '/config/wezterm/wezterm.lua')")) `
        'The native-only WezTerm overlay does not preserve user config without private MSYS2.'
    Assert ($defaultWeztermConfig.Contains("key = 'LeftArrow'")) 'The installer default is missing the requested tab shortcuts.'
    Assert ($templateWeztermConfig -ceq $defaultWeztermConfig) 'The installed WezTerm template differs from its default configuration.'
    $launcherContent = [IO.File]::ReadAllText($launcher)
    Assert ($launcherContent.Contains('rem Managed by terminal-setup.')) 'The launcher is not marked as managed.'
    Assert ($launcherContent.Contains('for %%I in ("%~dp0..\..") do set "PD_ROOT=%%~fI"')) `
        'The nested WezTerm launcher does not resolve the playground root.'
    Assert ($launcherContent.Contains('%PD_ROOT%\bin\copilot') -and $launcherContent.Contains('%PD_ROOT%\bin\git')) `
        'The d_t launcher PATH does not include tool-specific folders.'
    Assert ($launcherContent.Contains('%PD_ROOT%\bin\fzf') -and
        $launcherContent.Contains('%PD_ROOT%\bin\rustifiedgit')) `
        'The d_t launcher PATH does not include the fzf and RustifiedGit folders.'
    Assert ($launcherContent -notmatch '(?i)%PD_ROOT%\\bin\\(?:code|vs_code)(?:;|")') `
        'The d_t launcher PATH includes the VS Code installation.'
    Assert ($launcherContent.Contains('%PD_ROOT%\install\wezterm\test\wezterm-gui.exe')) `
        'The launcher does not use the managed WezTerm GUI executable.'
    Assert ($launcherContent.Contains('start "" "%PD_ROOT%\install\wezterm\test\wezterm-gui.exe"')) `
        'The launcher does not detach WezTerm from its command window.'
    Assert ($launcherContent.Contains('DEVTOOLS_CONSOLE_DIRECTORY_TO_OPEN=%~1')) `
        'The launcher does not forward the optional open directory.'
    Assert ($launcherContent.Contains('set "DEVTOOLS_BASH_EXE=%PD_DEVTOOLS_ROOT%\bin\MSYS2Portable\App\msys64\usr\bin\bash.exe"')) `
        'The launcher does not select d_t Bash for the WezTerm profile.'
    Assert ($launcherContent.Contains('set "PD_NO_PRIVATE_MSYS2="')) `
        'The private WezTerm launcher did not clear inherited native-only mode.'
    Assert ($bashContent.Contains('activate.sh') -and -not $bashContent.Contains('activate-native.sh')) `
        'The private WezTerm profile does not source the private activation script.'
    $startMenuShortcutPath = Join-Path $StartMenuDirectory 'WezTerm d_t.lnk'
    Assert (Test-Path -LiteralPath $startMenuShortcutPath -PathType Leaf) `
        'The current-user Start Menu shortcut was not created.'
    $startMenuShortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($startMenuShortcutPath)
    Assert ([IO.Path]::GetFullPath($startMenuShortcut.TargetPath).Equals(
        [IO.Path]::GetFullPath($launcher), [StringComparison]::OrdinalIgnoreCase
    )) `
        'The Start Menu shortcut does not launch wezterm-dt.cmd.'
    Assert ([IO.Path]::GetFullPath($startMenuShortcut.WorkingDirectory).Equals(
        [IO.Path]::GetFullPath($userHome), [StringComparison]::OrdinalIgnoreCase
    )) `
        'The Start Menu shortcut does not use the selected d_t home.'
    Assert ($startMenuShortcut.IconLocation -ceq "$weztermGui,0") `
        'The Start Menu shortcut does not use the managed WezTerm icon.'
    Assert ($installer.Contains('if not "%~1"=="" goto terminal_setup_wezterm_foreground')) `
        'The managed WezTerm launcher does not preserve synchronous CLI calls.'
    Assert ($installer.Contains('start "" "')) `
        'The managed WezTerm launcher does not detach its GUI launch.'

    $initialLauncherContent = $launcherContent
    & (Join-Path $repository 'configure-devtools-console.ps1') `
        -PlaygroundRoot $PlaygroundRoot -DevToolsRoot $DevToolsRoot `
        -StartMenuDirectory $StartMenuDirectory
    Assert (([IO.File]::ReadAllText($launcher)) -ceq $initialLauncherContent) `
        'Reconfiguring the same d_t root changed the launcher unexpectedly.'

    $nativePlaygroundRoot = Join-Path $base 'native-output'
    $nativeStartMenuDirectory = Join-Path $base 'native-start-menu'
    $nativeWezterm = Join-Path $nativePlaygroundRoot 'install\wezterm\test\wezterm.exe'
    $nativeWeztermGui = Join-Path $nativePlaygroundRoot 'install\wezterm\test\wezterm-gui.exe'
    foreach ($directory in @(
        (Split-Path -Parent $nativeWezterm),
        (Join-Path $nativePlaygroundRoot 'state'),
        (Join-Path $nativePlaygroundRoot 'config\wezterm'),
        (Join-Path $nativePlaygroundRoot 'bin')
    )) {
        [IO.Directory]::CreateDirectory($directory) | Out-Null
    }
    [IO.File]::WriteAllText($nativeWezterm, '')
    [IO.File]::WriteAllText($nativeWeztermGui, '')
    [IO.File]::WriteAllText(
        (Join-Path $nativePlaygroundRoot 'state\windows-commands.tsv'),
        "wezterm`tinstall\wezterm\test\wezterm.exe`n"
    )
    [IO.File]::WriteAllText(
        (Join-Path $nativePlaygroundRoot 'config\wezterm\wezterm.lua'),
        'return {}'
    )
    [IO.File]::WriteAllText(
        (Join-Path $nativePlaygroundRoot 'activate-native.sh'),
        '# Managed by terminal-setup native-only activation.'
    )
    $nativeConfigPath = Join-Path $nativePlaygroundRoot 'config\wezterm\wezterm-native.lua'
    $nativeConfigError = $null
    try {
        & (Join-Path $repository 'configure-devtools-console.ps1') `
            -PlaygroundRoot $nativePlaygroundRoot -DevToolsRoot $DevToolsRoot `
            -NoPrivateMsys2 -StartMenuDirectory $nativeStartMenuDirectory
    } catch {
        $nativeConfigError = $_.Exception.Message
    }
    Assert ($nativeConfigError -eq "The native-only WezTerm config is missing: $nativeConfigPath") `
        'Native-only launcher setup succeeded without its WezTerm config.'
    Copy-Item -LiteralPath (Join-Path $repository 'templates\wezterm\wezterm-native.lua') `
        -Destination $nativeConfigPath
    & (Join-Path $repository 'configure-devtools-console.ps1') `
        -PlaygroundRoot $nativePlaygroundRoot -DevToolsRoot $DevToolsRoot `
        -NoPrivateMsys2 -StartMenuDirectory $nativeStartMenuDirectory
    $nativeLauncher = Join-Path $nativePlaygroundRoot 'bin\wezterm\wezterm-dt.cmd'
    $nativeLauncherContent = [IO.File]::ReadAllText($nativeLauncher)
    $nativeBashConfig = [IO.File]::ReadAllText(
        (Join-Path $nativePlaygroundRoot 'config\bash\devtools-console.bashrc')
    )
    Assert ($nativeLauncherContent.Contains('set "PD_NO_PRIVATE_MSYS2=1"') -and
        -not $nativeLauncherContent.Contains('%PD_ROOT%\install\msys2')) `
        'The native d_t launcher retained the playground private-MSYS2 environment.'
    Assert ($nativeBashConfig.Contains('activate-native.sh') -and
        -not $nativeBashConfig.Contains('activate.sh')) `
        'The native d_t profile does not source native activation.'

    [IO.File]::WriteAllText($launcher, 'user file')
    try {
        & (Join-Path $repository 'configure-devtools-console.ps1') `
            -PlaygroundRoot $PlaygroundRoot -DevToolsRoot $DevToolsRoot `
            -StartMenuDirectory $StartMenuDirectory
        throw 'Test failed: an unmarked user launcher was overwritten.'
    } catch {
        if ($_.Exception.Message -eq 'Test failed: an unmarked user launcher was overwritten.') { throw }
        if ($_.Exception.Message -notlike 'Refusing to overwrite an existing user launcher:*') { throw }
    }
    Write-Host 'd_t WezTerm launcher configuration passed.'
} finally {
    if (Test-Path -LiteralPath $base) { Remove-Item -LiteralPath $base -Recurse -Force }
}
