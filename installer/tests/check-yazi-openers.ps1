#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$source = [IO.File]::ReadAllText((Join-Path $repository 'yazi\yazi.toml'))
$template = [IO.File]::ReadAllText((Join-Path $repository 'templates\yazi\yazi.toml'))
$initSource = [IO.File]::ReadAllText((Join-Path $repository 'yazi\init.lua'))
$initTemplate = [IO.File]::ReadAllText((Join-Path $repository 'templates\yazi\init.lua'))
$themeSource = [IO.File]::ReadAllText((Join-Path $repository 'yazi\theme.toml'))
$themeTemplate = [IO.File]::ReadAllText((Join-Path $repository 'templates\yazi\theme.toml'))
$installerShell = [IO.File]::ReadAllText((Join-Path $repository 'install.sh'))
$gitSymlinkPatch = [IO.File]::ReadAllText((Join-Path $repository 'templates\yazi\patches\git-symlink-status.patch'))
$yaziOpeners = [IO.File]::ReadAllText((Join-Path $repository 'lib\yazi-openers.ps1'))
$environment = [IO.File]::ReadAllText((Join-Path $repository 'lib\environment.sh'))
$installer = [IO.File]::ReadAllText((Join-Path $repository 'install.ps1'))
$configHelper = [IO.File]::ReadAllText((Join-Path $repository 'set-yazi-config-home.cmd'))
. (Join-Path $repository 'lib\yazi-openers.ps1')
foreach ($config in @($source, $template)) {
    foreach ($required in @(
        'notepadpp',
        'notepadpp_dir',
        'notepadpp_dir = [',
        'explorer',
        'compare_selected',
        'hexview',
        'wireshark',
        'hxd',
        'renesas_flash_programmer',
        'jflash',
        'arxml_visualizer',
        'fzf_search',
        'rsgit',
        'rsgit_dir',
        'rsgit_dir = [',
        'run = ''rustifiedgit.cmd --path %d1'', block = true, desc = "rsgit", for = "windows"',
        'run = ''rustifiedgit.cmd --path %s1'', block = true, desc = "rsgit", for = "windows"',
        'rsgit-fh',
        'rsgit-fh = [',
        'run = ''rsgit-fh-yazi.cmd "%s1"''',
        'git_difftool = [',
        'run = ''git difftool --no-prompt -- "%s1"'', block = true, desc = "Git diff (unstaged)", for = "windows"',
        'git_difftool_staged = [',
        'run = ''git difftool --cached --no-prompt -- "%s1"'', block = true, desc = "Git diff (staged)", for = "windows"',
        'run = ''notepadpp-yazi.cmd %s'', orphan = true, desc = "Notepad++", for = "windows"',
        'run = ''notepad++.cmd'', orphan = true, desc = "Notepad++", for = "windows"',
        'run = ''copilot-yazi.cmd __YAZI_CWD__ %d'', block = true, desc = "Copilot", for = "windows"',
        'copilot',
        'brave_pdf',
        'run = ''"%ProgramFiles%\BraveSoftware\Brave-Browser\Application\brave.exe" --single-argument "%s1"'', orphan = true, desc = "BravePDF", for = "windows"',
        'psexe',
        'psexe-yazi.cmd "%d1" "%s1"',
        'url = "*.{ps1,PS1}"',
        '{ url = "*.{ps1,PS1}", use = [ "psexe",',
        'mime = "folder/*"',
        'mime = "text/*"',
        'open_offset = [0, 1, 80, 24]',
        'ya emit plugin fzf',
        '# BEGIN terminal-setup managed whatchanged previewers',
        'url = "search://*"',
        'url = "search://*/"',
        'run = "whatchanged"',
        "run = 'vscode-yazi.cmd %s'"
    )) {
        if (-not $config.Contains($required)) { throw "Missing Yazi menu configuration: $required" }
    }
    if ($config -match '(?i)\bnvim(?:\.exe)?\b') {
        throw 'Neovim should not be listed as a Yazi opener.'
    }
    $openSectionStart = $config.IndexOf('[open]')
    $openSectionEnd = $config.IndexOf('[pick]', $openSectionStart)
    if ($openSectionStart -lt 0 -or $openSectionEnd -lt 0) {
        throw 'The Yazi open rules are missing.'
    }
    $openSection = $config.Substring($openSectionStart, $openSectionEnd - $openSectionStart)
    $openRules = @($openSection -split "`r?`n" | Where-Object { $_ -match '^\s*\{ (url|mime) = ' })
    if ($openRules.Count -eq 0) { throw 'The Yazi open rules are missing.' }
    $folderRule = $openRules | Where-Object { $_.Contains('mime = "folder/*"') } | Select-Object -First 1
    if (-not $folderRule -or
        -not $folderRule.Contains('"rsgit_dir"') -or
        -not $folderRule.Contains('"notepadpp_dir"') -or
        -not $folderRule.Contains('"rsgit-fh"') -or
        $folderRule.Contains('"git_difftool"') -or
        $folderRule.Contains('"git_difftool_staged"') -or
        $folderRule.Contains('"rsgit"')) {
        throw 'The Yazi folder rule must use the selected-directory RustifiedGit opener.'
    }
    if ($folderRule.Contains('"notepadpp"')) {
        throw 'The file-specific Notepad++ opener should not be offered for directories.'
    }
    $textRule = $openRules | Where-Object { $_.Contains('mime = "text/*"') } | Select-Object -First 1
    if (-not $textRule -or -not $textRule.Contains('"notepadpp"')) {
        throw 'The Notepad++ opener is missing from the Yazi text-file rule.'
    }
    foreach ($rule in $openRules) {
        if (-not $rule.Contains('"rsgit-fh"')) {
            throw "The file-history opener is missing from an open rule: $rule"
        }
        if (-not $rule.Contains('mime = "folder/*"') -and -not $rule.Contains('"rsgit"')) {
            throw "The file-based RustifiedGit opener is missing from an open rule: $rule"
        }
        if (-not $rule.Contains('mime = "folder/*"') -and
            (-not $rule.Contains('"git_difftool"') -or -not $rule.Contains('"git_difftool_staged"'))) {
            throw "The Git difftool openers are missing from a file open rule: $rule"
        }
    }
    if ($config.Contains('gitui')) { throw 'GitUI should not be listed in the Yazi menu.' }
    if ($config.Contains('C:\MTC\d_t')) {
        throw 'The portable Yazi template contains a hard-coded d_t path.'
    }
}
if ($source -cne $template) { throw 'The Yazi source and template configurations differ.' }
if ($initSource -cne $initTemplate) { throw 'The Yazi source and template initializers differ.' }
if ($themeSource -cne $themeTemplate) { throw 'The Yazi source and template themes differ.' }
foreach ($required in @(
    'url = "*"',
    'url = "*/"',
    'run = "git"',
    'group = "git"'
)) {
    if (-not $source.Contains($required)) { throw "The Yazi Git fetcher is missing: $required" }
}
foreach ($required in @('require("git"):setup {', 'order = 1500')) {
    if (-not $initSource.Contains($required)) { throw "The Yazi Git plugin setup is missing: $required" }
}
foreach ($required in @(
    'require("whatchanged"):setup()',
    '-- BEGIN terminal-setup managed whatchanged plugin'
)) {
    if (-not $initSource.Contains($required)) { throw "The Yazi whatchanged plugin setup is missing: $required" }
}
foreach ($required in @('unstaged_sign = "M"', 'staged_sign = "M"', 'deleted_sign = "D"')) {
    if (-not $themeSource.Contains($required)) { throw "The Yazi Git status sign is missing: $required" }
}
if (-not $installerShell.Contains('for pd_config in init.lua keymap.toml theme.toml yazi.toml')) {
    throw 'The Unix installer does not seed the Yazi initializer and theme.'
}
$installerWindows = [IO.File]::ReadAllText((Join-Path $repository 'install.ps1'))
if (-not $installerWindows.Contains("Source = 'yazi\init.lua'; Relative = 'yazi\init.lua'") -or
    -not $installerWindows.Contains("Source = 'yazi\theme.toml'; Relative = 'yazi\theme.toml'")) {
    throw 'The Windows installer does not seed the Yazi initializer and theme.'
}
if (-not $installerWindows.Contains("@{ Name = 'psexe-yazi.cmd'; Command = 'wezterm'; Script = 'open-psexe-tab.ps1' }")) {
    throw 'The Windows installer does not create the Yazi PowerShell-tab launcher.'
}
$keymapSource = [IO.File]::ReadAllText((Join-Path $repository 'yazi\keymap.toml'))
$keymapTemplate = [IO.File]::ReadAllText((Join-Path $repository 'templates\yazi\keymap.toml'))
if ($keymapSource -cne $keymapTemplate) { throw 'The Yazi source and template keymaps differ.' }
foreach ($required in @(
    'on = ["c", "b"]',
    'run = "plugin copy-bash-path"',
    'desc = "Copy Bash path"',
    'on = [ "<A-g>", "a" ]',
    'run = "plugin whatchanged"',
    'on = [ "<A-g>", "r" ]',
    'run = "plugin whatchanged refresh"',
    'on = [ "<A-g>", "v" ]',
    'run = "plugin whatchanged preview"',
    'on = [ "<A-g>", "s" ]',
    'run = "plugin whatchanged staged"',
    'on = [ "<A-g>", "w" ]',
    'run = "plugin whatchanged unstaged"'
)) {
    if (-not $keymapSource.Contains($required)) { throw "The Yazi keymap is missing: $required" }
}
$copyBashPathPlugin = [IO.File]::ReadAllText(
    (Join-Path $repository 'templates\yazi\plugins\copy-bash-path.yazi\main.lua')
)
foreach ($required in @(
    'ya.clipboard(table.concat(bash_paths, "\n"))',
    'path:sub(1, 8):lower() == "//?/unc/"',
    'path:match("^//%?/[A-Za-z]:/")',
    'drive:lower()'
)) {
    if (-not $copyBashPathPlugin.Contains($required)) {
        throw "The Bash-path plugin is missing path conversion behavior: $required"
    }
}
$fzfPluginPath = Join-Path $repository 'templates\yazi\plugins\fzf.yazi\main.lua'
if (-not (Test-Path -LiteralPath $fzfPluginPath -PathType Leaf)) {
    throw 'The Yazi fzf plugin is missing.'
}
$fzfPlugin = [IO.File]::ReadAllText($fzfPluginPath)
foreach ($required in @(
    'local current_directory = ya.sync(function()',
    'ui.hide()',
    'Command("fzf")',
    '--walker=file,dir,hidden',
    '--print0',
    ':stdin(Command.INHERIT)',
    ':stdout(Command.PIPED)',
    'child:wait_with_output()',
    'ya.emit("reveal", { cwd:join(selected) })'
)) {
    if (-not $fzfPlugin.Contains($required)) {
        throw "The Yazi fzf plugin is missing search behavior: $required"
    }
}
$whatchangedPluginPath = Join-Path $repository 'templates\yazi\plugins\whatchanged.yazi\main.lua'
$whatchangedLicensePath = Join-Path $repository 'templates\yazi\plugins\whatchanged.yazi\LICENSE'
if (-not (Test-Path -LiteralPath $whatchangedPluginPath -PathType Leaf) -or
    -not (Test-Path -LiteralPath $whatchangedLicensePath -PathType Leaf)) {
    throw 'The Yazi whatchanged plugin or its license is missing.'
}
$whatchangedPlugin = [IO.File]::ReadAllText($whatchangedPluginPath)
$whatchangedLicense = [IO.File]::ReadAllText($whatchangedLicensePath)
if (-not $whatchangedPlugin.Contains('Command("git")') -or
    -not $whatchangedLicense.Contains('MIT License') -or
    -not $whatchangedLicense.Contains('Copyright (c) 2026 WhoSowSee')) {
    throw 'The Yazi whatchanged plugin is missing its Git integration or upstream MIT license.'
}
$minimalOpeners = @('open', 'play', 'extract', 'reveal', 'explorer', 'vscode')
$filteredConfig = Get-PDYaziFilteredConfig -Content $template -AvailableOpeners $minimalOpeners
foreach ($line in $filteredConfig -split "`r?`n" | Where-Object { $_ -match '\buse\s*=\s*\[' }) {
    $use = [regex]::Match($line, '\buse\s*=\s*\[(?<items>[^\]]*)\]')
    $unquotedItems = [regex]::Replace($use.Groups['items'].Value, '"[^"]+"', '')
    if ($unquotedItems -match '[^\s,]') {
        throw "The filtered Yazi open rule contains an unquoted opener: $line"
    }
}
foreach ($unavailable in @(
    'edit', 'notepadpp', 'notepadpp_dir', 'compare_selected', 'hexview', 'wireshark',
    'hxd', 'renesas_flash_programmer', 'jflash', 'arxml_visualizer', 'fzf_search',
    'rsgit', 'rsgit_dir', 'rsgit-fh', 'git_difftool', 'git_difftool_staged',
    'copilot', 'brave_pdf', 'psexe'
)) {
    if ($filteredConfig -match "(?m)^\s*$([regex]::Escape($unavailable))\s*=\s*\[" -or
        $filteredConfig.Contains('"' + $unavailable + '"')) {
        throw "An unavailable Yazi opener was retained: $unavailable"
    }
}
if (-not $filteredConfig.Contains("run = 'vscode-yazi.cmd %s'")) {
    throw 'The available VS Code opener does not use its managed Yazi launcher.'
}
$noVscodeConfig = Get-PDYaziFilteredConfig -Content $template `
    -AvailableOpeners @('open', 'play', 'extract', 'reveal', 'explorer')
if ($noVscodeConfig -match '(?m)^\s*vscode\s*=\s*\[' -or
    $noVscodeConfig.Contains('"vscode"')) {
    throw 'An unavailable VS Code opener was retained.'
}
$notepadppRunner = [IO.File]::ReadAllText((Join-Path $repository 'templates\yazi\scripts\open-notepadpp.ps1'))
foreach ($required in @(
    '$maximumDirectPathLength = 250',
    'New-Item -ItemType Junction',
    '$arguments.Add(''-nosession'')',
    '$process.WaitForExit()',
    'rmdir',
    'Shorten the file name'
)) {
    if (-not $notepadppRunner.Contains($required)) {
        throw "The Yazi Notepad++ helper is missing long-path handling: $required"
    }
}
$vscodeRunner = [IO.File]::ReadAllText((Join-Path $repository 'templates\yazi\scripts\open-vscode.ps1'))
if (-not $vscodeRunner.Contains('Programs\Microsoft VS Code\Code.exe') -or
    -not $vscodeRunner.Contains('Microsoft VS Code\Code.exe')) {
    throw 'The Yazi VS Code helper does not find standard user and system installations.'
}
$copilotRunner = [IO.File]::ReadAllText((Join-Path $repository 'templates\yazi\scripts\run-copilot.ps1'))
if (-not $copilotRunner.Contains("'bin\copilot\copilot.cmd'")) {
    throw 'The Yazi Copilot helper does not target the managed Copilot launcher.'
}
foreach ($required in @(
    'templates\yazi\scripts\open-copilot-tab.ps1',
    'templates\yazi\scripts\open-psexe-tab.ps1',
    'templates\yazi\scripts\run-psexe.ps1',
    'templates\yazi\scripts\open-notepadpp.ps1',
    'templates\yazi\scripts\open-rsgit-file-history.ps1',
    'templates\yazi\scripts\rsgit-warm-commit-graph.ps1',
    'templates\yazi\scripts\run-copilot.ps1',
    'templates\yazi\scripts\open-vscode.ps1',
    'templates\yazi\plugins\compare-menu.yazi\main.lua',
    'templates\yazi\plugins\copy-bash-path.yazi\main.lua',
    'templates\yazi\plugins\fzf.yazi\main.lua',
    'templates\yazi\plugins\whatchanged.yazi\main.lua',
    'templates\yazi\plugins\whatchanged.yazi\LICENSE'
)) {
    if (-not (Test-Path -LiteralPath (Join-Path $repository $required) -PathType Leaf)) {
        throw "The Yazi menu dependency is missing: $required"
    }
}
foreach ($required in @(
    'yazi() {',
    '--cwd-file',
    'command yazi "$@" --cwd-file "$pd_yazi_cwd_file"',
    'yazi-config-home.txt'
)) {
    if (-not $environment.Contains($required)) {
        throw "The generated shell environment is missing Yazi integration: $required"
    }
}
$emptyCwdGuard = $environment.IndexOf('if [ -n "$pd_yazi_native_cwd" ]; then')
$cwdPathConversion = $environment.IndexOf('cygpath -u "$pd_yazi_native_cwd"')
if ($emptyCwdGuard -lt 0 -or $emptyCwdGuard -gt $cwdPathConversion) {
    throw 'The generated shell environment may pass an empty Yazi cwd to cygpath.'
}
foreach ($required in @(
    'copilot-yazi.cmd',
    'notepadpp-yazi.cmd',
    'rsgit-fh-yazi.cmd',
    'vscode-yazi.cmd',
    'open-notepadpp.ps1',
    'open-rsgit-file-history.ps1',
    'open-vscode.ps1',
    'Update-PDYaziMenu',
    'Write-YaziIntegrationLaunchers',
    'set-yazi-config-home.cmd',
    'PD_YAZI_CWD_FILE'
)) {
    if (-not $installer.Contains($required)) {
        throw "The Windows installer is missing Yazi integration: $required"
    }
}
if (-not $configHelper.Contains('configure-paths.ps1')) {
    throw 'The Windows Yazi launcher does not invoke the config-path selector.'
}
$installScript = '$PD_ROOT/config/yazi/scripts/open-rsgit-file-history.ps1'
if (-not $installerShell.Contains($installScript)) {
    throw 'The installer does not preserve the file-history helper in the managed Yazi config.'
}
$installScript = '$PD_ROOT/config/yazi/scripts/open-notepadpp.ps1'
if (-not $installerShell.Contains($installScript)) {
    throw 'The installer does not preserve the Notepad++ helper in the managed Yazi config.'
}
if (-not $installerShell.Contains('rsgit-warm-commit-graph.ps1')) {
    throw 'The installer does not copy the background commit-graph worker into the managed tools bin.'
}
foreach ($required in @('open-copilot-tab.ps1', 'open-psexe-tab.ps1', 'run-psexe.ps1', 'run-copilot.ps1', 'open-vscode.ps1', 'compare-menu.yazi', 'copy-bash-path.yazi', 'fzf.yazi')) {
    if (-not $installerShell.Contains($required)) {
        throw "The Bash installer does not seed a Yazi dependency: $required"
    }
}
if (-not $installer.Contains('plugins\fzf.yazi')) {
    throw 'The Windows installer does not seed the Yazi fzf plugin.'
}
foreach ($required in @(
    'whatchanged.yazi',
    'PD_YAZI_WHATCHANGED_KEYMAPS',
    'PD_YAZI_WHATCHANGED_PREVIEWERS',
    'PD_YAZI_WHATCHANGED_INIT'
)) {
    if (-not $installerShell.Contains($required)) {
        throw "The Bash installer does not integrate the Yazi whatchanged plugin: $required"
    }
}
if (-not $installer.Contains('plugins\whatchanged.yazi') -or
    -not $installer.Contains('Ensure-PDYaziWhatchangedPluginConfiguration')) {
    throw 'The Windows installer does not seed and configure the Yazi whatchanged plugin.'
}
if (-not $installer.Contains('Ensure-PDYaziGitPlugin -ConfigDirectory') -or
    -not $yaziOpeners.Contains('yazi-rs/plugins:git') -or
    -not $installerShell.Contains('pd_install_yazi_git_plugin') -or
    -not $installerShell.Contains('yazi-rs/plugins:git') -or
    -not $installerShell.Contains('cannot be installed in offline mode')) {
    throw 'The Windows and Unix installers do not install the Yazi Git plugin.'
}
if (-not $installer.Contains('Ensure-PDYaziGitSymlinkSupport -ConfigDirectory') -or
    -not $yaziOpeners.Contains('Ensure-PDYaziGitSymlinkSupport') -or
    -not $installerShell.Contains('pd_patch_yazi_git_plugin') -or
    -not $gitSymlinkPatch.Contains('--show-prefix') -or
    -not $gitSymlinkPatch.Contains('file.url:strip_prefix(cwd)')) {
    throw 'The Yazi installers do not apply the symlink-aware Git status patch.'
}
foreach ($required in @('PD_YAZI_GIT_FETCHERS', 'PD_YAZI_GIT_INIT')) {
    if (-not $installerShell.Contains($required)) {
        throw "The Bash installer does not integrate the Yazi Git plugin: $required"
    }
}

$testRoot = Join-Path $env:TEMP ('yazi-rsgit-fh-' + [Guid]::NewGuid().ToString('N'))
$testBin = Join-Path $testRoot 'bin'
$repoRoot = Join-Path $testRoot 'repo'
$fileDirectory = Join-Path $repoRoot 'src'
$selectedFile = Join-Path $fileDirectory 'selected file.txt'
$gitArgumentsFile = Join-Path $testRoot 'git-args.txt'
$rustifiedGitArgumentsFile = Join-Path $testRoot 'rustifiedgit-args.txt'
$weztermArgumentsFile = Join-Path $testRoot 'wezterm-args.txt'
$minttyArgumentsFile = Join-Path $testRoot 'mintty-args.txt'
$copilotArgumentsFile = Join-Path $testRoot 'copilot-args.txt'
$vscodeArgumentsFile = Join-Path $testRoot 'vscode-args.txt'
$notepadArgumentsFile = Join-Path $testRoot 'notepad-args.txt'
$yaziConfigFixture = Join-Path $testRoot 'config\yazi.toml'
$keymapFixture = Join-Path $testRoot 'config\keymap.toml'
$commitGraphPath = Join-Path $testRoot 'objects\info\commit-graph'
$commitGraphChainPath = Join-Path $testRoot 'objects\info\commit-graphs\commit-graph-chain'
$warmupMarker = Join-Path $testRoot 'warmup-launched.txt'
$environmentNames = @(
    'PD_PLAYGROUND_ROOT',
    'YAZI_CONFIG_HOME',
    'PATH',
    'WEZTERM_PANE',
    'MINTTY_PID',
    'MINTTY_VERSION',
    'YAZI_TEST_GIT_ARGS',
    'YAZI_TEST_RUSTIFIEDGIT_ARGS',
    'YAZI_TEST_WEZTERM_ARGS',
    'YAZI_TEST_MINTTY_ARGS',
    'YAZI_TEST_COPILOT_ARGS',
    'YAZI_TEST_VSCODE_ARGS',
    'YAZI_TEST_NOTEPAD_ARGS',
    'ProgramFiles',
    'ProgramFiles(x86)',
    'YAZI_TEST_PATH_PREFIX',
    'YAZI_TEST_REPO_ROOT',
    'YAZI_TEST_COMMIT_GRAPH_PATH',
    'YAZI_TEST_COMMIT_GRAPH_CHAIN_PATH',
    'YAZI_TEST_WARMUP_MARKER'
)
$savedEnvironment = @{}
foreach ($name in $environmentNames) {
    $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}
try {
    [IO.Directory]::CreateDirectory($testBin) | Out-Null
    [IO.Directory]::CreateDirectory($fileDirectory) | Out-Null
    [IO.File]::WriteAllText($selectedFile, '')
    [IO.Directory]::CreateDirectory((Split-Path -Parent $yaziConfigFixture)) | Out-Null
    $gitPluginConfigDirectory = Join-Path $testRoot 'git-plugin-config'
    [IO.Directory]::CreateDirectory($gitPluginConfigDirectory) | Out-Null
    $gitPluginConfig = Join-Path $gitPluginConfigDirectory 'yazi.toml'
    $gitPluginInit = Join-Path $gitPluginConfigDirectory 'init.lua'
    [IO.File]::WriteAllText($gitPluginConfig, "[mgr]`nshow_hidden = true`n")
    [IO.File]::WriteAllText($gitPluginInit, '-- preserve user init`n')
    if (-not (Ensure-PDYaziGitPluginConfiguration -ConfigDirectory $gitPluginConfigDirectory)) {
        throw 'The Yazi installer did not configure the Git plugin.'
    }
    $gitPluginConfigText = [IO.File]::ReadAllText($gitPluginConfig)
    $gitPluginInitText = [IO.File]::ReadAllText($gitPluginInit)
    if (-not $gitPluginConfigText.Contains('show_hidden = true') -or
        -not $gitPluginConfigText.Contains('run = "git"') -or
        -not $gitPluginInitText.Contains('-- preserve user init') -or
        -not $gitPluginInitText.Contains('require("git"):setup {')) {
        throw 'The Yazi installer did not preserve existing config while enabling the Git plugin.'
    }
    if (Ensure-PDYaziGitPluginConfiguration -ConfigDirectory $gitPluginConfigDirectory) {
        throw 'The Yazi Git plugin configuration was duplicated on rerun.'
    }
    $fakeYa = Join-Path $testRoot 'fake-ya.cmd'
    $fakeYaContent = @'
@echo off
if /I not "%~1"=="pkg" exit /b 31
if /I not "%~2"=="add" exit /b 32
if not "%~3"=="yazi-rs/plugins:git" exit /b 33
if not exist "%YAZI_CONFIG_HOME%\plugins\git.yazi" mkdir "%YAZI_CONFIG_HOME%\plugins\git.yazi"
> "%YAZI_CONFIG_HOME%\plugins\git.yazi\main.lua" echo return {}
exit /b 0
'@
    [IO.File]::WriteAllText($fakeYa, $fakeYaContent, [Text.Encoding]::ASCII)
    $previousYaziConfigHome = $env:YAZI_CONFIG_HOME
    $testYaziCache = Join-Path $testRoot 'cache\yazi'
    $testYaziState = Join-Path $testRoot 'state\yazi'
    if (-not (Ensure-PDYaziGitPlugin -ConfigDirectory $gitPluginConfigDirectory `
        -YaExecutable $fakeYa -CacheDirectory $testYaziCache -StateDirectory $testYaziState)) {
        throw 'The Yazi installer did not install a missing Git plugin.'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $gitPluginConfigDirectory 'plugins\git.yazi\main.lua') -PathType Leaf) -or
        $env:YAZI_CONFIG_HOME -cne $previousYaziConfigHome) {
        throw 'The Yazi Git plugin installation did not preserve the active config environment.'
    }
    if (Ensure-PDYaziGitPlugin -ConfigDirectory $gitPluginConfigDirectory `
        -YaExecutable $fakeYa -CacheDirectory $testYaziCache -StateDirectory $testYaziState -Offline) {
        throw 'An already installed Yazi Git plugin was not preserved.'
    }
    $gitPatchFixtureDirectory = Join-Path $testRoot 'git-patch-fixture'
    $gitPatchPluginDirectory = Join-Path $gitPatchFixtureDirectory 'plugins\git.yazi'
    [IO.Directory]::CreateDirectory($gitPatchPluginDirectory) | Out-Null
    $gitPatchMain = Join-Path $gitPatchPluginDirectory 'main.lua'
    $gitPatchMarker = '-- BEGIN terminal-setup symlink-aware Git status'
    [IO.File]::WriteAllText($gitPatchMain, $gitPatchMarker)
    if (Ensure-PDYaziGitSymlinkSupport -ConfigDirectory $gitPatchFixtureDirectory `
        -TemporaryDirectory (Join-Path $testRoot 'git-patch-tmp')) {
        throw 'The Yazi symlink-status patch unexpectedly modified an already marked plugin.'
    }
    if ([IO.File]::ReadAllText($gitPatchMain) -cne $gitPatchMarker) {
        throw 'The Yazi symlink-status patch did not preserve an already marked plugin.'
    }
    [IO.File]::WriteAllText($gitPatchMain, 'return {}')
    if (Get-Command git -CommandType Application -ErrorAction SilentlyContinue) {
        $gitPatchMismatchFailed = $false
        try {
            [void](Ensure-PDYaziGitSymlinkSupport -ConfigDirectory $gitPatchFixtureDirectory `
                -TemporaryDirectory (Join-Path $testRoot 'git-patch-tmp'))
        } catch {
            $gitPatchMismatchFailed = $true
        }
        if (-not $gitPatchMismatchFailed -or [IO.File]::ReadAllText($gitPatchMain) -cne 'return {}') {
            throw 'The Yazi symlink-status patch did not refuse a mismatched plugin without overwriting it.'
        }
    }
    $offlineGitPluginConfig = Join-Path $testRoot 'offline-git-plugin-config'
    [IO.Directory]::CreateDirectory($offlineGitPluginConfig) | Out-Null
    $offlineGitPluginFailed = $false
    try {
        [void](Ensure-PDYaziGitPlugin -ConfigDirectory $offlineGitPluginConfig `
            -YaExecutable $fakeYa -CacheDirectory $testYaziCache -StateDirectory $testYaziState -Offline)
    } catch {
        $offlineGitPluginFailed = $_.Exception.Message.Contains('offline mode')
    }
    if (-not $offlineGitPluginFailed) {
        throw 'The Yazi Git plugin installer did not fail clearly for a missing offline dependency.'
    }
    $partialGitPluginConfig = Join-Path $testRoot 'partial-git-plugin-config'
    $partialGitPluginDirectory = Join-Path $partialGitPluginConfig 'plugins\git.yazi'
    [IO.Directory]::CreateDirectory($partialGitPluginDirectory) | Out-Null
    $partialGitPluginFile = Join-Path $partialGitPluginDirectory 'local-edit.lua'
    [IO.File]::WriteAllText($partialGitPluginFile, '-- preserve local content')
    $partialGitPluginFailed = $false
    try {
        [void](Ensure-PDYaziGitPlugin -ConfigDirectory $partialGitPluginConfig `
            -YaExecutable $fakeYa -CacheDirectory $testYaziCache -StateDirectory $testYaziState)
    } catch {
        $partialGitPluginFailed = $_.Exception.Message.Contains('refusing to overwrite')
    }
    if (-not $partialGitPluginFailed -or
        [IO.File]::ReadAllText($partialGitPluginFile) -cne '-- preserve local content') {
        throw 'The Yazi Git plugin installer overwrote an incomplete local plugin directory.'
    }
    $whatchangedConfigDirectory = Join-Path $testRoot 'whatchanged-plugin-config'
    $whatchangedPluginDirectory = Join-Path $whatchangedConfigDirectory 'plugins\whatchanged.yazi'
    [IO.Directory]::CreateDirectory($whatchangedPluginDirectory) | Out-Null
    Copy-Item -LiteralPath $whatchangedPluginPath `
        -Destination (Join-Path $whatchangedPluginDirectory 'main.lua')
    $whatchangedConfigPath = Join-Path $whatchangedConfigDirectory 'yazi.toml'
    $whatchangedInitPath = Join-Path $whatchangedConfigDirectory 'init.lua'
    $whatchangedKeymapPath = Join-Path $whatchangedConfigDirectory 'keymap.toml'
    $whatchangedConfigSeed = [regex]::Replace(
        $source,
        '(?ms)^# BEGIN terminal-setup managed whatchanged previewers\r?\n.*?^# END terminal-setup managed whatchanged previewers\r?\n?',
        ''
    )
    $whatchangedInitSeed = [regex]::Replace(
        $initSource,
        '(?ms)^-- BEGIN terminal-setup managed whatchanged plugin\r?\n.*?^-- END terminal-setup managed whatchanged plugin\r?\n?',
        ''
    )
    $whatchangedKeymapSeed = [regex]::Replace(
        $keymapSource,
        '(?ms)^# BEGIN terminal-setup managed whatchanged keymaps\r?\n.*?^# END terminal-setup managed whatchanged keymaps\r?\n?',
        ''
    )
    [IO.File]::WriteAllText($whatchangedConfigPath, "# Preserve user config`n" + $whatchangedConfigSeed)
    [IO.File]::WriteAllText($whatchangedInitPath, "-- preserve user init`n" + $whatchangedInitSeed)
    [IO.File]::WriteAllText($whatchangedKeymapPath, "# Preserve user keymap`n" + $whatchangedKeymapSeed)
    if (-not (Ensure-PDYaziWhatchangedPluginConfiguration -ConfigDirectory $whatchangedConfigDirectory)) {
        throw 'The Yazi installer did not configure the whatchanged plugin.'
    }
    $whatchangedConfigText = [IO.File]::ReadAllText($whatchangedConfigPath)
    $whatchangedInitText = [IO.File]::ReadAllText($whatchangedInitPath)
    $whatchangedKeymapText = [IO.File]::ReadAllText($whatchangedKeymapPath)
    if (-not $whatchangedConfigText.StartsWith('# BEGIN terminal-setup managed whatchanged previewers') -or
        -not $whatchangedConfigText.Contains('# Preserve user config') -or
        -not $whatchangedConfigText.Contains('run = "git"') -or
        -not $whatchangedInitText.Contains('-- preserve user init') -or
        -not $whatchangedInitText.Contains('require("git"):setup {') -or
        -not $whatchangedInitText.Contains('require("whatchanged"):setup()') -or
        -not $whatchangedKeymapText.Contains('# Preserve user keymap') -or
        -not $whatchangedKeymapText.Contains('run = "plugin copy-bash-path"') -or
        -not $whatchangedKeymapText.Contains('run = "plugin whatchanged unstaged"')) {
        throw 'The Yazi installer did not preserve existing config while enabling whatchanged.'
    }
    if (Ensure-PDYaziWhatchangedPluginConfiguration -ConfigDirectory $whatchangedConfigDirectory) {
        throw 'The Yazi whatchanged configuration was duplicated on rerun.'
    }
    $conflictingWhatchangedDirectory = Join-Path $testRoot 'whatchanged-conflict-config'
    $conflictingWhatchangedPluginDirectory = Join-Path $conflictingWhatchangedDirectory 'plugins\whatchanged.yazi'
    [IO.Directory]::CreateDirectory($conflictingWhatchangedPluginDirectory) | Out-Null
    Copy-Item -LiteralPath $whatchangedPluginPath `
        -Destination (Join-Path $conflictingWhatchangedPluginDirectory 'main.lua')
    [IO.File]::WriteAllText((Join-Path $conflictingWhatchangedDirectory 'yazi.toml'), "[mgr]`n")
    [IO.File]::WriteAllText((Join-Path $conflictingWhatchangedDirectory 'init.lua'), "-- user init`n")
    $conflictingWhatchangedKeymap = "[[mgr.prepend_keymap]]`non = [""<A-g>"", ""a""]`nrun = ""custom""`n"
    $conflictingWhatchangedKeymapPath = Join-Path $conflictingWhatchangedDirectory 'keymap.toml'
    [IO.File]::WriteAllText($conflictingWhatchangedKeymapPath, $conflictingWhatchangedKeymap)
    [void](Ensure-PDYaziWhatchangedPluginConfiguration -ConfigDirectory $conflictingWhatchangedDirectory)
    if ([IO.File]::ReadAllText($conflictingWhatchangedKeymapPath) -cne $conflictingWhatchangedKeymap) {
        throw 'The Yazi installer overwrote a user-assigned Alt+g key binding.'
    }
    $initialKeymap = "[[mgr.prepend_keymap]]`non = [""c"", ""x""]`nrun = ""help""`n"
    [IO.File]::WriteAllText($keymapFixture, $initialKeymap)
    if (-not (Ensure-PDYaziCopyBashPathBinding -KeymapPath $keymapFixture)) {
        throw 'The Yazi installer did not add the Bash-path key binding.'
    }
    $updatedKeymap = [IO.File]::ReadAllText($keymapFixture)
    if (-not $updatedKeymap.Contains('run = "plugin copy-bash-path"') -or
        (Ensure-PDYaziCopyBashPathBinding -KeymapPath $keymapFixture)) {
        throw 'The Yazi installer did not preserve the Bash-path key binding or added it more than once.'
    }
    $conflictingKeymap = "[[mgr.prepend_keymap]]`non = [""c"", ""b""]`nrun = ""custom""`n"
    [IO.File]::WriteAllText($keymapFixture, $conflictingKeymap)
    if ((Ensure-PDYaziCopyBashPathBinding -KeymapPath $keymapFixture) -or
        [IO.File]::ReadAllText($keymapFixture) -cne $conflictingKeymap) {
        throw 'The Yazi installer overwrote a user-assigned c-b key binding.'
    }
    $legacyConfig = [regex]::Replace(
        $template,
        '(?m)^# (?:BEGIN|END) terminal-setup managed openers\r?\n',
        ''
    ).Replace("run = 'vscode-yazi.cmd %s'", 'run = "code %s"')
    [IO.File]::WriteAllText($yaziConfigFixture, $legacyConfig)
    [void](Update-PDYaziOpenersConfig -ConfigPath $yaziConfigFixture `
        -TemplatePath (Join-Path $repository 'templates\yazi\yazi.toml') `
        -AvailableOpeners $minimalOpeners)
    $filteredFixture = [IO.File]::ReadAllText($yaziConfigFixture)
    if (-not $filteredFixture.Contains('# BEGIN terminal-setup managed openers') -or
        $filteredFixture.Contains('"notepadpp"') -or
        -not $filteredFixture.Contains("run = 'vscode-yazi.cmd %s'")) {
        throw 'The Yazi installer did not migrate and filter a legacy default config.'
    }
    $allOpeners = @(
        'open', 'play', 'extract', 'reveal', 'edit', 'notepadpp', 'notepadpp_dir',
        'explorer', 'vscode', 'compare_selected', 'hexview', 'wireshark', 'hxd',
        'renesas_flash_programmer', 'jflash', 'arxml_visualizer', 'fzf_search',
        'rsgit', 'rsgit_dir', 'rsgit-fh', 'git_difftool', 'git_difftool_staged',
        'copilot', 'brave_pdf', 'psexe'
    )
    [void](Update-PDYaziOpenersConfig -ConfigPath $yaziConfigFixture `
        -TemplatePath (Join-Path $repository 'templates\yazi\yazi.toml') `
        -AvailableOpeners $allOpeners)
    $restoredFixture = [IO.File]::ReadAllText($yaziConfigFixture)
    if (-not $restoredFixture.Contains('notepadpp = [') -or
        -not $restoredFixture.Contains('rsgit-fh = [') -or
        -not $restoredFixture.Contains('git_difftool = [') -or
        -not $restoredFixture.Contains('git_difftool_staged = [')) {
        throw 'The Yazi installer did not restore openers when their tools became available.'
    }
    $customSuffix = "# Preserved user config`n"
    [IO.File]::AppendAllText($yaziConfigFixture, $customSuffix)
    [void](Update-PDYaziOpenersConfig -ConfigPath $yaziConfigFixture `
        -TemplatePath (Join-Path $repository 'templates\yazi\yazi.toml') `
        -AvailableOpeners $minimalOpeners)
    if (-not [IO.File]::ReadAllText($yaziConfigFixture).EndsWith($customSuffix)) {
        throw 'The Yazi opener update did not preserve settings outside its managed section.'
    }
    $gitLauncherDirectory = Join-Path $testBin 'git'
    $rustifiedGitLauncherDirectory = Join-Path $testBin 'rustifiedgit'
    $weztermLauncherDirectory = Join-Path $testBin 'wezterm'
    $powershellLauncherDirectory = Join-Path $testBin 'pwsh'
    $copilotLauncherDirectory = Join-Path $testBin 'copilot'
    $fzfLauncherDirectory = Join-Path $testRoot 'bin\fzf'
    [IO.Directory]::CreateDirectory($gitLauncherDirectory) | Out-Null
    [IO.Directory]::CreateDirectory($rustifiedGitLauncherDirectory) | Out-Null
    [IO.Directory]::CreateDirectory($weztermLauncherDirectory) | Out-Null
    [IO.Directory]::CreateDirectory($powershellLauncherDirectory) | Out-Null
    [IO.Directory]::CreateDirectory($copilotLauncherDirectory) | Out-Null
    [IO.Directory]::CreateDirectory($fzfLauncherDirectory) | Out-Null
    $managedPathEntries = [Collections.Generic.List[string]]::new()
    $managedPathPrefix = ''
    for ($index = 0; $managedPathPrefix.Length -lt 2200; $index++) {
        $managedPathEntries.Add((Join-Path $testBin ('managed-' + $index.ToString('D3'))))
        $managedPathPrefix = $managedPathEntries -join ';'
    }
    $externalPathEntries = [Collections.Generic.List[string]]::new()
    $externalPathEntries.Add((Join-Path $env:SystemRoot 'System32'))
    $externalPath = $externalPathEntries -join ';'
    for ($index = 0; $externalPath.Length -lt 5500; $index++) {
        $externalPathEntries.Add((Join-Path $testRoot ('external-' + $index.ToString('D3'))))
        $externalPath = $externalPathEntries -join ';'
    }
    $testPath = $managedPathPrefix + ';' + $externalPath
    if ($testPath.Length -ge 8191) {
        throw 'The Yazi PATH-overflow fixture must remain below cmd.exe''s command-line limit.'
    }
    $gitStub = @(
        '@echo off',
        '>"%YAZI_TEST_GIT_ARGS%" echo %*',
        'echo %YAZI_TEST_REPO_ROOT%',
        'if /I "%~2"=="%YAZI_TEST_REPO_ROOT%" (echo.) else echo src/',
        'echo %YAZI_TEST_COMMIT_GRAPH_PATH%',
        'echo %YAZI_TEST_COMMIT_GRAPH_CHAIN_PATH%',
        'exit /b 0'
    ) -join [Environment]::NewLine
    $rustifiedGitStub = @(
        '@echo off',
        '>"%YAZI_TEST_RUSTIFIEDGIT_ARGS%" echo %*',
        'exit /b 0'
    ) -join [Environment]::NewLine
    $weztermStub = @(
        '@echo off',
        'set "PATH=%YAZI_TEST_PATH_PREFIX%;%PATH%"',
        '>"%YAZI_TEST_WEZTERM_ARGS%" echo %*',
        'exit /b 0'
    ) -join [Environment]::NewLine
    $minttyStub = @(
        '@echo off',
        'set "PATH=%YAZI_TEST_PATH_PREFIX%;%PATH%"',
        '>"%YAZI_TEST_MINTTY_ARGS%" echo %*',
        'exit /b 0'
    ) -join [Environment]::NewLine
    $copilotStub = @(
        '@echo off',
        'set "PATH=%YAZI_TEST_PATH_PREFIX%;%PATH%"',
        '>"%YAZI_TEST_COPILOT_ARGS%" echo %*',
        'exit /b 0'
    ) -join [Environment]::NewLine
    $notepadStub = @(
        '@echo off',
        '>"%YAZI_TEST_NOTEPAD_ARGS%" echo %*',
        'exit /b 0'
    ) -join [Environment]::NewLine
    $vscodeStub = @(
        '@echo off',
        '>"%YAZI_TEST_VSCODE_ARGS%" echo %*',
        'exit /b 0'
    ) -join [Environment]::NewLine
    [IO.File]::WriteAllText((Join-Path $gitLauncherDirectory 'git.cmd'), $gitStub, [Text.Encoding]::ASCII)
    [IO.File]::WriteAllText((Join-Path $rustifiedGitLauncherDirectory 'rustifiedgit.cmd'), $rustifiedGitStub, [Text.Encoding]::ASCII)
    [IO.File]::WriteAllText((Join-Path $weztermLauncherDirectory 'wezterm.cmd'), $weztermStub, [Text.Encoding]::ASCII)
    [IO.File]::WriteAllText((Join-Path $powershellLauncherDirectory 'pwsh.cmd'), '@echo off', [Text.Encoding]::ASCII)
    [IO.File]::WriteAllText((Join-Path $testBin 'mintty.cmd'), $minttyStub, [Text.Encoding]::ASCII)
    [IO.File]::WriteAllText((Join-Path $copilotLauncherDirectory 'copilot.cmd'), $copilotStub, [Text.Encoding]::ASCII)
    [IO.File]::WriteAllText((Join-Path $testBin 'notepad++.cmd'), $notepadStub, [Text.Encoding]::ASCII)
    [IO.File]::WriteAllText((Join-Path $testBin 'code.cmd'), $vscodeStub, [Text.Encoding]::ASCII)
    [IO.File]::WriteAllText((Join-Path $fzfLauncherDirectory 'fzf.cmd'), '@echo off', [Text.Encoding]::ASCII)
    $env:PD_PLAYGROUND_ROOT = $testRoot
    $env:YAZI_CONFIG_HOME = Join-Path $testRoot 'config\yazi'
    $env:WEZTERM_PANE = '4242'
    $env:YAZI_TEST_GIT_ARGS = $gitArgumentsFile
    $env:YAZI_TEST_RUSTIFIEDGIT_ARGS = $rustifiedGitArgumentsFile
    $env:YAZI_TEST_WEZTERM_ARGS = $weztermArgumentsFile
    $env:YAZI_TEST_COPILOT_ARGS = $copilotArgumentsFile
    $env:YAZI_TEST_VSCODE_ARGS = $vscodeArgumentsFile
    $env:YAZI_TEST_NOTEPAD_ARGS = $notepadArgumentsFile
    $env:YAZI_TEST_PATH_PREFIX = $managedPathPrefix
    $env:PATH = $testPath
    $env:YAZI_TEST_REPO_ROOT = $repoRoot
    $env:YAZI_TEST_COMMIT_GRAPH_PATH = $commitGraphPath
    $env:YAZI_TEST_COMMIT_GRAPH_CHAIN_PATH = $commitGraphChainPath
    $env:YAZI_TEST_WARMUP_MARKER = $warmupMarker
    [IO.Directory]::CreateDirectory((Split-Path -Parent $commitGraphPath)) | Out-Null
    [IO.File]::WriteAllText($commitGraphPath, 'existing cache')

    $env:PATH = $testBin + ';' + $testPath
    $notepadScriptDirectory = Join-Path $testRoot 'config\yazi\scripts'
    [IO.Directory]::CreateDirectory($notepadScriptDirectory) | Out-Null
    [IO.File]::Copy(
        (Join-Path $repository 'templates\yazi\scripts\open-notepadpp.ps1'),
        (Join-Path $notepadScriptDirectory 'open-notepadpp.ps1')
    )
    [IO.File]::Copy(
        (Join-Path $repository 'templates\yazi\scripts\open-vscode.ps1'),
        (Join-Path $notepadScriptDirectory 'open-vscode.ps1')
    )
    [IO.File]::Copy(
        (Join-Path $repository 'templates\yazi\scripts\open-copilot-tab.ps1'),
        (Join-Path $notepadScriptDirectory 'open-copilot-tab.ps1')
    )
    [IO.File]::Copy(
        (Join-Path $repository 'templates\yazi\scripts\run-psexe.ps1'),
        (Join-Path $notepadScriptDirectory 'run-psexe.ps1')
    )
    [IO.File]::Copy(
        (Join-Path $repository 'templates\yazi\scripts\run-copilot.ps1'),
        (Join-Path $notepadScriptDirectory 'run-copilot.ps1')
    )
    $availableOpeners = Get-PDYaziAvailableOpeners -PlaygroundRoot $testRoot
    foreach ($availableOpener in @(
        'edit', 'notepadpp', 'notepadpp_dir', 'vscode', 'git_difftool', 'git_difftool_staged', 'psexe'
    )) {
        if ($availableOpener -notin $availableOpeners) {
            throw "An installed external opener was not detected: $availableOpener"
        }
    }
    $rustifiedGitLauncherPath = Join-Path $rustifiedGitLauncherDirectory 'rustifiedgit.cmd'
    $disabledRustifiedGitLauncherPath = $rustifiedGitLauncherPath + '.test-disabled'
    Move-Item -LiteralPath $rustifiedGitLauncherPath -Destination $disabledRustifiedGitLauncherPath
    try {
        $gitOnlyOpeners = Get-PDYaziAvailableOpeners -PlaygroundRoot $testRoot
    } finally {
        Move-Item -LiteralPath $disabledRustifiedGitLauncherPath -Destination $rustifiedGitLauncherPath
    }
    if ('git_difftool' -notin $gitOnlyOpeners -or
        'git_difftool_staged' -notin $gitOnlyOpeners -or
        'rsgit' -in $gitOnlyOpeners -or
        'rsgit_dir' -in $gitOnlyOpeners -or
        'rsgit-fh' -in $gitOnlyOpeners) {
        throw 'Git difftool availability must not depend on RustifiedGit.'
    }
    $gitLauncherPath = Join-Path $gitLauncherDirectory 'git.cmd'
    $disabledGitLauncherPath = $gitLauncherPath + '.test-disabled'
    Move-Item -LiteralPath $gitLauncherPath -Destination $disabledGitLauncherPath
    try {
        $noGitOpeners = Get-PDYaziAvailableOpeners -PlaygroundRoot $testRoot
    } finally {
        Move-Item -LiteralPath $disabledGitLauncherPath -Destination $gitLauncherPath
    }
    if ('git_difftool' -in $noGitOpeners -or 'git_difftool_staged' -in $noGitOpeners) {
        throw 'The Git difftool openers were advertised without Git.'
    }
    if ('fzf_search' -in $availableOpeners) {
        throw 'The Yazi fzf opener was advertised without its plugin.'
    }
    $fzfPluginDirectory = Join-Path $testRoot 'config\yazi\plugins\fzf.yazi'
    [IO.Directory]::CreateDirectory($fzfPluginDirectory) | Out-Null
    [IO.File]::Copy($fzfPluginPath, (Join-Path $fzfPluginDirectory 'main.lua'))
    $availableOpeners = Get-PDYaziAvailableOpeners -PlaygroundRoot $testRoot
    if ('fzf_search' -notin $availableOpeners) {
        throw 'The Yazi fzf opener was not advertised when fzf and its plugin were available.'
    }
    Remove-Item -LiteralPath (Join-Path $fzfLauncherDirectory 'fzf.cmd') -Force
    $availableOpeners = Get-PDYaziAvailableOpeners -PlaygroundRoot $testRoot
    if ('fzf_search' -in $availableOpeners) {
        throw 'The Yazi fzf opener was advertised without the fzf executable.'
    }
    $weztermLauncherPath = Join-Path $weztermLauncherDirectory 'wezterm.cmd'
    $disabledWezTermLauncherPath = $weztermLauncherPath + '.test-disabled'
    Move-Item -LiteralPath $weztermLauncherPath -Destination $disabledWezTermLauncherPath
    try {
        $minttyOnlyOpeners = Get-PDYaziAvailableOpeners -PlaygroundRoot $testRoot
    } finally {
        Move-Item -LiteralPath $disabledWezTermLauncherPath -Destination $weztermLauncherPath
    }
    if ('copilot' -notin $minttyOnlyOpeners) {
        throw 'Copilot was not detected when Mintty was available.'
    }
    & (Join-Path $repository 'templates\yazi\scripts\open-notepadpp.ps1') $selectedFile
    if ($LASTEXITCODE -ne 0) { throw 'The Yazi Notepad++ helper failed its external-launch test.' }
    if (-not [IO.File]::ReadAllText($notepadArgumentsFile).Contains($selectedFile)) {
        throw 'The Yazi Notepad++ helper did not forward the selected file path.'
    }

    & (Join-Path $repository 'templates\yazi\scripts\open-vscode.ps1') $selectedFile
    if ($LASTEXITCODE -ne 0) { throw 'The Yazi VS Code helper failed its launch test.' }
    if (-not [IO.File]::ReadAllText($vscodeArgumentsFile).Contains($selectedFile)) {
        throw 'The Yazi VS Code helper did not forward the selected file path.'
    }

    $env:PATH = $testPath
    $testProgramFiles = Join-Path $testRoot 'program-files'
    $standardCodePath = Join-Path $testProgramFiles 'Microsoft VS Code\Code.exe'
    [IO.Directory]::CreateDirectory((Split-Path -Parent $standardCodePath)) | Out-Null
    [IO.File]::WriteAllText($standardCodePath, '')
    [Environment]::SetEnvironmentVariable('ProgramFiles', $testProgramFiles, 'Process')
    [Environment]::SetEnvironmentVariable('ProgramFiles(x86)', (Join-Path $testProgramFiles 'x86'), 'Process')
    $installedOpeners = Get-PDYaziAvailableOpeners -PlaygroundRoot $testRoot
    if ('vscode' -notin $installedOpeners) {
        throw 'A standard system installation of VS Code was not detected.'
    }
    [Environment]::SetEnvironmentVariable('ProgramFiles', $savedEnvironment['ProgramFiles'], 'Process')
    [Environment]::SetEnvironmentVariable('ProgramFiles(x86)', $savedEnvironment['ProgramFiles(x86)'], 'Process')
    $env:PATH = $testPath

    $yaziWorkingDirectory = Join-Path $testRoot 'Yazi working directory'
    [IO.Directory]::CreateDirectory($yaziWorkingDirectory) | Out-Null
    Remove-Item -LiteralPath $weztermArgumentsFile -ErrorAction SilentlyContinue
    & (Join-Path $repository 'templates\yazi\scripts\open-psexe-tab.ps1') `
        $yaziWorkingDirectory $selectedFile
    if ($LASTEXITCODE -ne 0) { throw 'The Yazi PowerShell-tab helper failed its launch test.' }
    if ($env:PATH -cne $testPath) { throw 'The Yazi PowerShell-tab helper did not restore PATH after spawning WezTerm.' }
    $weztermArguments = [IO.File]::ReadAllText($weztermArgumentsFile)
    if (-not $weztermArguments.Contains('--pane-id 4242') -or
        -not $weztermArguments.Contains($yaziWorkingDirectory) -or
        -not $weztermArguments.Contains('-File') -or
        -not $weztermArguments.Contains('run-psexe.ps1') -or
        -not $weztermArguments.Contains($selectedFile)) {
        throw 'The Yazi PowerShell-tab helper did not pass the pane, working directory, and script path to WezTerm.'
    }
    & (Join-Path $repository 'templates\yazi\scripts\open-copilot-tab.ps1') '__YAZI_CWD__' $yaziWorkingDirectory
    if ($LASTEXITCODE -ne 0) { throw 'The Yazi Copilot tab helper failed its launch test.' }
    if ($env:PATH -cne $testPath) { throw 'The Yazi Copilot tab helper did not restore PATH after spawning WezTerm.' }
    $weztermArguments = [IO.File]::ReadAllText($weztermArgumentsFile)
    if (-not $weztermArguments.Contains('--pane-id 4242') -or
        -not $weztermArguments.Contains($yaziWorkingDirectory)) {
        throw 'The Yazi Copilot tab helper did not preserve its pane ID and working directory.'
    }

    $env:WEZTERM_PANE = ''
    $env:MINTTY_PID = '4243'
    $env:MINTTY_VERSION = '3.7.9'
    $env:YAZI_TEST_MINTTY_ARGS = $minttyArgumentsFile
    $minttyTestPath = $testBin + ';' + $testPath
    $env:PATH = $minttyTestPath
    & (Join-Path $repository 'templates\yazi\scripts\open-copilot-tab.ps1') '__YAZI_CWD__' $yaziWorkingDirectory
    if ($LASTEXITCODE -ne 0) { throw 'The Yazi Copilot helper failed to launch Mintty.' }
    if ($env:PATH -cne $minttyTestPath) { throw 'The Yazi Copilot helper did not restore PATH after spawning Mintty.' }
    $minttyArguments = [IO.File]::ReadAllText($minttyArgumentsFile)
    foreach ($required in @('--tabbar', '--dir', $yaziWorkingDirectory, '--exec', 'run-copilot.ps1')) {
        if (-not $minttyArguments.Contains($required)) {
            throw "The Yazi Copilot helper did not pass the expected Mintty argument: $required"
        }
    }

    $windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $env:PATH = $testPath
    & $windowsPowerShell -NoLogo -NoProfile -ExecutionPolicy Bypass `
        -File (Join-Path $repository 'templates\yazi\scripts\run-copilot.ps1') '--version'
    if ($LASTEXITCODE -ne 0) { throw 'The Yazi Copilot runner failed its launch test.' }
    $copilotArguments = [IO.File]::ReadAllText($copilotArgumentsFile)
    if (-not $copilotArguments.Contains('--version')) {
        throw 'The Yazi Copilot runner did not forward its arguments to the managed launcher.'
    }
    $env:PATH = $savedEnvironment['PATH']

    & (Join-Path $repository 'templates\yazi\scripts\open-rsgit-file-history.ps1') $selectedFile
    if ($LASTEXITCODE -ne 0) { throw 'The Yazi file-history helper failed its launch test.' }

    $gitArguments = [IO.File]::ReadAllText($gitArgumentsFile)
    if (-not $gitArguments.Contains($fileDirectory) -or -not $gitArguments.Contains('--show-prefix')) {
        throw 'The file-history helper did not determine the selected file path from Git.'
    }
    $rustifiedGitArguments = [IO.File]::ReadAllText($rustifiedGitArgumentsFile)
    $filterPosition = $rustifiedGitArguments.IndexOf('--filter')
    if ($filterPosition -lt 0) { throw 'The file-history helper did not pass a RustifiedGit history filter.' }
    $filterPath = $rustifiedGitArguments.Substring($filterPosition + '--filter'.Length).Trim().Trim('"')
    if ($filterPath -cne 'src/selected file.txt') {
        throw "The file-history helper passed an invalid repository-relative filter: $filterPath"
    }
    if (-not $rustifiedGitArguments.Contains($fileDirectory)) {
        throw 'The file-history helper did not pass the selected file directory to RustifiedGit.'
    }

    & (Join-Path $repository 'templates\yazi\scripts\open-rsgit-file-history.ps1') $fileDirectory
    if ($LASTEXITCODE -ne 0) { throw 'The Yazi folder-history helper failed its launch test.' }
    $gitArguments = [IO.File]::ReadAllText($gitArgumentsFile)
    if (-not $gitArguments.Contains($fileDirectory) -or -not $gitArguments.Contains('--show-prefix')) {
        throw 'The folder-history helper did not determine the selected folder path from Git.'
    }
    $rustifiedGitArguments = [IO.File]::ReadAllText($rustifiedGitArgumentsFile)
    $filterPosition = $rustifiedGitArguments.IndexOf('--filter')
    if ($filterPosition -lt 0) { throw 'The folder-history helper did not pass a RustifiedGit history filter.' }
    $filterPath = $rustifiedGitArguments.Substring($filterPosition + '--filter'.Length).Trim().Trim('"')
    if ($filterPath -cne 'src/') {
        throw "The folder-history helper passed an invalid repository-relative filter: $filterPath"
    }
    if (-not $rustifiedGitArguments.Contains($fileDirectory)) {
        throw 'The folder-history helper did not pass the selected folder to RustifiedGit.'
    }

    & (Join-Path $repository 'templates\yazi\scripts\open-rsgit-file-history.ps1') $repoRoot
    if ($LASTEXITCODE -ne 0) { throw 'The Yazi repository-root history helper failed its launch test.' }
    $rustifiedGitArguments = [IO.File]::ReadAllText($rustifiedGitArgumentsFile)
    if (-not $rustifiedGitArguments.Contains('--path') -or $rustifiedGitArguments.Contains('--filter')) {
        throw 'The repository-root history helper should open the full repository without an empty filter.'
    }

    Remove-Item -LiteralPath $commitGraphPath -Force
    $warmupStub = '[IO.File]::WriteAllText($env:YAZI_TEST_WARMUP_MARKER, $env:PD_RSGIT_REPOSITORY_ROOT)'
    [IO.File]::WriteAllText((Join-Path $rustifiedGitLauncherDirectory 'rsgit-warm-commit-graph.ps1'), $warmupStub)
    & (Join-Path $repository 'templates\yazi\scripts\open-rsgit-file-history.ps1') $selectedFile
    if ($LASTEXITCODE -ne 0) { throw 'The file-history helper failed while scheduling the background cache worker.' }
    $deadline = [DateTime]::UtcNow.AddSeconds(5)
    while (-not (Test-Path -LiteralPath $warmupMarker -PathType Leaf) -and [DateTime]::UtcNow -lt $deadline) {
        Start-Sleep -Milliseconds 50
    }
    if (-not (Test-Path -LiteralPath $warmupMarker -PathType Leaf)) {
        throw 'The file-history helper did not start the background cache worker.'
    }
    if ([IO.File]::ReadAllText($warmupMarker) -cne $repoRoot) {
        throw 'The background cache worker received the wrong repository root.'
    }
    Start-Sleep -Milliseconds 100
} finally {
    foreach ($name in $environmentNames) {
        [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process')
    }
    if (Test-Path -LiteralPath $testRoot) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
}
Write-Host 'Yazi integration fixtures passed.'
